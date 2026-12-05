import 'dart:async';
import 'dart:typed_data';

import 'package:fixnum/fixnum.dart';
import 'package:grpc/grpc.dart';
import 'package:protobuf/well_known_types/google/protobuf/timestamp.pb.dart';

import '../api/errors.dart';
import '../auth/auth_manager.dart';
import '../crypto/bytes.dart';
import '../crypto/clip_crypto.dart';
import '../crypto/envelope.dart' show CryptoFormatException;
import '../crypto/opaque.dart';
import '../crypto/primitives.dart';
import '../crypto/signing.dart';
import '../crypto/uuid.dart';
import '../gen/buffer/v1/clips.pbgrpc.dart';
import '../gen/buffer/v1/common.pb.dart';
import '../gen/buffer/v1/errors.pbenum.dart';
import '../gen/buffer/v1/events.pbgrpc.dart';
import '../gen/buffer/v1/files.pb.dart';
import '../keys/key_manager.dart';
import '../lan/peer_transport.dart';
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

/// Creates a one-shot timer (injectable for tests).
typedef TimerFactory = Timer Function(Duration duration, void Function() callback);

Timer _defaultTimer(Duration d, void Function() f) => Timer(d, f);

/// A clip waiting to be pushed: final content (after the §13.5 downgrade)
/// and its sensitive TTL.
class _Outgoing {
  _Outgoing(this.payload, this.ttlSeconds);
  final ClipPayload payload;
  final int ttlSeconds;

  /// The encrypted clip once sealed (and possibly already delivered to
  /// nearby devices): re-sent with the same clip id (spec/lan.md §5).
  PeerClip? sealed;
}

/// The in-flight requests of a resync ([SyncEngine._startResync]).
class _PendingResync {
  _PendingResync(
      {required this.before, required this.listing, required this.envelopes}) {
    // Awaited later (or abandoned): errors must not go unhandled meanwhile.
    listing.ignore();
    envelopes.ignore();
  }

  /// History ids when the listing was requested.
  final Set<String> before;

  /// Ids removed while the listing is in flight (not brought back).
  final removed = <String>{};
  final Future<ListHistoryResponse> listing;
  final Future<void> envelopes;
}

/// Content of a clip after the shared validation ([SyncEngine._openClip]).
class _Opened {
  const _Opened(this.payload, this.signature, this.signed);
  final ClipPayload payload;
  final SignatureStatus signature;
  final bool signed;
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
    TimerFactory? timer,
    this.rotationCheckInterval = const Duration(hours: 1),
  })  : _clips = clips,
        _eventsClient = events,
        _delay = delay ?? ((d) => Future<void>.delayed(d)),
        _backoff = backoff ?? Backoff(),
        _clock = clock ?? DateTime.now,
        _timer = timer ?? _defaultTimer,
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
  final TimerFactory _timer;
  final Future<void> Function()? _resetTransport;

  /// Period of the scheduled-rotation check while online (CONTRACT.md
  /// §13.6: hourly), driven by heartbeats.
  final Duration rotationCheckInterval;
  DateTime? _lastRotationCheck;

  /// Local expiry of sensitive clips (contract v1.2): id → timer.
  final _expiryTimers = <String, Timer>{};
  final _expiredLocally = <String>{};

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

  /// Direct delivery to nearby devices (`LanPeers`, spec/lan.md): every
  /// pushed clip is also handed to it, sealed once with the same clip id.
  PeerClipSink? peers;

  /// Ids of clips delivered by a nearby device and announced
  /// ([ClipAddedEvent]) before the server's `ClipAdded`, which then must
  /// not announce them again.
  final _peerDelivered = <String>{};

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
  _Outgoing? _queued;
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
  final _inflightFetch = <String, Future<HistoryItem>>{};

  ConnectionStatus get connection => _conn;
  Stream<ConnectionStatus> get connectionChanges => _connCtl.stream;
  List<HistoryItem> get history => _history;
  Stream<List<HistoryItem>> get historyChanges => _historyCtl.stream;
  HistoryItem? get current => _history.isEmpty ? null : _history.first;
  Stream<SyncEvent> get events => _eventsCtl.stream;
  ClipPayload? get queued => _queued?.payload;
  bool get isRunning => _running;
  bool get isSuspended => _suspended;

  /// HTML/Markdown and sensitive clips may be pushed: the server is v1.2
  /// (every client reads them, CONTRACT.md §13.5). Otherwise [pushClip]
  /// downgrades (and reports it).
  bool get canSendRichContent => auth.supportsV12;

  /// Pushes are sent as `CLIP_KIND_OPAQUE` (namespace option
  /// `hide_metadata`, CONTRACT.md §13.4).
  bool get hidesMetadata => auth.supportsV12 && auth.options.hideMetadata;

  /// Pushes carry a signature trailer (registered signing key, §13.3).
  bool get signsContent =>
      auth.supportsV12 && auth.signingKeyRegistered && auth.signingSeed != null;

  /// [pinClip] is available (v1.2 server with `max_pinned > 0`).
  bool get pinningSupported =>
      auth.supportsV12 && limits.maxPinned > 0;

  void _setConn(ConnectionStatus c) {
    if (c == _conn) return;
    _conn = c;
    _connCtl.add(c);
  }

  void _publish(List<HistoryItem> items) {
    _sortHistory(items);
    // History = every pinned clip + up to history_size others (§13.1).
    final max = limits.historySize == 0 ? 20 : limits.historySize;
    var others = 0;
    _history = List.unmodifiable([
      for (final h in items)
        if (h.pinned || others++ < max + 1) h
    ]);
    _syncExpiryTimers();
    _historyCtl.add(_history);
  }

  /// Uploading first, then newest first. Sort keys are computed once per
  /// item ([HistoryItem.time] builds a DateTime from a protobuf Timestamp
  /// on every call; doing that per comparison made each publish
  /// O(n log n) allocations — noticeable with history_size in the
  /// hundreds, where a resync publishes twice per prefetched clip).
  static void _sortHistory(List<HistoryItem> items) {
    if (items.length < 2) return;
    final keyed = [
      for (final h in items)
        (h, h.status == ClipItemStatus.uploading, h.time.microsecondsSinceEpoch)
    ]..sort((a, b) {
        if (a.$2 != b.$2) return a.$2 ? -1 : 1;
        return b.$3.compareTo(a.$3);
      });
    for (var i = 0; i < items.length; i++) {
      items[i] = keyed[i].$1;
    }
  }

  /// One timer per cached sensitive clip, firing at its `expires_at`
  /// (server time estimate): the local copy is dropped even if the server's
  /// `ClipDeleted` is late or the device is offline (CONTRACT.md §13.2).
  void _syncExpiryTimers() {
    final live = <String>{};
    for (final h in _history) {
      if (!h.isSensitive) continue;
      final at = h.expiresAt;
      if (at == null) continue;
      live.add(h.id);
      if (_expiryTimers.containsKey(h.id)) continue;
      final left = at.difference(auth.serverNow());
      _expiryTimers[h.id] =
          _timer(left.isNegative ? Duration.zero : left, () => _expire(h.id));
    }
    for (final id in _expiryTimers.keys.toList()) {
      if (!live.contains(id)) _expiryTimers.remove(id)?.cancel();
    }
  }

  void _expire(String id) {
    _expiryTimers.remove(id);
    if (_byId(id) == null || _eventsCtl.isClosed) return;
    _expiredLocally.add(id);
    _remove(id);
    _eventsCtl.add(ClipDeletedEvent(
        id, ClipDeletedReason.CLIP_DELETED_REASON_SENSITIVE_EXPIRED));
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
    for (final d in _removedInFlight) {
      d.add(id);
    }
    _publish(_history.where((h) => h.id != id).toList());
  }

  /// Shows history restored from the local cache (app start, before or
  /// without network): published like a listing — no [ClipAddedEvent], so
  /// nothing is auto-copied or announced again. Ignored once the history
  /// is not empty. Sensitive clips and clips whose `expires_at` passed are
  /// dropped. Cached payloads were authenticated when fetched: they count
  /// for replay detection and are not fetched again ([resync] keeps them).
  void seed(Iterable<HistoryItem> items) {
    if (_history.isNotEmpty || _historyCtl.isClosed) return;
    final now = auth.serverNow();
    final keep = <HistoryItem>[
      for (final h in items)
        if (!h.isSensitive && !(h.expiresAt?.isBefore(now) ?? false)) h
    ];
    if (keep.isEmpty) return;
    for (final h in keep) {
      if (h.payload != null) _sawAuthentic(h.info.header);
    }
    _publish(keep);
  }

  /// Ids removed while a [resync] listing or a [_download] is in flight,
  /// one set per request: a response that predates a removal must not bring
  /// the clip back.
  final _removedInFlight = <Set<String>>[];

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
    _maybeCheckRotation();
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
        final d = ev.clipDeleted;
        _remove(d.clipId);
        // Already announced by the local expiry timer.
        final dup = d.reason ==
                ClipDeletedReason.CLIP_DELETED_REASON_SENSITIVE_EXPIRED &&
            _expiredLocally.remove(d.clipId);
        if (!dup) _eventsCtl.add(ClipDeletedEvent(d.clipId, d.reason));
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
      case Event_Payload.clipPinned:
        _onClipPinned(ev.clipPinned);
      case Event_Payload.minLiveEpochChanged:
        await keys.onMinLiveEpoch(ev.minLiveEpochChanged.minLiveEpoch);
      case Event_Payload.namespaceSettingsChanged:
        final s = ev.namespaceSettingsChanged;
        await auth.applySettings(
            limits: s.hasLimits() ? s.limits : null,
            options: s.hasOptions() ? s.options : null);
        _publish([..._history]);
        _eventsCtl.add(NamespaceSettingsChangedEvent(limits, auth.options));
        _bg(keys.checkScheduledRotation());
      case Event_Payload.heartbeat:
        final hb = ev.heartbeat;
        if (hb.hasServerTime()) {
          auth.observeServerTime(hb.serverTime.toDateTime());
        }
      case Event_Payload.notSet:
        break;
    }
  }

  /// Hourly scheduled-rotation check while online (after the first
  /// Welcome of the session), driven by incoming events/heartbeats.
  void _maybeCheckRotation() {
    final last = _lastRotationCheck;
    if (last == null) return;
    final now = _clock();
    if (now.difference(last) < rotationCheckInterval) return;
    _lastRotationCheck = now;
    _bg(keys.checkScheduledRotation());
  }

  Future<void> _afterWelcome(Welcome w, bool resumed) async {
    // The listing and the envelopes are requested together with the
    // revision probe (one round trip instead of three) but applied only
    // after it and the Welcome's settings.
    final listing = resumed ? null : _startResync();
    try {
      // The server may have been upgraded/downgraded (restart = new
      // generation): re-read contract_revision before using v1.2 features.
      if (!resumed) await auth.probeContractRevision();
      await auth.applySettings(
          limits: w.hasLimits() ? w.limits : null,
          options: w.hasOptions() ? w.options : null);
    } catch (_) {
      if (listing != null) _removedInFlight.remove(listing.removed);
      rethrow;
    }
    if (listing != null) await _finishResync(listing);
    await keys.onWelcome(w);
    await keys.sweep();
    _lastRotationCheck = _clock();
    _bg(keys.checkScheduledRotation());
    await _flushQueue();
  }

  /// Server-managed fields of [fresh] (pin state, expiry, signed) applied
  /// to [known] without touching its (authenticated) header.
  static ClipInfo _serverFields(ClipInfo known, ClipInfo fresh) {
    final out = known.deepCopy()
      ..pinned = fresh.pinned
      ..pinnedByDeviceId = fresh.pinnedByDeviceId
      ..signed = fresh.signed;
    if (fresh.hasPinnedAt()) {
      out.pinnedAt = fresh.pinnedAt;
    } else {
      out.clearPinnedAt();
    }
    if (fresh.hasExpiresAt()) {
      out.expiresAt = fresh.expiresAt;
    } else {
      out.clearExpiresAt();
    }
    return out;
  }

  void _onClipPinned(ClipPinned e) {
    final known = _byId(e.clipId);
    HistoryItem? item;
    if (known != null) {
      final fresh = e.hasClip() && e.clip.header.clipId == e.clipId
          ? e.clip
          : (known.info.deepCopy()
            ..pinned = e.pinned
            ..pinnedByDeviceId = e.pinned ? e.byDeviceId : '');
      if (!e.pinned && !e.hasClip()) fresh.clearPinnedAt();
      item = known.copyWith(info: _serverFields(known.info, fresh));
      _upsert(item);
    } else if (e.pinned && e.hasClip()) {
      // A pinned clip we do not cache (e.g. evicted locally): show it.
      item = HistoryItem(
          info: e.clip,
          status: ClipItemStatus.encrypted,
          fromSelf: e.clip.header.senderDeviceId == auth.deviceId);
      _upsert(item);
      if (keys.keyFor(item.epoch) != null) _bg(fetch(item.id));
    }
    _eventsCtl.add(ClipPinnedEvent(e.clipId, e.pinned, e.byDeviceId, item));
  }

  /// Pins or unpins a clip for everybody (contract v1.2, CONTRACT.md
  /// §13.1). Idempotent. Throws [PinningUnsupportedException] (pre-v1.2
  /// server / `max_pinned == 0`), [TooManyPinnedException], or
  /// [BufferApiException] (`CLIP_NOT_FOUND`, …). Returns the updated item.
  Future<HistoryItem?> pinClip(String clipId, bool pinned) async {
    if (!pinningSupported) throw const PinningUnsupportedException();
    final PinClipResponse r;
    try {
      r = await auth.call(() =>
          _clips.pinClip(PinClipRequest(clipId: clipId, pinned: pinned)));
    } on BufferApiException catch (e) {
      if (e.has(ErrorReason.ERROR_REASON_TOO_MANY_PINNED)) {
        throw TooManyPinnedException(e.maxPinned ?? limits.maxPinned);
      }
      if (e.code == StatusCode.unimplemented) {
        throw const PinningUnsupportedException();
      }
      rethrow;
    }
    final known = _byId(clipId);
    if (known == null) return null;
    final item = known.copyWith(info: _serverFields(known.info, r.clip));
    _upsert(item);
    return item;
  }

  /// Full resync after a non-resumed Welcome.
  ///
  /// The listing replaces the cached history, except for changes that
  /// happened while it was in flight: clips added meanwhile (ClipAdded
  /// events, own pushes) are newer than the listing and kept; clips removed
  /// meanwhile (ClipDeleted, failed pushes) are not brought back.
  Future<void> resync() => _finishResync(_startResync());

  /// Sends the requests of a [resync]: `ListHistory` and, concurrently,
  /// `GetEnvelopes` (keys for the prefetch).
  _PendingResync _startResync() {
    final p = _PendingResync(
      before: {for (final h in _history) h.id},
      listing: auth.call(() => _clips.listHistory(ListHistoryRequest())),
      envelopes: keys.syncEnvelopes(),
    );
    _removedInFlight.add(p.removed);
    return p;
  }

  /// Applies the listing of [p], then prefetches and resyncs the files.
  Future<void> _finishResync(_PendingResync p) async {
    final removed = p.removed;
    final before = p.before;
    final ListHistoryResponse r;
    try {
      r = await p.listing;
    } finally {
      _removedInFlight.remove(removed);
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
      // Not listed: kept if added meanwhile, or delivered by a nearby
      // device and not on the server yet. A peer clip the server already
      // confirmed (has received_at) and no longer lists was deleted.
      for (final h in _history)
        if (!listed.contains(h.id) &&
            (!before.contains(h.id) ||
                (_peerDelivered.contains(h.id) && !h.info.hasReceivedAt())))
          h,
    ]);
    await p.envelopes;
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
    // Already announced when a nearby device delivered it (spec/lan.md).
    if (!_peerDelivered.remove(info.header.clipId)) {
      _eventsCtl.add(ClipAddedEvent(item));
    }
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
  Future<ClipPayload> fetch([String? clipId]) async =>
      (await fetchItem(clipId)).payload!;

  /// Like [fetch], but returns the history item the content comes from
  /// (with its payload): for "latest" it may differ from [current] (not yet
  /// listed, or a replay answered with the newest seen clip). Callers use
  /// its sensitivity and signature, not those of [current].
  Future<HistoryItem> fetchItem([String? clipId]) {
    final item = clipId == null ? current : _byId(clipId);
    if (item?.payload != null) {
      return Future.value(clipId == null ? _newestIfStale(item!) : item!);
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
  HistoryItem _newestIfStale(HistoryItem latest) {
    if (_olderThanSeen(latest.info.header)) {
      final id = _newestSeenId;
      final n = id == null ? null : _byId(id);
      if (n?.payload != null) return n!;
    }
    return latest;
  }

  Future<HistoryItem> _download(String? clipId) async {
    final existing = clipId == null ? null : _byId(clipId);
    if (existing != null) {
      _upsert(existing.copyWith(status: ClipItemStatus.loading));
    }
    // A ClipDeleted (or local delete) arriving while the Fetch is in flight
    // wins: the content is still returned to the caller, but the clip is not
    // put back into the history.
    final removed = <String>{};
    _removedInFlight.add(removed);
    try {
      // Sticky once a v1.2 server was seen: a downgrade must not silently
      // stop signature trailers (spec §15.4).
      final withSig = auth.signaturesExpected;
      final msgs = await auth.call(() => _clips
          .fetch(FetchRequest(
              clipId: clipId ?? '', includeSignature: withSig ? true : null))
          .toList());
      if (msgs.isEmpty || !msgs.first.hasInfo()) {
        throw ClipSequenceException('missing ClipInfo');
      }
      final info = msgs.first.info;
      final h = info.header;
      if (clipId != null && h.clipId != clipId) {
        throw ClipSequenceException(
            'server returned clip ${h.clipId} for $clipId');
      }
      final opened = await _openClip(info, msgs.skip(1), withSig: withSig);
      final prev = _byId(h.clipId);
      final stale = clipId == null && _olderThanSeen(h);
      final item = HistoryItem(
          info: info,
          status: ClipItemStatus.ready,
          payload: opened.payload,
          fromSelf: prev?.fromSelf ?? h.senderDeviceId == auth.deviceId,
          isReplay: (prev?.isReplay ?? false) || stale,
          signature: opened.signature);
      final result = stale ? _newestIfStale(item) : item;
      _sawAuthentic(h);
      if (!removed.contains(h.clipId)) _upsert(item);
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
    } finally {
      _removedInFlight.remove(removed);
    }
  }

  /// Validation shared by every way a clip's content arrives (server Fetch,
  /// nearby peer): header equal to the announced one, key of its epoch,
  /// chunks in order and authenticated, signature trailer only directly
  /// after the last chunk and decided only after every chunk authenticated
  /// (spec §15.4), opaque envelope opened strictly (§14.3).
  Future<_Opened> _openClip(ClipInfo info, Iterable<FetchResponse> rest,
      {required bool withSig}) async {
    final h = info.header;
    final announced = _byId(h.clipId)?.info.header;
    if (announced != null && !_sameHeader(announced, h)) {
      throw ClipSequenceException('clip header differs from the announced');
    }
    final k = keys.keyFor(h.epoch);
    if (k == null) throw MissingKeyException(h.epoch);
    final chunks = <EncryptedChunk>[];
    List<int>? signature;
    for (final m in rest) {
      if (signature != null) {
        throw ClipSequenceException('message after the signature');
      }
      if (m.hasChunk()) {
        chunks.add(m.chunk);
      } else if (withSig && m.hasSignature()) {
        // Only directly after the last chunk (CONTRACT.md §13.3).
        if (chunks.length != h.chunkCount) {
          throw ClipSequenceException('signature before the last chunk');
        }
        signature = m.signature.signature;
      } else {
        throw ClipSequenceException('unexpected message');
      }
    }
    final bytes = await decryptClip(
        namespace: auth.namespace, key: k, header: h, chunks: chunks);
    final payload = h.kind == ClipKind.CLIP_KIND_OPAQUE
        ? _openOpaque(bytes)
        : ClipPayload(kind: h.kind, mime: h.mime, bytes: bytes);
    // Decided only after every chunk authenticated (spec §15.4).
    final sigStatus = await keys.verifyContent(
        signature: signature,
        message: signature == null
            ? const []
            : await clipSignatureMessageFor(auth.namespace, h,
                await chunksHashOf([
                  for (final c in chunks) await chunkHash(c.ciphertext)
                ])),
        senderDeviceId: h.senderDeviceId,
        createdAt: h.createdAt.toDateTime());
    return _Opened(payload, sigStatus, signature != null);
  }

  // ------------------------------------------------------------ nearby peers

  /// A clip delivered directly by the nearby device [fromDeviceId]
  /// (already authenticated as that member by the transport, spec/lan.md).
  ///
  /// Goes through the same validation as a fetched clip ([_openClip]) plus:
  /// the sender must be the delivering device, the size within the
  /// namespace limits, and the authenticated `created_at` within
  /// [replaySkew] of local time (only fresh clips travel this way, so an
  /// old clip cannot be replayed as new). Peer clips have no server fields:
  /// ordered by `created_at`; a sensitive clip expires `ttl` after it
  /// arrived here (bounded by `created_at + ttl` too, see
  /// [HistoryItem.expiresAt]). A new clip is announced with
  /// [ClipAddedEvent] once — the server's later `ClipAdded` is not.
  Future<LanAckStatus> acceptPeerClip(String fromDeviceId, PeerClip clip) async {
    final h = clip.header;
    try {
      if (fromDeviceId == auth.deviceId || h.senderDeviceId != fromDeviceId) {
        return LanAckStatus.LAN_ACK_STATUS_REJECTED;
      }
      validateClipHeader(h);
      final size = h.plaintextSize.toInt();
      final max = h.kind == ClipKind.CLIP_KIND_TEXT
          ? limits.maxTextBytes.toInt()
          : limits.maxClipBytes.toInt();
      if (size == 0 || (max > 0 && size > max)) {
        return LanAckStatus.LAN_ACK_STATUS_REJECTED;
      }
      final now = _clock().toUtc();
      final created = _createdAt(h);
      if (created.isBefore(now.subtract(replaySkew)) ||
          created.isAfter(now.add(replaySkew))) {
        return LanAckStatus.LAN_ACK_STATUS_REJECTED;
      }
      if (_expiredLocally.contains(h.clipId) ||
          _peerDelivered.contains(h.clipId) ||
          _byId(h.clipId)?.payload != null) {
        return LanAckStatus.LAN_ACK_STATUS_DUPLICATE;
      }
      final opened =
          await _openClip(clip.info, clip.messages.skip(1), withSig: true);
      final cur = _byId(h.clipId);
      if (cur?.payload != null || _peerDelivered.contains(h.clipId)) {
        return LanAckStatus.LAN_ACK_STATUS_DUPLICATE;
      }
      if (_eventsCtl.isClosed) return LanAckStatus.LAN_ACK_STATUS_REJECTED;
      HistoryItem item;
      if (cur != null) {
        // Announced by the server meanwhile: keep its metadata.
        item = cur.copyWith(
            status: ClipItemStatus.ready,
            payload: opened.payload,
            signature: opened.signature);
      } else {
        var name = clip.info.senderDisplayName;
        var platform = clip.info.senderPlatform;
        for (final d in keys.devices) {
          if (d.info.deviceId == fromDeviceId) {
            name = d.info.displayName;
            platform = d.info.platform;
          }
        }
        final info = ClipInfo(
          header: h,
          senderDisplayName: name.length > 64 ? name.substring(0, 64) : name,
          senderPlatform: platform,
          ciphertextSize: Int64(size + 16 * h.chunkCount),
          signed: opened.signed,
        );
        final ttl = h.sensitiveTtlSeconds;
        if (ttl != 0) {
          info.expiresAt = Timestamp.fromDateTime(
              auth.serverNow().add(Duration(seconds: ttl)));
        }
        item = HistoryItem(
          info: info,
          status: ClipItemStatus.ready,
          payload: opened.payload,
          isReplay: _olderThanSeen(h),
          signature: opened.signature,
        );
        _peerDelivered.add(h.clipId);
        while (_peerDelivered.length > 256) {
          _peerDelivered.remove(_peerDelivered.first);
        }
      }
      _sawAuthentic(h);
      _upsert(item);
      if (cur == null) _eventsCtl.add(ClipAddedEvent(item));
      return LanAckStatus.LAN_ACK_STATUS_ACCEPTED;
    } catch (_) {
      return LanAckStatus.LAN_ACK_STATUS_REJECTED;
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
  /// See [pushClip] for contract v1.2 options and details.
  Future<PushResult> push(ClipPayload p, {bool auto = false}) async =>
      (await pushClip(p, auto: auto)).result;

  /// Encrypts and uploads [p] (contract v1.2 aware):
  ///
  /// * HTML/Markdown ([ClipPayload.html] / [ClipPayload.markdown]) and a
  ///   [sensitiveTtl] (10 s … 24 h) are used only if [canSendRichContent];
  ///   otherwise the clip is sent as plain text / non-sensitive and the
  ///   [PushOutcome] reports it (CONTRACT.md §13.5).
  /// * With `hide_metadata` the clip is sent as `CLIP_KIND_OPAQUE` (padded
  ///   inner envelope, spec §14; size limit = image limit on the padded
  ///   size).
  /// * With a registered signing key a signature trailer is appended.
  ///
  /// Throws [EmptyClipException], [ClipTooLargeException],
  /// [MissingKeyException], `CryptoFormatException` (bad kind/mime/TTL) or
  /// [BufferApiException].
  Future<PushOutcome> pushClip(ClipPayload p,
      {bool auto = false, Duration? sensitiveTtl}) async {
    if (p.bytes.isEmpty) throw EmptyClipException();
    if (p.kind == ClipKind.CLIP_KIND_OPAQUE) {
      throw CryptoFormatException('push the real kind; opaque is automatic');
    }
    validateClipKindMime(p.kind, p.mime);
    var ttl = sensitiveTtl?.inSeconds ?? 0;
    validateSensitiveTtl(ttl);
    final rich = canSendRichContent;
    var content = p;
    var downgraded = false;
    var dropped = false;
    if (p.isRichText && !rich) {
      content = p.toPlainText();
      downgraded = true;
      if (content.bytes.isEmpty) throw EmptyClipException();
    }
    if (ttl != 0 && !rich) {
      ttl = 0;
      dropped = true;
    }
    _checkSize(content);
    final h = await sha256(p.bytes);
    if (auto && _lastHash != null && constantTimeEquals(h, _lastHash!)) {
      return const PushOutcome(PushResult.duplicate);
    }
    if (keys.currentKey == null) throw MissingKeyException(keys.currentEpoch);
    _lastHash = h;
    final out = _Outgoing(content, ttl);
    PushOutcome outcome(PushResult r, [HistoryItem? item]) => PushOutcome(r,
        clipId: item?.id,
        downgradedToPlainText: downgraded,
        sensitiveDropped: dropped,
        opaque: item?.isOpaque ?? hidesMetadata,
        signed: item?.signed ?? false);
    if (_running && _conn != ConnectionStatus.online) {
      await _sealForPeers(out);
      _queued = out;
      return outcome(PushResult.queued);
    }
    try {
      return outcome(PushResult.sent, await _pushNow(out));
    } on BufferApiException catch (e) {
      if (e.isTransient && _running) {
        _queued = out;
        return outcome(PushResult.queued);
      }
      rethrow;
    }
  }

  /// Client-side limits (spec §14.4: opaque clips are checked on the padded
  /// size against the image limit, text content also against the text one).
  void _checkSize(ClipPayload c, {bool? opaque}) {
    final textMax = limits.maxTextBytes.toInt();
    final clipMax = limits.maxClipBytes.toInt();
    final max = c.isText ? textMax : clipMax;
    if (max > 0 && c.bytes.length > max) {
      throw ClipTooLargeException(c.bytes.length, max);
    }
    if (opaque ?? hidesMetadata) {
      final padded = opaquePlaintextSize(c.mime.length, c.bytes.length);
      if (clipMax > 0 && padded > clipMax) {
        throw ClipTooLargeException(padded, clipMax);
      }
    }
  }

  /// Inner content of a decrypted opaque clip (strict, spec §14.3).
  ClipPayload _openOpaque(Uint8List plaintext) {
    final inner = decodeOpaque(plaintext);
    final textMax = limits.maxTextBytes.toInt();
    if (inner.kind == ClipKind.CLIP_KIND_TEXT &&
        textMax > 0 &&
        inner.content.length > textMax) {
      throw CryptoFormatException('opaque text larger than max_text_bytes');
    }
    return ClipPayload(kind: inner.kind, mime: inner.mime, bytes: inner.content);
  }

  /// Encrypts [o] once: header, chunks and (with a registered signing key)
  /// the signature trailer (spec §15.2). The same sealed clip goes to the
  /// server and to nearby devices.
  Future<PeerClip> _seal(_Outgoing o, {required bool opaque}) async {
    final key = keys.currentKey;
    if (key == null) throw MissingKeyException(keys.currentEpoch);
    final p = o.payload;
    final plaintext = opaque
        ? encodeOpaque(OpaqueContent(kind: p.kind, mime: p.mime, content: p.bytes))
        : p.bytes;
    final header = newClipHeader(
      clipId: uuidV7(),
      epoch: keys.currentEpoch,
      senderDeviceId: auth.deviceId!,
      kind: opaque ? ClipKind.CLIP_KIND_OPAQUE : p.kind,
      mime: opaque ? opaqueMime : p.mime,
      plaintextSize: plaintext.length,
      chunkSize: chunkSize,
      createdAt: _clock(),
      sensitiveTtlSeconds: o.ttlSeconds,
    );
    final seed = signsContent ? auth.signingSeed : null;
    final enc = ClipEncryptor(namespace: auth.namespace, key: key, header: header);
    final hasher = seed == null ? null : ChunkHasher();
    final chunks = <EncryptedChunk>[];
    await for (final c in enc.encrypt(plaintext)) {
      await hasher?.add(c.ciphertext);
      chunks.add(c);
    }
    ContentSignature? signature;
    if (hasher != null) {
      signature = ContentSignature(
          signature: await signClipHash(
              seed!, auth.namespace, header, await hasher.sum()));
    }
    return PeerClip(
        info: ClipInfo(
            header: header,
            senderDisplayName: auth.device.displayName,
            senderPlatform: auth.device.platform,
            ciphertextSize: Int64(plaintext.length + 16 * header.chunkCount)),
        chunks: chunks,
        signature: signature);
  }

  void _toPeers(PeerClip clip) {
    final s = peers;
    if (s != null && s.isActive) _bg(s.deliver(clip));
  }

  /// Offline push with nearby devices around: seal now and deliver
  /// locally; the queued push later sends the same clip id to the server.
  Future<void> _sealForPeers(_Outgoing o) async {
    final s = peers;
    if (s == null || !s.isActive || keys.currentKey == null) return;
    if (o.ttlSeconds != 0 && !auth.supportsV12) return;
    try {
      final sealed = o.sealed = await _seal(o, opaque: hidesMetadata);
      _toPeers(sealed);
    } catch (_) {
      o.sealed = null; // The server push seals it again.
    }
  }

  Future<HistoryItem> _pushNow(_Outgoing o,
      {bool staleRetried = false, bool forceOpaque = false}) async {
    if (keys.currentKey == null) throw MissingKeyException(keys.currentEpoch);
    if (o.ttlSeconds != 0 && !auth.supportsV12) {
      // Never send a secret as a normal, persistent clip.
      throw StateError('sensitive clips need a contract v1.2 server');
    }
    final p = o.payload;
    final opaque = forceOpaque || hidesMetadata;
    var sealed = o.sealed;
    if (sealed == null ||
        sealed.header.epoch != keys.currentEpoch ||
        (sealed.header.kind == ClipKind.CLIP_KIND_OPAQUE) != opaque) {
      sealed = o.sealed = await _seal(o, opaque: opaque);
      _toPeers(sealed);
    }
    final header = sealed.header;
    final signed = sealed.signature != null;
    final pending = HistoryItem(
      info: sealed.info,
      status: ClipItemStatus.uploading,
      payload: p,
      fromSelf: true,
    );
    HistoryItem finish(ClipInfo info) {
      final done = HistoryItem(
          info: info,
          status: ClipItemStatus.ready,
          payload: p,
          fromSelf: true,
          signature:
              signed ? SignatureStatus.verified : SignatureStatus.unverified);
      _sawAuthentic(header);
      _upsert(done);
      return done;
    }

    _upsert(pending);
    final requests = sealed.pushRequests;
    try {
      final resp = await auth
          .call(() => _clips.push(Stream.fromIterable(requests)));
      return finish(resp.clip);
    } on BufferApiException catch (e) {
      // An earlier attempt of this very clip (same id) was stored although
      // its response was lost (spec/lan.md §5).
      if (e.has(ErrorReason.ERROR_REASON_CLIP_ALREADY_EXISTS)) {
        return finish(sealed.info.deepCopy()..signed = signed);
      }
      final stale = e.has(ErrorReason.ERROR_REASON_STALE_EPOCH) ||
          e.has(ErrorReason.ERROR_REASON_NO_EPOCH);
      // hide_metadata was enabled but we did not know yet (§13.4).
      final needOpaque = !opaque &&
          auth.supportsV12 &&
          e.has(ErrorReason.ERROR_REASON_OPAQUE_REQUIRED);
      if (stale || needOpaque) o.sealed = null;
      if (stale || needOpaque || e.isTransient) {
        _remove(header.clipId);
      } else {
        _upsert(pending.copyWith(status: ClipItemStatus.uploadFailed));
      }
      if (needOpaque) {
        await auth.applySettings(
            options: auth.options.deepCopy()..hideMetadata = true);
        _checkSize(p, opaque: true);
        return _pushNow(o, staleRetried: staleRetried, forceOpaque: true);
      }
      if (stale && !staleRetried) {
        await keys.refreshDevices();
        await keys.syncEnvelopes();
        return _pushNow(o, staleRetried: true, forceOpaque: forceOpaque);
      }
      rethrow;
    }
  }

  Future<void> _flushQueue() async {
    var q = _queued;
    if (q == null) return;
    _queued = null;
    // Re-check the server revision: it may have changed while offline.
    if (q.ttlSeconds != 0 && !canSendRichContent) {
      _eventsCtl.add(QueuedPushDroppedEvent(
          q.payload, Duration(seconds: q.ttlSeconds)));
      return;
    }
    if (q.payload.isRichText && !canSendRichContent) {
      q = _Outgoing(q.payload.toPlainText(), q.ttlSeconds);
      if (q.payload.bytes.isEmpty) return;
    }
    try {
      final item = await _pushNow(q);
      _eventsCtl.add(QueuedPushSentEvent(item));
    } on BufferApiException catch (e) {
      if (e.isTransient) _queued ??= q;
    }
  }

  /// Sensitive TTL to re-send [item] with (kept only if still allowed).
  Duration? _resendTtl(HistoryItem item) => item.sensitiveTtl;

  /// Re-uploads a failed own clip (same sensitivity).
  Future<void> retryUpload(String id) async {
    final item = _byId(id);
    if (item?.payload == null) return;
    _remove(id);
    await pushClip(item!.payload!, sensitiveTtl: _resendTtl(item));
  }

  /// "Сделать текущим": re-send an older clip (a sensitive clip stays
  /// sensitive with its TTL when allowed, §13.5).
  Future<void> makeCurrent(String id) async {
    final p = await fetch(id);
    final item = _byId(id);
    var ttl = item == null ? 0 : (_resendTtl(item)?.inSeconds ?? 0);
    if (!canSendRichContent) ttl = 0;
    final content = p.isRichText && !canSendRichContent ? p.toPlainText() : p;
    await _pushNow(_Outgoing(content, ttl));
    _lastHash = await sha256(p.bytes);
  }


  /// "Удалить у всех".
  Future<void> deleteClip(String id) async {
    try {
      await auth.call(() => _clips.deleteClip(DeleteClipRequest(clipId: id),
          options: interactiveCallOptions));
    } on BufferApiException catch (e) {
      if (!e.has(ErrorReason.ERROR_REASON_CLIP_NOT_FOUND)) rethrow;
    }
    _remove(id);
  }

  Future<void> dispose() async {
    await stop();
    for (final t in _expiryTimers.values) {
      t.cancel();
    }
    _expiryTimers.clear();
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
