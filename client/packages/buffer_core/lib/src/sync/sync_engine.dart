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
import '../keys/key_manager.dart';
import 'backoff.dart';
import 'models.dart';

export 'models.dart';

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
    this.offlineAfterAttempts = 3,
  })  : _clips = clips,
        _eventsClient = events,
        _delay = delay ?? ((d) => Future<void>.delayed(d)),
        _backoff = backoff ?? Backoff() {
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
  final int offlineAfterAttempts;
  late final StreamSubscription<KeyState> _keySub;

  ServerLimits? _limits;
  ServerLimits get limits => _limits ?? auth.limits ?? ServerLimits(
      maxClipBytes: Int64(20 << 20), maxTextBytes: Int64(1 << 20), historySize: 20);
  set limits(ServerLimits l) => _limits = l;

  /// Test hook: overrides the 3×heartbeat watchdog.
  Duration? watchdogOverride;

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
  final _inflightFetch = <String, Future<ClipPayload>>{};

  ConnectionStatus get connection => _conn;
  Stream<ConnectionStatus> get connectionChanges => _connCtl.stream;
  List<HistoryItem> get history => _history;
  Stream<List<HistoryItem>> get historyChanges => _historyCtl.stream;
  HistoryItem? get current => _history.isEmpty ? null : _history.first;
  Stream<SyncEvent> get events => _eventsCtl.stream;
  ClipPayload? get queued => _queued;
  bool get isRunning => _running;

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

  void _remove(String id) =>
      _publish(_history.where((h) => h.id != id).toList());

  // ---------------------------------------------------------------- stream

  /// Starts the Subscribe loop (idempotent).
  void start() {
    if (_running) return;
    _running = true;
    _loopFuture = _loop();
  }

  Future<void> stop() async {
    _running = false;
    _watchdog?.cancel();
    _abort?.call(null);
    await _loopFuture;
    _loopFuture = null;
    _setConn(ConnectionStatus.idle);
  }

  Future<void> _loop() async {
    var first = true;
    while (_running) {
      if (first) _setConn(ConnectionStatus.connecting);
      first = false;
      Object? error;
      try {
        await _subscribeOnce();
      } on GrpcError catch (e) {
        error = BufferApiException.fromGrpc(e);
      } catch (e) {
        error = e;
      }
      _watchdog?.cancel();
      if (!_running) break;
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
      _setConn(_backoff.attempt >= offlineAfterAttempts
          ? ConnectionStatus.offline
          : ConnectionStatus.reconnecting);
      await _delay(_backoff.next());
    }
    _running = false;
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
  Future<void> resync() async {
    final r =
        await auth.call(() => _clips.listHistory(ListHistoryRequest()));
    final me = auth.deviceId;
    _publish([
      for (final c in r.clips)
        _byId(c.header.clipId)?.copyWith(info: c) ??
            HistoryItem(
                info: c,
                status: ClipItemStatus.encrypted,
                fromSelf: c.header.senderDeviceId == me),
    ]);
    await keys.syncEnvelopes();
    _prefetchAll();
  }

  void _onClipAdded(ClipInfo info) {
    final existing = _byId(info.header.clipId);
    final item = existing != null
        ? existing.copyWith(
            info: info,
            status: existing.payload != null
                ? ClipItemStatus.ready
                : existing.status)
        : HistoryItem(
            info: info,
            status: ClipItemStatus.encrypted,
            fromSelf: info.header.senderDeviceId == auth.deviceId);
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
  Future<ClipPayload> fetch([String? clipId]) {
    final item = clipId == null ? current : _byId(clipId);
    if (item?.payload != null) return Future.value(item!.payload!);
    final key = clipId ?? '';
    return _inflightFetch[key] ??=
        _download(clipId).whenComplete(() {
          _inflightFetch.remove(key);
        });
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
      _upsert(HistoryItem(
          info: info,
          status: ClipItemStatus.ready,
          payload: payload,
          fromSelf: prev?.fromSelf ?? h.senderDeviceId == auth.deviceId));
      return payload;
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
