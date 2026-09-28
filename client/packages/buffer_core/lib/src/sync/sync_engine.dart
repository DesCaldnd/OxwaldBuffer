import 'dart:async';
import 'dart:typed_data';

import 'package:fixnum/fixnum.dart';
import 'package:grpc/grpc.dart';

import '../api/errors.dart';
import '../auth/auth_manager.dart';
import '../crypto/bytes.dart';
import '../crypto/clip_crypto.dart';
import '../crypto/primitives.dart';
import '../crypto/uuid.dart';
import '../gen/buffer/v1/clips.pbgrpc.dart';
import '../gen/buffer/v1/common.pb.dart';
import '../gen/buffer/v1/errors.pbenum.dart';
import '../gen/buffer/v1/events.pbgrpc.dart';
import '../gen/buffer/v1/files.pb.dart';
import '../keys/key_manager.dart';
import 'backoff.dart';
import 'models.dart';

export 'models.dart';

/// Receiver of the files-feed part of the event stream (implemented by
/// `FilesEngine`; contract v1.1).
abstract interface class FileFeedListener {
  void onFileAdded(FileInfo info);
  void onFileDeleted(FileDeleted event);

  /// Full re-list after a non-resumed Welcome. Must not throw.
  Future<void> resync();
}

/// Push/fetch of encrypted clips, history cache, event subscription with
/// resume + reconnect, offline queue of one, content dedup
/// (README §7.4, §8; CONTRACT.md §7–§8).
class SyncEngine {
  SyncEngine({
    required this.auth,
    required this.keys,
    required ClipServiceClient clips,
    required EventServiceClient events,
    Delay? delay,
    Backoff? backoff,
    this.chunkSize = defaultChunkSize,
    this.offlineAfter = const Duration(seconds: 20),
    DateTime Function()? clock,
    Future<void> Function()? resetTransport,
  })  : _clips = clips,
        _eventsClient = events,
        _delay = delay ?? ((d) => Future<void>.delayed(d)),
        _backoff = backoff ?? Backoff(),
        _clock = clock ?? DateTime.now,
        _resetTransport = resetTransport {
    _keySub = keys.states.listen((s) {
      if (s.status == KeyStatus.ready) _prefetchAll();
    });
  }

  final AuthManager auth;
  final KeyManager keys;
  final ClipServiceClient _clips;
  final EventServiceClient _eventsClient;
  final Delay _delay;
  final Backoff _backoff;
  final int chunkSize;
  final DateTime Function() _clock;
  final Future<void> Function()? _resetTransport;

  /// Reconnect attempts failing for longer than this → [ConnectionStatus.offline]
  /// (before that the UI shows "Переподключение…").
  Duration offlineAfter;
  late final StreamSubscription<KeyState> _keySub;

  ServerLimits? _limits;
  ServerLimits get limits => _limits ?? auth.limits ?? ServerLimits(
      maxClipBytes: Int64(20 << 20), maxTextBytes: Int64(1 << 20), historySize: 20);
  set limits(ServerLimits l) => _limits = l;

  /// Files feed: gets `FileAdded`/`FileDeleted` and resyncs with clips.
  FileFeedListener? files;

  /// Test hook: overrides the 3×heartbeat watchdog.
  Duration? watchdogOverride;

  /// Tolerated clock skew between devices for replay detection: a clip
  /// whose authenticated `created_at` is older than the newest clip seen by
  /// more than this is [HistoryItem.isReplay].
  Duration replaySkew = const Duration(minutes: 5);

  /// Newest authenticated `created_at` seen in this namespace (decrypted or
  /// pushed by us), capped at local now + [replaySkew].
  DateTime? _newestSeen;
  String? _newestSeenId;

  final _connCtl = StreamController<ConnectionStatus>.broadcast();
  final _historyCtl = StreamController<List<HistoryItem>>.broadcast();
  final _eventsCtl = StreamController<SyncEvent>.broadcast();
  ConnectionStatus _conn = ConnectionStatus.idle;
  List<HistoryItem> _history = const [];
  ClipPayload? _queued;
  Uint8List? _lastHash;
  String? _generation;
  int lastSeq = 0;
  SubscribeRequest? lastSubscribe;
  Welcome? lastWelcome;
  bool _running = false;
  Future<void>? _loopFuture;
  Timer? _watchdog;
  Timer? _offlineTimer;

  /// Time of the last message received on the event stream.
  DateTime? lastEventAt;
  bool _suspended = false;
  bool _networkAvailable = true;
  bool _forceReconnect = false;
  bool _resetPending = false;
  bool _inAttempt = false;
  DateTime? _attemptStartedAt;
  Completer<void>? _wake;
  final _inflightFetch = <String, Future<ClipPayload>>{};

  ConnectionStatus get connection => _conn;
  Stream<ConnectionStatus> get connectionChanges => _connCtl.stream;
  List<HistoryItem> get history => _history;
  Stream<List<HistoryItem>> get historyChanges => _historyCtl.stream;
  HistoryItem? get current => _history.isEmpty ? null : _history.first;
  Stream<SyncEvent> get events => _eventsCtl.stream;
  ClipPayload? get queued => _queued;
  bool get isRunning => _running;
  bool get isSuspended => _suspended;

  void _setConn(ConnectionStatus c) {
    if (c == _conn) return;
    _conn = c;
    _connCtl.add(c);
  }

  void _publish(List<HistoryItem> items) {
    items.sort((a, b) {
      final ua = a.status == ClipItemStatus.uploading ? 1 : 0;
      final ub = b.status == ClipItemStatus.uploading ? 1 : 0;
      if (ua != ub) return ub - ua;
      return b.time.compareTo(a.time);
    });
    final max = limits.historySize == 0 ? 20 : limits.historySize;
    _history = List.unmodifiable(items.take(max + 1));
    _historyCtl.add(_history);
  }

  HistoryItem? _byId(String id) {
    for (final h in _history) {
      if (h.id == id) return h;
    }
    return null;
  }

  void _upsert(HistoryItem item) {
    _publish([..._history.where((h) => h.id != item.id), item]);
  }

  void _remove(String id) {
    for (final d in _removedDuringResync) {
      d.add(id);
    }
    _publish(_history.where((h) => h.id != id).toList());
  }

  /// Ids removed while a [resync] listing is in flight, one set per resync.
  final _removedDuringResync = <Set<String>>[];

  static DateTime _createdAt(ClipHeader h) => h.createdAt.toDateTime();

  bool _sameHeader(ClipHeader a, ClipHeader b) => constantTimeEquals(
      canonicalClipHeader(auth.namespace, a),
      canonicalClipHeader(auth.namespace, b));

  /// [h] is older than the newest clip seen by more than [replaySkew].
  bool _olderThanSeen(ClipHeader h) {
    final n = _newestSeen;
    return n != null && _createdAt(h).isBefore(n.subtract(replaySkew));
  }

  /// Records an authenticated header. A sender clock far in the future
  /// cannot make every later clip look like a replay.
  void _sawAuthentic(ClipHeader h) {
    var t = _createdAt(h);
    final cap = _clock().toUtc().add(replaySkew);
    if (t.isAfter(cap)) t = cap;
    final n = _newestSeen;
    if (n == null || t.isAfter(n)) {
      _newestSeen = t;
      _newestSeenId = h.clipId;
    }
  }

  // ---------------------------------------------------------------- stream

  /// Starts the Subscribe loop (idempotent).
  void start() {
    if (_running) return;
    _running = true;
    _loopFuture = _loop();
  }

  Future<void> stop() async {
    _running = false;
    _suspended = false;
    _watchdog?.cancel();
    _cancelOfflineTimer();
    _abort?.call(null);
    _wakeUp();
    await _loopFuture;
    _loopFuture = null;
    _setConn(ConnectionStatus.idle);
  }

  // ------------------------------------------------------ lifecycle / network
  //
  // Mobile OSes freeze backgrounded apps and kill their sockets without a
  // FIN/RST. Without these hooks the client would notice only via the
  // 3×heartbeat watchdog (60 s), then reuse the dead HTTP/2 connection and
  // sit in a 30 s backoff — long "offline" after returning to the app.

  /// App went to the background (mobile). Closes the event stream
  /// gracefully while the socket is still alive (server sees a clean
  /// disconnect, presence goes offline) and drops the idle connection so
  /// no half-dead socket is left behind. The loop then waits for [resume];
  /// pushes meanwhile are queued and flushed after the next Welcome.
  void suspend() {
    if (!_running || _suspended) return;
    _suspended = true;
    _cancelOfflineTimer();
    _watchdog?.cancel();
    if (_conn != ConnectionStatus.offline) {
      _setConn(ConnectionStatus.reconnecting);
    }
    _abort?.call(const _ForcedReconnect());
    _resetPending = false;
    _bg(_resetTransport?.call() ?? Future.value());
    _wakeUp();
  }

  /// App is in the foreground again. After [suspend], or when the stream is
  /// not demonstrably alive (no event within [_staleAfter]), tears the stream
  /// down, recreates the connection and resubscribes right away (resume
  /// with seq, backoff reset). A healthy stream is kept — desktop focus
  /// changes also report "resumed". An expired access token is refreshed by
  /// the auth interceptor before Subscribe.
  void resume() {
    if (!_running) return;
    final wasSuspended = _suspended;
    _suspended = false;
    if (!wasSuspended && _looksHealthy()) return;
    reconnectNow();
  }

  /// Connectivity report from the platform. `false` → [ConnectionStatus.offline]
  /// immediately (retries continue with backoff; a Welcome wins over the
  /// report). `true` after `false`, or while not healthy → immediate
  /// reconnect on a fresh connection. `true` while healthy is ignored
  /// (platforms emit the current state on subscribe).
  void setNetworkAvailable(bool available) {
    final was = _networkAvailable;
    _networkAvailable = available;
    if (!_running || _suspended) return;
    if (!available) {
      _cancelOfflineTimer();
      _setConn(ConnectionStatus.offline);
      _abort?.call(const _ForcedReconnect(networkLost: true));
      return;
    }
    if (was && _looksHealthy()) return;
    reconnectNow();
  }

  /// Abandons the current stream / backoff sleep and resubscribes now.
  void reconnectNow({bool resetTransport = true}) {
    if (!_running) return;
    _suspended = false;
    _resetPending |= resetTransport;
    _forceReconnect = true;
    _backoff.reset();
    _watchdog?.cancel();
    _cancelOfflineTimer();
    _enterReconnecting(force: true);
    _abort?.call(const _ForcedReconnect());
    _wakeUp();
  }

  Duration get _staleAfter {
    final hb = lastWelcome?.heartbeatIntervalSeconds ?? 0;
    return Duration(milliseconds: 1500 * (hb == 0 ? 20 : hb));
  }

  bool _looksHealthy() {
    final now = _clock();
    if (_conn == ConnectionStatus.online) {
      final t = lastEventAt;
      return t != null && now.difference(t) < _staleAfter;
    }
    final t = _attemptStartedAt;
    return _inAttempt && t != null && now.difference(t) < _staleAfter;
  }

  void _cancelOfflineTimer() {
    _offlineTimer?.cancel();
    _offlineTimer = null;
  }

  /// Not connected but retrying: "reconnecting", or "offline" once the
  /// network is known down or retries have failed for [offlineAfter].
  void _enterReconnecting({bool force = false}) {
    if (!_networkAvailable) {
      _setConn(ConnectionStatus.offline);
      return;
    }
    if (force || _conn != ConnectionStatus.offline) {
      _setConn(ConnectionStatus.reconnecting);
    }
    _offlineTimer ??= Timer(offlineAfter, () {
      if (_running && !_suspended && _conn == ConnectionStatus.reconnecting) {
        _setConn(ConnectionStatus.offline);
      }
    });
  }

  void _wakeUp() {
    final w = _wake;
    _wake = null;
    if (w != null && !w.isCompleted) w.complete();
  }

  /// Backoff sleep that [reconnectNow] / [suspend] / [stop] interrupt.
  Future<void> _sleep(Duration? d) async {
    if (_forceReconnect || !_running) return;
    final w = _wake = Completer<void>();
    await (d == null ? w.future : Future.any([_delay(d), w.future]));
    if (identical(_wake, w)) _wake = null;
  }

  Future<void> _loop() async {
    _setConn(ConnectionStatus.connecting);
    while (_running) {
      if (_suspended) {
        _forceReconnect = false;
        await _sleep(null);
        continue;
      }
      _forceReconnect = false;
      if (_resetPending) {
        _resetPending = false;
        try {
          await _resetTransport?.call();
        } catch (_) {
          // Keep going on the old connection.
        }
      }
      Object? error;
      _inAttempt = true;
      _attemptStartedAt = _clock();
      try {
        await _subscribeOnce();
      } on GrpcError catch (e) {
        error = BufferApiException.fromGrpc(e);
      } catch (e) {
        error = e;
      } finally {
        _inAttempt = false;
      }
      _watchdog?.cancel();
      if (!_running) break;
      if (error is _ForcedReconnect && !error.networkLost) continue;
      if (error is SessionEndedException) break;
      if (error is BufferApiException) {
        if (error.isTokenRetryable) {
          try {
            await auth.refresh();
            continue;
          } on SessionEndedException {
            break;
          } catch (_) {
            // Transient refresh failure: fall through to backoff.
          }
        } else if (error.isDeviceRevoked) {
          if (auth.state.status != SessionStatus.revoked) await auth.markRevoked();
          break;
        } else if (error.requiresPassword) {
          await auth.handleError(error);
          break;
        }
      }
      if (auth.state.status != SessionStatus.active) break;
      if (_suspended || _forceReconnect) continue;
      _enterReconnecting();
      await _sleep(_backoff.next());
    }
    _running = false;
    _suspended = false;
    _cancelOfflineTimer();
    _setConn(ConnectionStatus.idle);
  }

  void Function(Object? error)? _abort;

  void _armWatchdog() {
    _watchdog?.cancel();
    final hb = lastWelcome?.heartbeatIntervalSeconds ?? 0;
    final d = watchdogOverride ?? Duration(seconds: 3 * (hb == 0 ? 20 : hb));
    _watchdog = Timer(d, () => _abort?.call(TimeoutException('no events', d)));
  }

  Future<void> _subscribeOnce() async {
    final req = SubscribeRequest(
        resumeAfterSeq: Int64(lastSeq), resumeGeneration: _generation ?? '');
    lastSubscribe = req;
    final call = _eventsClient.subscribe(req);
    final done = Completer<void>();
    late final StreamSubscription<Event> sub;
    void finish([Object? error]) {
      if (done.isCompleted) return;
      if (error == null) {
        done.complete();
      } else {
        done.completeError(error);
      }
    }

    _abort = (e) {
      finish(e);
      unawaited(sub.cancel());
      unawaited(call.cancel());
    };
    sub = call.listen(
      (ev) {
        lastEventAt = _clock();
        _armWatchdog();
        if (ev.seq > Int64.ZERO) lastSeq = ev.seq.toInt();
        sub.pause();
        _handle(ev).then((_) {
          if (!_running) _abort?.call(null);
        }, onError: (Object e) => _abort?.call(e)).whenComplete(sub.resume);
      },
      onError: (Object e) => finish(e),
      onDone: finish,
      cancelOnError: true,
    );
    _armWatchdog();
    try {
      await done.future;
    } finally {
      _abort = null;
    }
  }

  void _bg(Future<void> f) => unawaited(f.then((_) {}, onError: (Object _) {}));

  Future<void> _handle(Event ev) async {
    switch (ev.whichPayload()) {
      case Event_Payload.welcome:
        final w = ev.welcome;
        final resumed = w.resumed && w.generation == _generation;
        _generation = w.generation;
        lastWelcome = w;
        if (!resumed) lastSeq = w.latestSeq.toInt();
        _backoff.reset();
        _networkAvailable = true;
        _cancelOfflineTimer();
        _setConn(ConnectionStatus.online);
        _bg(_afterWelcome(w, resumed));
      case Event_Payload.clipAdded:
        _onClipAdded(ev.clipAdded.clip);
      case Event_Payload.clipDeleted:
        _remove(ev.clipDeleted.clipId);
        _eventsCtl.add(
            ClipDeletedEvent(ev.clipDeleted.clipId, ev.clipDeleted.reason));
      case Event_Payload.deviceJoined:
        _bg(keys.onDeviceJoined(ev.deviceJoined.device));
      case Event_Payload.deviceUpdated:
        keys.onDeviceUpdated(ev.deviceUpdated.device);
      case Event_Payload.deviceRevoked:
        final r = ev.deviceRevoked;
        if (r.deviceId == auth.deviceId) {
          await keys.onDeviceRevoked(r);
          _running = false;
        } else {
          _bg(keys.onDeviceRevoked(r));
        }
      case Event_Payload.keyRequested:
        final kr = ev.keyRequested;
        _bg(keys.onKeyRequested(kr).then((n) {
          if (n > 0) _eventsCtl.add(KeyServedEvent(kr.device.displayName));
        }));
      case Event_Payload.envelopeAvailable:
        await keys.acceptEnvelope(ev.envelopeAvailable.envelope);
      case Event_Payload.epochRotated:
        await keys.onEpochRotated(ev.epochRotated.epoch);
      case Event_Payload.presenceChanged:
        keys.onPresenceChanged(ev.presenceChanged);
      case Event_Payload.sessionInvalidated:
        await auth.handleSessionInvalidated(ev.sessionInvalidated.reason);
        _running = false;
      case Event_Payload.fileAdded:
        files?.onFileAdded(ev.fileAdded.file);
      case Event_Payload.fileDeleted:
        files?.onFileDeleted(ev.fileDeleted);
      // Contract v1.2 events: handled once the client implements v1.2.
      case Event_Payload.clipPinned:
      case Event_Payload.minLiveEpochChanged:
      case Event_Payload.namespaceSettingsChanged:
      case Event_Payload.heartbeat:
      case Event_Payload.notSet:
        break;
    }
  }

  Future<void> _afterWelcome(Welcome w, bool resumed) async {
    if (!resumed) {
      await resync();
    }
    await keys.onWelcome(w);
    await keys.sweep();
    await _flushQueue();
  }

  /// Full resync after a non-resumed Welcome.
  ///
  /// The listing replaces the cached history, except for changes that
  /// happened while it was in flight: clips added meanwhile (ClipAdded
  /// events, own pushes) are newer than the listing and kept; clips removed
  /// meanwhile (ClipDeleted, failed pushes) are not brought back.
  Future<void> resync() async {
    final before = {for (final h in _history) h.id};
    final removed = <String>{};
    _removedDuringResync.add(removed);
    final ListHistoryResponse r;
    try {
      r = await auth.call(() => _clips.listHistory(ListHistoryRequest()));
    } finally {
      _removedDuringResync.remove(removed);
    }
    final me = auth.deviceId;
    final listed = {for (final c in r.clips) c.header.clipId};
    _publish([
      for (final c in r.clips)
        if (!removed.contains(c.header.clipId))
          _merge(_byId(c.header.clipId), c) ??
              HistoryItem(
                  info: c,
                  status: ClipItemStatus.encrypted,
                  fromSelf: c.header.senderDeviceId == me),
      for (final h in _history)
        if (!before.contains(h.id) && !listed.contains(h.id)) h,
    ]);
    await keys.syncEnvelopes();
    _prefetchAll();
    final f = files;
    if (f != null) _bg(f.resync());
  }

  /// A known item updated with server metadata; its header (authenticated
  /// once decrypted) is never replaced by a different one.
  HistoryItem? _merge(HistoryItem? known, ClipInfo info) {
    if (known == null) return null;
    return _sameHeader(known.info.header, info.header)
        ? known.copyWith(info: info)
        : known;
  }

  void _onClipAdded(ClipInfo info) {
    final existing = _byId(info.header.clipId);
    // The header is authenticated when the content is fetched: _download
    // refuses a header different from this announced one. A known clip
    // re-announced with another header keeps its own and is suspicious.
    final changed =
        existing != null && !_sameHeader(existing.info.header, info.header);
    final replay = changed || _olderThanSeen(info.header);
    final item = existing != null
        ? existing.copyWith(
            info: changed ? existing.info : info,
            status: existing.payload != null
                ? ClipItemStatus.ready
                : existing.status,
            isReplay: existing.isReplay || replay)
        : HistoryItem(
            info: info,
            status: ClipItemStatus.encrypted,
            fromSelf: info.header.senderDeviceId == auth.deviceId,
            isReplay: replay);
    _upsert(item);
    _eventsCtl.add(ClipAddedEvent(item));
    if (item.payload == null) _bg(fetch(item.id));
  }

  void _prefetchAll() {
    for (final h in _history) {
      if (h.status == ClipItemStatus.encrypted &&
          keys.keyFor(h.epoch) != null) {
        _bg(fetch(h.id));
      }
    }
  }

  // ---------------------------------------------------------------- fetch

  /// Decrypted content of a clip (latest when [clipId] is null). Uses the
  /// cache when available (also offline).
  ///
  /// The server must return the requested clip with the header it
  /// announced ([ClipSequenceException] otherwise). A "latest" clip older
  /// than the newest one already seen (see [replaySkew]) is not treated as
  /// new: it is kept as [HistoryItem.isReplay] and the newest known
  /// content is returned instead, when still cached.
  Future<ClipPayload> fetch([String? clipId]) {
    final item = clipId == null ? current : _byId(clipId);
    if (item?.payload != null) {
      return Future.value(
          clipId == null ? _newestIfStale(item!) : item!.payload!);
    }
    final key = clipId ?? '';
    return _inflightFetch[key] ??=
        _download(clipId).whenComplete(() {
          _inflightFetch.remove(key);
        });
  }

  /// Content for "latest": [latest] unless it is older than the newest
  /// clip seen (server ordering is not authenticated) and that one's
  /// content is still cached.
  ClipPayload _newestIfStale(HistoryItem latest) {
    if (_olderThanSeen(latest.info.header)) {
      final id = _newestSeenId;
      final n = id == null ? null : _byId(id);
      if (n?.payload != null) return n!.payload!;
    }
    return latest.payload!;
  }

  Future<ClipPayload> _download(String? clipId) async {
    final existing = clipId == null ? null : _byId(clipId);
    if (existing != null) {
      _upsert(existing.copyWith(status: ClipItemStatus.loading));
    }
    try {
      final msgs = await auth.call(() =>
          _clips.fetch(FetchRequest(clipId: clipId ?? '')).toList());
      if (msgs.isEmpty || !msgs.first.hasInfo()) {
        throw ClipSequenceException('missing ClipInfo');
      }
      final info = msgs.first.info;
      final h = info.header;
      if (clipId != null && h.clipId != clipId) {
        throw ClipSequenceException(
            'server returned clip ${h.clipId} for $clipId');
      }
      final announced = _byId(h.clipId)?.info.header;
      if (announced != null && !_sameHeader(announced, h)) {
        throw ClipSequenceException('clip header differs from the announced');
      }
      final k = keys.keyFor(h.epoch);
      if (k == null) throw MissingKeyException(h.epoch);
      final bytes = await decryptClip(
          namespace: auth.namespace,
          key: k,
          header: h,
          chunks: msgs.skip(1).map((m) {
            if (!m.hasChunk()) throw ClipSequenceException('unexpected message');
            return m.chunk;
          }));
      final payload = ClipPayload(kind: h.kind, mime: h.mime, bytes: bytes);
      final prev = _byId(h.clipId);
      final stale = clipId == null && _olderThanSeen(h);
      final item = HistoryItem(
          info: info,
          status: ClipItemStatus.ready,
          payload: payload,
          fromSelf: prev?.fromSelf ?? h.senderDeviceId == auth.deviceId,
          isReplay: (prev?.isReplay ?? false) || stale);
      final result = stale ? _newestIfStale(item) : payload;
      _sawAuthentic(h);
      _upsert(item);
      return result;
    } catch (e) {
      final cur = clipId == null ? null : _byId(clipId);
      if (cur != null) {
        _upsert(cur.copyWith(
            status: e is BufferApiException && e.isTransient
                ? ClipItemStatus.encrypted
                : ClipItemStatus.decryptFailed));
      }
      rethrow;
    }
  }

  // ---------------------------------------------------------------- push

  /// Records content we just wrote to / read from the clipboard so the
  /// clipboard watcher does not send it back (README §8 loop protection).
  Future<void> rememberContent(Uint8List bytes) async {
    _lastHash = await sha256(bytes);
  }

  /// Encrypts and uploads [p]. With [auto] (clipboard watcher) identical
  /// content to the last sent/received one is skipped. Offline → queued.
  Future<PushResult> push(ClipPayload p, {bool auto = false}) async {
    if (p.bytes.isEmpty) throw EmptyClipException();
    validateClipKindMime(p.kind, p.mime);
    final max = (p.isText ? limits.maxTextBytes : limits.maxClipBytes).toInt();
    if (max > 0 && p.bytes.length > max) {
      throw ClipTooLargeException(p.bytes.length, max);
    }
    final h = await sha256(p.bytes);
    if (auto && _lastHash != null && constantTimeEquals(h, _lastHash!)) {
      return PushResult.duplicate;
    }
    if (keys.currentKey == null) throw MissingKeyException(keys.currentEpoch);
    _lastHash = h;
    if (_running && _conn != ConnectionStatus.online) {
      _queued = p;
      return PushResult.queued;
    }
    try {
      await _pushNow(p);
    } on BufferApiException catch (e) {
      if (e.isTransient && _running) {
        _queued = p;
        return PushResult.queued;
      }
      rethrow;
    }
    return PushResult.sent;
  }

  Future<HistoryItem> _pushNow(ClipPayload p, {bool retried = false}) async {
    final key = keys.currentKey;
    if (key == null) throw MissingKeyException(keys.currentEpoch);
    final header = newClipHeader(
      clipId: uuidV7(),
      epoch: keys.currentEpoch,
      senderDeviceId: auth.deviceId!,
      kind: p.kind,
      mime: p.mime,
      plaintextSize: p.bytes.length,
      chunkSize: chunkSize,
      createdAt: _clock(),
    );
    final pending = HistoryItem(
      info: ClipInfo(
          header: header,
          senderDisplayName: auth.device.displayName,
          senderPlatform: auth.device.platform),
      status: ClipItemStatus.uploading,
      payload: p,
      fromSelf: true,
    );
    _upsert(pending);
    try {
      final resp = await auth.call(() => _clips.push(_requests(header, key, p)));
      final done = HistoryItem(
          info: resp.clip,
          status: ClipItemStatus.ready,
          payload: p,
          fromSelf: true);
      _sawAuthentic(header);
      _upsert(done);
      return done;
    } on BufferApiException catch (e) {
      final stale = e.has(ErrorReason.ERROR_REASON_STALE_EPOCH) ||
          e.has(ErrorReason.ERROR_REASON_NO_EPOCH);
      if (stale || e.isTransient) {
        _remove(header.clipId);
      } else {
        _upsert(pending.copyWith(status: ClipItemStatus.uploadFailed));
      }
      if (stale && !retried) {
        await keys.refreshDevices();
        await keys.syncEnvelopes();
        return _pushNow(p, retried: true);
      }
      rethrow;
    }
  }

  Stream<PushRequest> _requests(
      ClipHeader header, Uint8List key, ClipPayload p) async* {
    yield PushRequest(header: header);
    final enc = ClipEncryptor(namespace: auth.namespace, key: key, header: header);
    await for (final c in enc.encrypt(p.bytes)) {
      yield PushRequest(chunk: c);
    }
  }

  Future<void> _flushQueue() async {
    final q = _queued;
    if (q == null) return;
    _queued = null;
    try {
      final item = await _pushNow(q);
      _eventsCtl.add(QueuedPushSentEvent(item));
    } on BufferApiException catch (e) {
      if (e.isTransient) _queued ??= q;
    }
  }

  /// Re-uploads a failed own clip.
  Future<void> retryUpload(String id) async {
    final item = _byId(id);
    if (item?.payload == null) return;
    _remove(id);
    await push(item!.payload!);
  }

  /// "Сделать текущим": re-send an older clip.
  Future<void> makeCurrent(String id) async {
    final p = await fetch(id);
    await _pushNow(p);
    _lastHash = await sha256(p.bytes);
  }

  /// "Удалить у всех".
  Future<void> deleteClip(String id) async {
    await auth.call(() => _clips.deleteClip(DeleteClipRequest(clipId: id)));
    _remove(id);
  }

  Future<void> dispose() async {
    await stop();
    await _keySub.cancel();
    await _connCtl.close();
    await _historyCtl.close();
    await _eventsCtl.close();
  }
}

/// Internal marker: the stream was torn down on purpose (resume, network
/// change, suspend) — reconnect without backoff.
/// With [networkLost] the retry goes through the normal backoff.
class _ForcedReconnect implements Exception {
  const _ForcedReconnect({this.networkLost = false});
  final bool networkLost;
}
