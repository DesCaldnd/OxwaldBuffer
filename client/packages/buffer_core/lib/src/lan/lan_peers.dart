import 'dart:async';
import 'dart:typed_data';

import '../auth/auth_manager.dart';
import '../crypto/bytes.dart';
import '../crypto/device_proof.dart';
import '../files/files_engine.dart';
import '../gen/buffer/v1/files.pb.dart';
import '../keys/key_manager.dart';
import '../sync/sync_engine.dart';
import '../bt/ble_radio.dart';
import '../bt/bt_transport.dart';
import 'lan_transport.dart';
import 'peer_transport.dart';

/// Local delivery state for the UI.
class LanStatus {
  const LanStatus({
    this.active = false,
    this.peers = 0,
    this.lanPeers = 0,
    this.lanActive = false,
    this.bluetoothActive = false,
    this.bluetoothPeers = 0,
    this.bluetoothState,
  });

  /// Some transport is running (discovery + receiver).
  final bool active;

  /// Nearby member devices currently known (all transports, each device
  /// once).
  final int peers;

  /// Nearby devices found on the local network.
  final int lanPeers;

  /// The LAN transport runs (UDP beacons: Android holds a multicast lock).
  final bool lanActive;

  /// Bluetooth discovery runs (radio on and permitted).
  final bool bluetoothActive;

  /// Nearby devices found over Bluetooth.
  final int bluetoothPeers;

  /// The Bluetooth radio's state while the Bluetooth transport runs (null:
  /// not running / not configured) — e.g. [BleRadioState.unauthorized]
  /// after the user denied the permission.
  final BleRadioState? bluetoothState;

  @override
  bool operator ==(Object other) =>
      other is LanStatus &&
      other.active == active &&
      other.peers == peers &&
      other.lanPeers == lanPeers &&
      other.lanActive == lanActive &&
      other.bluetoothActive == bluetoothActive &&
      other.bluetoothPeers == bluetoothPeers &&
      other.bluetoothState == bluetoothState;
  @override
  int get hashCode => Object.hash(
    active,
    peers,
    lanPeers,
    lanActive,
    bluetoothActive,
    bluetoothPeers,
    bluetoothState,
  );
  @override
  String toString() =>
      'LanStatus(active: $active, peers: $peers, lan: $lanPeers, '
      'bt: $bluetoothPeers${bluetoothActive ? ' on' : ''}'
      '${bluetoothState == null ? '' : ' ${bluetoothState!.name}'})';
}

/// Outcome of one [LanPeers.deliverDetailed].
class PeerDelivery {
  const PeerDelivery({required this.delivered, required this.transports});

  /// Devices that took the clip (new or duplicate).
  final int delivered;

  /// Transports a send was attempted over (by name) → whether at least one
  /// device took the clip over it. Empty: no nearby device was reachable.
  final Map<String, bool> transports;
}

/// Direct delivery of clips and files to nearby devices of one namespace
/// session (spec/lan.md): runs the [PeerTransport]s, authorizes peers
/// against the namespace device list, hands received clips to
/// [SyncEngine.acceptPeerClip] and announced files to
/// [FilesEngine.acceptPeerFile], and serves files held locally
/// ([FilesEngine.servePeerFile]). Installed as [SyncEngine.peers] and
/// [FilesEngine.peers].
class LanPeers implements PeerClipSink, PeerFileLink {
  LanPeers({
    required this.auth,
    required this.keys,
    required this.sync,
    required List<PeerTransport> transports,
    this.files,
    this.unknownRefreshInterval = const Duration(seconds: 30),
    this.catchUpWindow = const Duration(minutes: 5),
    DateTime Function()? clock,
  }) : transports = List.unmodifiable(transports),
       _clock = clock ?? DateTime.now {
    for (final t in transports) {
      _subs.add(t.peerChanges.listen((_) => _emit()));
      if (t is BtTransport) {
        _subs.add(t.radioStateChanges.listen((_) => _emit()));
      }
    }
    sync.peers = this;
    files?.peers = this;
  }

  /// [LanTransport] with [options].
  factory LanPeers.lan({
    required AuthManager auth,
    required KeyManager keys,
    required SyncEngine sync,
    FilesEngine? files,
    LanOptions options = const LanOptions(),
  }) => LanPeers(
    auth: auth,
    keys: keys,
    sync: sync,
    files: files,
    transports: [LanTransport(options: options)],
  );

  final AuthManager auth;
  final KeyManager keys;
  final SyncEngine sync;

  /// Files feed (null = clips only).
  final FilesEngine? files;
  final List<PeerTransport> transports;

  /// A device id missing from the cached device list triggers at most one
  /// device-list refresh per this interval (a member cannot make us hammer
  /// the server with made-up ids).
  final Duration unknownRefreshInterval;
  DateTime? _lastUnknownRefresh;
  Future<void>? _lookup;

  /// Own clips and file announcements of this long ago are kept for
  /// devices that come into range later — a phone opening the app (mobile
  /// apps run nearby delivery in the foreground only), a peer discovered a
  /// few seconds after the push: every newly nearby device gets the ones
  /// it has not acknowledged. Receivers accept a clip / announcement up to
  /// `SyncEngine.replaySkew` / `FilesEngine.peerSkew` (5 min) old.
  final Duration catchUpWindow;
  final DateTime Function() _clock;
  final _recent = <_Recent>[];
  Set<String> _nearbyBefore = const {};
  static const _recentMax = 16;

  final _subs = <StreamSubscription<Object?>>[];
  final _ctl = StreamController<LanStatus>.broadcast();
  LanStatus _status = const LanStatus();
  bool _wanted = false;
  Future<void> _op = Future.value();

  LanStatus get status => _status;
  Stream<LanStatus> get changes => _ctl.stream;

  @override
  bool get isActive => transports.any((t) => t.isRunning);

  /// Nearby devices across all transports (deduplicated by device id).
  int get peerCount => {
    for (final t in transports)
      if (t.isRunning)
        for (final p in t.peers) p.deviceId,
  }.length;

  int _peersOf(String transport) => {
    for (final t in transports)
      if (t.isRunning && t.name == transport)
        for (final p in t.peers) p.deviceId,
  }.length;

  BtTransport? get _bt {
    for (final t in transports) {
      if (t is BtTransport) return t;
    }
    return null;
  }

  void _emit() {
    _catchUp();
    final bt = _bt;
    final s = LanStatus(
      active: isActive,
      peers: peerCount,
      lanPeers: _peersOf('lan'),
      lanActive: transports.any((t) => t.name == 'lan' && t.isRunning),
      bluetoothActive: bt != null && bt.isRunning && bt.isLive,
      bluetoothPeers: _peersOf('bt'),
      bluetoothState: bt?.radioState,
    );
    if (s == _status) return;
    _status = s;
    if (!_ctl.isClosed) _ctl.add(s);
  }

  Future<void> _serial(Future<void> Function() f) {
    final next = _op.then((_) => f()).then((_) {}, onError: (Object _) {});
    _op = next;
    return next;
  }

  /// Transports switched off by the user / platform (by name); see
  /// [setTransportEnabled].
  final _disabled = <String>{};

  /// Whether the transport [name] may run (default: yes).
  bool transportEnabled(String name) => !_disabled.contains(name);

  /// Enables / disables the transport [name] ("lan", "bt"): a disabled one
  /// is stopped and not started by [setActive]. Calls are serialized.
  Future<void> setTransportEnabled(String name, bool enabled) {
    if (enabled) {
      _disabled.remove(name);
    } else {
      _disabled.add(name);
    }
    return _serial(() async {
      for (final t in transports) {
        if (t.name != name) continue;
        if (!enabled) {
          try {
            await t.stop();
          } catch (_) {}
        }
      }
      if (_wanted && enabled) await _startAll();
      _emit();
    });
  }

  /// Starts (needs an active session with keys) or stops every enabled
  /// transport. Idempotent; calls are serialized.
  Future<void> setActive(bool on) {
    _wanted = on;
    return _serial(() async {
      if (_wanted) {
        await _startAll();
      } else {
        await _stopAll();
      }
      _emit();
    });
  }

  /// Restarts running network transports (network changed: new
  /// addresses, sockets bound to a vanished interface). Bluetooth does not
  /// depend on the network and keeps running.
  Future<void> restart() => _serial(() async {
    if (!_wanted) return;
    for (final t in transports) {
      if (t is BtTransport) continue;
      try {
        await t.stop();
      } catch (_) {}
    }
    await _startAll();
    _emit();
  });

  Future<void> _startAll() async {
    final ctx = _context();
    if (ctx == null) return;
    for (final t in transports) {
      if (t.isRunning || _disabled.contains(t.name)) continue;
      try {
        await t.start(ctx);
      } catch (_) {
        await t.stop();
      }
    }
  }

  Future<void> _stopAll() async {
    for (final t in transports) {
      try {
        await t.stop();
      } catch (_) {
        // Already gone.
      }
    }
  }

  PeerContext? _context() {
    final id = auth.identity;
    final pk = auth.account == null ? auth.proofKey : keys.currentKey;
    if (id == null || pk == null) return null;
    return PeerContext(
      namespace: auth.namespace,
      proofKey: pk,
      deviceId: id.deviceId,
      staticPrivateKey: id.privateKey,
      staticPublicKey: id.publicKey,
      authorize: authorize,
      onClip: sync.acceptPeerClip,
      maxClipBytes: () => sync.limits.maxClipBytes.toInt(),
      maxChunkSize: sync.limits.maxChunkSize,
      onFileAnnounce: files?.acceptPeerFile,
      serveFile: files?.servePeerFile,
      memberDeviceIds: () => [
        for (final v in keys.devices)
          if (!v.isSelf &&
              v.proofValid &&
              !v.info.revoked &&
              !v.info.needsRelogin)
            v.info.deviceId,
      ],
    );
  }

  /// [deviceId] is a current member: listed by the server this session
  /// (not revoked, not waiting for a re-login), its device proof verifies
  /// with our `proof_key`, and its registered device key is
  /// [staticPublicKey]. A list restored from the local cache only
  /// ([KeyManager.seedDevices]) may be days old — a device revoked
  /// meanwhile would still be in it — so such a device is looked up on the
  /// server like an unknown one; only when the server's list has not been
  /// received in this session at all (offline since start) is the cached
  /// list used ([KeyManager.offlineDeviceInfo]).
  Future<bool> authorize(String deviceId, Uint8List staticPublicKey) async {
    if (deviceId == auth.deviceId) return false;
    var known = keys.serverDeviceInfo(deviceId);
    if (known == null) {
      // Not in the server's list (joined while we were offline?) or only
      // cached: ask the server, rate limited.
      await _lookUp(deviceId);
      // No server list at all (offline since start): the proven cached
      // list — no network is exactly when nearby delivery matters.
      known = keys.serverDeviceInfo(deviceId) ?? keys.offlineDeviceInfo(deviceId);
      if (known == null) return false;
    }
    if (known.revoked ||
        known.needsRelogin ||
        !constantTimeEquals(known.publicKey, staticPublicKey)) {
      return false;
    }
    for (final v in keys.devices) {
      if (v.info.deviceId != deviceId ||
          !constantTimeEquals(v.info.publicKey, known.publicKey)) {
        continue;
      }
      return v.proofValid && !v.info.revoked && !v.info.needsRelogin;
    }
    // Confirmed by the server (a lookup, DeviceJoined) but not (or not
    // with this key) in the device list yet: check its proof here.
    final account = auth.account;
    if (account != null) {
      return account.verifyDevice(auth.namespace, deviceId, known.publicKey);
    }
    final pk = auth.proofKey;
    if (pk == null) return false;
    return verifyDeviceProof(
      proofKey: pk,
      namespace: auth.namespace,
      deviceId: deviceId,
      publicKey: known.publicKey,
      proof: known.deviceProof,
    );
  }

  /// Device-list refresh for an id the server has not confirmed: at most
  /// one per [unknownRefreshInterval]; callers arriving while one runs
  /// share it (and see its result) instead of being turned away.
  Future<void> _lookUp(String deviceId) {
    final running = _lookup;
    if (running != null) return running;
    final now = DateTime.now();
    final last = _lastUnknownRefresh;
    if (last != null && now.difference(last) < unknownRefreshInterval) {
      return Future.value();
    }
    _lastUnknownRefresh = now;
    final f = _lookup = keys
        .deviceInfo(deviceId, refresh: true)
        .then((_) {}, onError: (Object _) {})
        .whenComplete(() => _lookup = null);
    return f;
  }

  // ------------------------------------------------------------ routing

  /// Priority of a transport: the LAN first (fast), then Bluetooth (slow,
  /// small payloads), then anything else.
  static int _rank(PeerTransport t) => switch (t.name) {
    'lan' => 0,
    'bt' => 1,
    _ => 2,
  };

  late final List<PeerTransport> _ordered = [...transports]
    ..sort((a, b) => _rank(a).compareTo(_rank(b)));

  /// Running transports that reach [deviceId] and carry [size] bytes
  /// (null = unknown size: only transports without a cap), best first.
  List<PeerTransport> routesTo(String deviceId, {int? size}) => [
    for (final t in _ordered)
      if (t.isRunning &&
          t.knows(deviceId) &&
          (t.maxPayloadBytes == null ||
              (size != null && size <= t.maxPayloadBytes!)))
        t,
  ];

  /// Transport that took the last clip delivered to each device
  /// (diagnostics, tests).
  final lastClipRoute = <String, String>{};

  /// Sends to [deviceId] over the best transport; on a carrier failure
  /// (unreachable, timeout, dropped link) the next one is tried. An answer
  /// of the peer (any ack) ends the attempt: another carrier would get the
  /// same answer.
  Future<(LanAckStatus, String)?> _route(
    String deviceId,
    int? size,
    Future<LanAckStatus> Function(PeerTransport t) send, {
    Set<String>? tried,
  }) async {
    for (final t in routesTo(deviceId, size: size)) {
      tried?.add(t.name);
      try {
        return (await send(t), t.name);
      } catch (_) {
        // Next transport.
      }
    }
    return null;
  }

  /// Delivers [clip] to every nearby device, each over its best transport
  /// (LAN if reachable, else Bluetooth when the clip fits its cap); the
  /// server push runs in parallel ([SyncEngine]). Receivers dedupe by
  /// clip id.
  @override
  Future<int> deliver(PeerClip clip) async =>
      (await deliverDetailed(clip)).delivered;

  /// [deliver] with the transports used: see [PeerDelivery].
  Future<PeerDelivery> deliverDetailed(PeerClip clip) async {
    final r = _remember(_Recent(_clock(), clip: clip));
    final tried = <String>{};
    final ok = <String>{};
    final results = await Future.wait([
      for (final d in nearby) _sendRecent(r, d, tried: tried, ok: ok),
    ]);
    return PeerDelivery(
      delivered: results.where(ackDelivered).length,
      transports: {for (final t in tried) t: ok.contains(t)},
    );
  }

  /// Announces own file [info] to every nearby device over its best
  /// transport (an announcement is small: Bluetooth carries it whatever
  /// the file size).
  @override
  Future<int> announceFile(FileInfo info) async {
    final r = _remember(_Recent(_clock(), file: info));
    final results = await Future.wait([
      for (final d in nearby) _sendRecent(r, d),
    ]);
    return results.where(ackDelivered).length;
  }

  _Recent _remember(_Recent r) {
    _prune();
    _recent.add(r);
    while (_recent.length > _recentMax) {
      _recent.removeAt(0);
    }
    return r;
  }

  void _prune() {
    final cutoff = _clock().subtract(catchUpWindow);
    _recent.removeWhere((r) => r.at.isBefore(cutoff));
  }

  /// Sends [r] to [d] unless it took it or a send is under way.
  Future<LanAckStatus?> _sendRecent(
    _Recent r,
    String d, {
    Set<String>? tried,
    Set<String>? ok,
  }) async {
    if (r.acked.contains(d) || !r.sending.add(d)) return null;
    try {
      final clip = r.clip;
      final file = r.file;
      final res = clip != null
          ? await _route(
              d,
              clip.header.plaintextSize.toInt(),
              (t) => t.sendClip(d, clip),
              tried: tried,
            )
          : await _route(d, 0, (t) => t.sendFileAnnounce(d, file!));
      if (res != null && ackDelivered(res.$1)) {
        r.acked.add(d);
        if (clip != null) lastClipRoute[d] = res.$2;
        ok?.add(res.$2);
      }
      return res?.$1;
    } finally {
      r.sending.remove(d);
    }
  }

  /// Devices that came into range get the recent clips and announcements
  /// they have not acknowledged, oldest first.
  void _catchUp() {
    final now = nearby.toSet();
    final fresh = now.difference(_nearbyBefore);
    _nearbyBefore = now;
    if (fresh.isEmpty) return;
    _prune();
    if (_recent.isEmpty) return;
    final pending = List.of(_recent);
    for (final d in fresh) {
      unawaited(() async {
        for (final r in pending) {
          try {
            await _sendRecent(r, d);
          } catch (_) {}
        }
      }());
    }
  }

  @override
  List<String> get nearby => {
    for (final t in _ordered)
      if (t.isRunning)
        for (final p in t.peers) p.deviceId,
  }.toList();

  @override
  bool canReach(String deviceId) =>
      transports.any((t) => t.isRunning && t.knows(deviceId));

  /// Size of a file of the feed (null when unknown).
  int? _fileSize(String fileId) {
    final f = files;
    if (f == null) return null;
    for (final i in f.state.items) {
      if (i.info.header.fileId == fileId) {
        return i.info.header.plaintextSize.toInt();
      }
    }
    return null;
  }

  /// Downloads from [deviceId] over the LAN if it is reachable there,
  /// else over Bluetooth if the file fits its cap (never otherwise: the
  /// caller then uses another peer or the server). A carrier that fails
  /// before the first message falls back to the next transport.
  @override
  Stream<DownloadResponse> openFile(
    String deviceId,
    String fileId,
    int fromChunk,
  ) async* {
    final routes = routesTo(deviceId, size: _fileSize(fileId));
    if (routes.isEmpty) {
      throw const PeerFileUnavailable('not reachable');
    }
    for (var i = 0; i < routes.length; i++) {
      var started = false;
      try {
        await for (final m in routes[i].openFile(deviceId, fileId, fromChunk)) {
          started = true;
          yield m;
        }
        return;
      } on PeerFileUnavailable catch (e) {
        // The holder's own answer (NOT_FOUND, BUSY …) holds for every
        // carrier; "not a nearby peer" / "too large" do not.
        if (started ||
            e.reason.startsWith('LAN_ACK_STATUS_') ||
            i == routes.length - 1) {
          rethrow;
        }
      } catch (_) {
        if (started || i == routes.length - 1) rethrow;
      }
    }
  }

  Future<void> dispose() async {
    _wanted = false;
    await _serial(_stopAll);
    for (final s in _subs) {
      await s.cancel();
    }
    if (identical(sync.peers, this)) sync.peers = null;
    final f = files;
    if (f != null && identical(f.peers, this)) f.peers = null;
    for (final t in transports) {
      if (t is LanTransport) await t.dispose();
      if (t is BtTransport) await t.dispose();
    }
    await _ctl.close();
  }
}

/// An own clip or file announcement kept for late peers ([LanPeers]).
class _Recent {
  _Recent(this.at, {this.clip, this.file});
  final DateTime at;
  final PeerClip? clip;
  final FileInfo? file;

  /// Devices that accepted it (or had it).
  final acked = <String>{};

  /// Devices it is being sent to.
  final sending = <String>{};
}
