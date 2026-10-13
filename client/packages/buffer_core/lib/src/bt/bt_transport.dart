import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import '../crypto/bytes.dart';
import '../gen/buffer/v1/files.pb.dart';
import '../lan/lan_crypto.dart';
import '../lan/peer_protocol.dart';
import '../lan/peer_transport.dart';
import 'ble_carrier.dart';
import 'ble_radio.dart';
import 'bt_crypto.dart';

/// Tunables of the Bluetooth transport (spec/bt.md).
class BtOptions {
  const BtOptions({
    this.maxPayloadBytes = 2 << 20,
    this.tagRotation = const Duration(minutes: 10),
    this.peerTimeout = const Duration(seconds: 30),
    this.connectTimeout = const Duration(seconds: 10),
    this.connectAttempts = 2,
    this.retryDelay = const Duration(seconds: 1),
    this.handshakeTimeout = const Duration(seconds: 20),
    this.transferTimeout = const Duration(minutes: 4),
    this.fileIdleTimeout = const Duration(minutes: 2),
    this.fileFirstFrameTimeout = const Duration(minutes: 2),
    this.maxIncoming = 4,
    this.maxOutgoing = 2,
    this.maxPeers = 32,
    this.maxFileServes = 1,
    this.window = defaultBleWindow,
    this.linger = const Duration(seconds: 2),
  });

  /// Largest clip `plaintext_size` / file size carried over Bluetooth
  /// (BLE moves ~10–100 KB/s). Larger payloads go over the LAN or the
  /// server only.
  final int maxPayloadBytes;

  /// A new random tag salt is advertised this often.
  final Duration tagRotation;

  /// A device not seen advertising for this long is forgotten.
  final Duration peerTimeout;

  /// Limit for one connection attempt (connect, discover, MTU, subscribe).
  final Duration connectTimeout;

  /// Connection attempts per operation (a BLE connect often fails once
  /// while the peer's radio is busy).
  final int connectAttempts;
  final Duration retryDelay;

  /// Session protocol timeouts (slower than the LAN's).
  final Duration handshakeTimeout;
  final Duration transferTimeout;
  final Duration fileIdleTimeout;
  final Duration fileFirstFrameTimeout;

  /// Concurrent links from centrals; more are dropped at once.
  final int maxIncoming;

  /// Concurrent links to peripherals; more operations wait.
  final int maxOutgoing;

  /// Devices remembered from advertisements.
  final int maxPeers;

  /// Concurrent file downloads served over Bluetooth.
  final int maxFileServes;

  /// Link-layer receive window (packets).
  final int window;

  /// After serving a session, the peripheral waits this long for the
  /// central to disconnect before dropping the link itself (the last
  /// notification must not be cut off).
  final Duration linger;

  PeerProtocolOptions get protocol => PeerProtocolOptions(
    handshakeTimeout: handshakeTimeout,
    transferTimeout: transferTimeout,
    fileIdleTimeout: fileIdleTimeout,
    fileFirstFrameTimeout: fileFirstFrameTimeout,
    maxFileServes: maxFileServes,
    maxFileBytes: maxPayloadBytes,
    sealHellos: true,
  );
}

class _BtPeer {
  _BtPeer(this.deviceId, this.address, this.lastSeen);
  final String deviceId;
  String address;
  DateTime lastSeen;
}

/// Bluetooth LE [PeerTransport] (spec/bt.md): discovery by advertised
/// rotating tags only members can attribute, and the LAN session protocol
/// ([PeerProtocol]) over a GATT link ([BleCarrier]). Small payloads only
/// ([BtOptions.maxPayloadBytes]).
class BtTransport implements PeerTransport {
  BtTransport({
    required this.radio,
    this.options = const BtOptions(),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final BleRadio radio;
  final BtOptions options;
  final DateTime Function() _clock;

  late final PeerProtocol _protocol = PeerProtocol(options: options.protocol);

  @override
  String get name => 'bt';

  @override
  int? get maxPayloadBytes => options.maxPayloadBytes;

  PeerContext? _ctx;
  BtKeys? _keys;
  bool _running = false;
  bool _live = false;
  bool _askedPermission = false;
  final _subs = <StreamSubscription<Object?>>[];
  Timer? _rotation;
  Timer? _expiry;
  final _peers = <String, _BtPeer>{};
  final _peersCtl = StreamController<List<PeerInfo>>.broadcast();
  final _stateCtl = StreamController<BleRadioState>.broadcast();
  final _carriers = <PeerCarrier>{};
  int _incoming = 0;
  int _outgoing = 0;
  final _outgoingWaiters = ListQueue<Completer<void>>();

  /// Tag UUID (hex) → (device id or null, when matched).
  final _tagCache = <String, (String?, DateTime, int)>{};
  final _matching = <String, Future<String?>>{};
  Future<void> _go = Future.value();

  /// Counters for diagnostics and tests.
  int get rejectedHandshakes => _protocol.rejectedHandshakes;
  int get acceptedConnections => _protocol.acceptedConnections;
  int get fileChunksSent => _protocol.fileChunksSent;

  /// Links dropped because [BtOptions.maxIncoming] were open.
  int droppedIncoming = 0;

  /// The tag currently advertised (tests).
  Uint8List? advertisedTag;

  /// The radio's state while running (null when stopped).
  BleRadioState? get radioState => _running ? radio.state : null;
  Stream<BleRadioState> get radioStateChanges => _stateCtl.stream;

  /// Discovery and the receiver run (radio ready).
  bool get isLive => _live;

  @override
  bool get isRunning => _running;

  @override
  List<PeerInfo> get peers => [
    for (final p in _peers.values)
      PeerInfo(deviceId: p.deviceId, transport: name, lastSeen: p.lastSeen),
  ];

  @override
  Stream<List<PeerInfo>> get peerChanges => _peersCtl.stream;

  void _emitPeers() {
    if (!_peersCtl.isClosed) _peersCtl.add(peers);
  }

  @override
  Future<void> start(PeerContext context) async {
    if (_running) return;
    final lan = await LanKeys.derive(context.namespace, context.proofKey);
    _keys = await BtKeys.derive(lan);
    final cap = options.maxPayloadBytes;
    final ctx = _ctx = context.withMaxClipBytes(() {
      final ns = context.maxClipBytes();
      return ns < cap ? ns : cap;
    });
    _protocol.attach(ctx, lan);
    _running = true;
    // Plugin stream errors and matching failures are not fatal (no
    // uncaught zone errors): the radio state / next sighting recovers.
    _subs.add(radio.stateChanges.listen(_onState, onError: (Object _) {}));
    _subs.add(
      radio.sightings.listen(
        (s) => unawaited(_onSighting(s).catchError((Object _) {})),
        onError: (Object _) {},
      ),
    );
    _subs.add(radio.incoming.listen(_accept, onError: (Object _) {}));
    _onState(radio.state);
    _expiry = Timer.periodic(
      Duration(
        milliseconds: (options.peerTimeout.inMilliseconds ~/ 3).clamp(50, 5000),
      ),
      (_) => _expire(),
    );
  }

  void _onState(BleRadioState s) {
    if (!_stateCtl.isClosed) _stateCtl.add(s);
    if (!_running) return;
    if (s == BleRadioState.unauthorized && !_askedPermission) {
      // Ask once per start; a denial keeps Bluetooth idle (graceful).
      _askedPermission = true;
      unawaited(
        radio.authorize().then((ok) {
          if (ok && _running) _onState(radio.state);
        }, onError: (Object _) {}),
      );
    }
    final want = s == BleRadioState.ready;
    _go = _go
        .then((_) async {
          if (want && _running && !_live) {
            await _goLive();
          } else if (!want && _live) {
            await _goDormant();
          }
        })
        .then((_) {}, onError: (Object _) {})
        .whenComplete(() {
          // Liveness changed: tell listeners again.
          if (!_stateCtl.isClosed) _stateCtl.add(radio.state);
        });
  }

  Future<void> _goLive() async {
    _live = true;
    if (radio.canAdvertise) {
      try {
        await _advertise();
        _rotation = Timer.periodic(
          options.tagRotation,
          (_) => unawaited(_advertise().catchError((Object _) {})),
        );
      } catch (_) {
        // Advertising refused (e.g. no peripheral support on this
        // adapter): central only.
      }
    }
    try {
      await radio.startScan();
    } catch (_) {
      // Scanning refused: peripheral only (peers find us).
    }
  }

  Future<void> _advertise() async {
    final ctx = _ctx;
    final keys = _keys;
    if (ctx == null || keys == null || !_live) return;
    final tag = await makeBtTag(keys, ctx.deviceId, now: _clock());
    await radio.startAdvertising(tag);
    advertisedTag = tag;
  }

  Future<void> _goDormant() async {
    _live = false;
    _rotation?.cancel();
    _rotation = null;
    advertisedTag = null;
    try {
      await radio.stopScan();
    } catch (_) {}
    try {
      await radio.stopAdvertising();
    } catch (_) {}
    for (final c in _carriers.toList()) {
      c.destroy();
    }
    if (_peers.isNotEmpty) {
      _peers.clear();
      _emitPeers();
    }
  }

  Future<void> _onSighting(BleSighting s) async {
    final ctx = _ctx;
    final keys = _keys;
    if (ctx == null || keys == null || !_live) return;
    for (final uuid in s.serviceUuids) {
      if (!isBtTag(uuid)) continue;
      final id = await _identify(keys, ctx, uuid);
      if (id == null || id == ctx.deviceId || !_running) continue;
      final known = _peers.remove(id);
      if (known != null) {
        known
          ..address = s.address
          ..lastSeen = s.at;
        _peers[id] = known;
        return;
      }
      _peers[id] = _BtPeer(id, s.address, s.at);
      while (_peers.length > options.maxPeers) {
        _peers.remove(_peers.keys.first);
      }
      _emitPeers();
      return;
    }
  }

  /// Device of the tag [uuid] (cached: advertisements repeat many times a
  /// second; an unknown tag is matched again when the device list changed,
  /// or after a minute; a matched one when the device list changed or
  /// after a tag window — a replayed old tag is not accepted for long and
  /// a revoked device stops matching).
  Future<String?> _identify(
    BtKeys keys,
    PeerContext ctx,
    List<int> uuid,
  ) async {
    final k = hexEncode(uuid);
    final now = _clock();
    final members = ctx.memberDeviceIds?.call() ?? const <String>[];
    final version = Object.hashAll(members);
    final hit = _tagCache[k];
    if (hit != null &&
        hit.$3 == version &&
        now.difference(hit.$2) <
            (hit.$1 != null ? btTagWindow : const Duration(minutes: 1))) {
      return hit.$1;
    }
    // The same advertisement arrives many times while being matched.
    final running = _matching[k];
    if (running != null) return running;
    final f = _matching[k] = matchBtTag(
      keys,
      uuid,
      members.where((d) => d != ctx.deviceId),
      now: now,
    );
    try {
      final id = await f;
      _tagCache[k] = (id, now, version);
      while (_tagCache.length > 256) {
        _tagCache.remove(_tagCache.keys.first);
      }
      return id;
    } finally {
      _matching.remove(k);
    }
  }

  void _expire() {
    final cutoff = _clock().subtract(options.peerTimeout);
    final before = _peers.length;
    _peers.removeWhere((_, p) => p.lastSeen.isBefore(cutoff));
    if (_peers.length != before) _emitPeers();
  }

  @override
  Future<void> stop() async {
    if (!_running) return;
    _running = false;
    _expiry?.cancel();
    _expiry = null;
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    await _go;
    if (_live) await _goDormant();
    for (final c in _carriers.toList()) {
      c.destroy();
    }
    _carriers.clear();
    for (final w in _outgoingWaiters) {
      if (!w.isCompleted) w.completeError(StateError('transport stopped'));
    }
    _outgoingWaiters.clear();
    _protocol.detach();
    _ctx = null;
    _keys = null;
    _askedPermission = false;
    _tagCache.clear();
    if (_peers.isNotEmpty) {
      _peers.clear();
      _emitPeers();
    }
  }

  // ------------------------------------------------------------ receiving

  void _accept(BleLink link) {
    if (!_running || !_live || _incoming >= options.maxIncoming) {
      droppedIncoming++;
      unawaited(link.close().then((_) {}, onError: (Object _) {}));
      return;
    }
    _incoming++;
    final c = BleCarrier(link, window: options.window);
    _carriers.add(c);
    unawaited(() async {
      try {
        await _protocol.serve(c);
        // Let the central read the last notification and disconnect.
        await link.done.timeout(options.linger, onTimeout: () {});
      } catch (_) {
        // Dropped.
      } finally {
        _incoming--;
        _carriers.remove(c);
        c.destroy();
      }
    }());
  }

  // ------------------------------------------------------------ sending

  Future<void> _acquireOutgoing() async {
    while (_outgoing >= options.maxOutgoing) {
      final w = Completer<void>();
      _outgoingWaiters.add(w);
      await w.future;
    }
    _outgoing++;
  }

  void _releaseOutgoing() {
    _outgoing--;
    while (_outgoingWaiters.isNotEmpty) {
      final w = _outgoingWaiters.removeFirst();
      if (!w.isCompleted) {
        w.complete();
        break;
      }
    }
  }

  /// Connects to [deviceId] (retrying [BtOptions.connectAttempts] times):
  /// a carrier that releases its outgoing slot when destroyed.
  Future<PeerCarrier> Function() _dialer(String deviceId) => () async {
    if (!_protocol.isAttached || !_live) throw StateError('transport stopped');
    await _acquireOutgoing();
    var released = false;
    void release() {
      if (released) return;
      released = true;
      _releaseOutgoing();
    }

    try {
      Object? last;
      for (var i = 0; i < options.connectAttempts; i++) {
        final p = _peers[deviceId];
        if (p == null || !_live) break;
        try {
          final link = await radio.connect(
            p.address,
            timeout: options.connectTimeout,
          );
          final c = _SlotCarrier(
            BleCarrier(link, window: options.window),
            _carriers,
            release,
          );
          _carriers.add(c);
          return c;
        } catch (e) {
          last = e;
          if (i + 1 < options.connectAttempts) {
            await Future<void>.delayed(options.retryDelay);
          }
        }
      }
      throw last ?? const PeerFileUnavailable('not a nearby peer');
    } catch (_) {
      release();
      rethrow;
    }
  };

  bool _fits(int size) => size >= 0 && size <= options.maxPayloadBytes;

  @override
  Future<int> deliver(PeerClip clip) async {
    final results = await Future.wait([
      for (final p in _peers.keys.toList())
        sendClip(
          p,
          clip,
        ).then<LanAckStatus?>((v) => v, onError: (Object _) => null),
    ]);
    return results.where(ackDelivered).length;
  }

  @override
  Future<int> announceFile(FileInfo info) async {
    final results = await Future.wait([
      for (final p in _peers.keys.toList())
        sendFileAnnounce(
          p,
          info,
        ).then<LanAckStatus?>((v) => v, onError: (Object _) => null),
    ]);
    return results.where(ackDelivered).length;
  }

  @override
  Future<LanAckStatus> sendClip(String deviceId, PeerClip clip) async {
    if (!knows(deviceId)) {
      throw const PeerFileUnavailable('not a nearby peer');
    }
    if (!_fits(clip.header.plaintextSize.toInt())) {
      throw const PeerFileUnavailable('too large for bluetooth');
    }
    return _protocol.request(
      _dialer(deviceId),
      deviceId,
      PeerProtocol.clipFrames(clip),
    );
  }

  @override
  Future<LanAckStatus> sendFileAnnounce(String deviceId, FileInfo info) async {
    if (!knows(deviceId)) {
      throw const PeerFileUnavailable('not a nearby peer');
    }
    return _protocol.request(
      _dialer(deviceId),
      deviceId,
      PeerProtocol.announceFrames(info),
    );
  }

  @override
  bool knows(String deviceId) =>
      _running && _live && _peers.containsKey(deviceId);

  @override
  Stream<DownloadResponse> openFile(
    String deviceId,
    String fileId,
    int fromChunk,
  ) {
    if (!knows(deviceId)) {
      return Stream.error(const PeerFileUnavailable('not a nearby peer'));
    }
    return _protocol.openFile(_dialer(deviceId), deviceId, fileId, fromChunk);
  }

  /// Releases the transport for good.
  Future<void> dispose() async {
    await stop();
    await _peersCtl.close();
    await _stateCtl.close();
  }
}

/// An outgoing carrier holding one of the [BtOptions.maxOutgoing] slots.
class _SlotCarrier extends TrackedCarrier {
  _SlotCarrier(super.inner, super.set, this._release);
  final void Function() _release;

  @override
  void destroy() {
    super.destroy();
    _release();
  }
}
