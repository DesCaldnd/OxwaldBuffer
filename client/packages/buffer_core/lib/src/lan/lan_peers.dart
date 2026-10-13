import 'dart:async';
import 'dart:typed_data';

import '../auth/auth_manager.dart';
import '../crypto/bytes.dart';
import '../crypto/device_proof.dart';
import '../files/files_engine.dart';
import '../gen/buffer/v1/files.pb.dart';
import '../keys/key_manager.dart';
import '../sync/sync_engine.dart';
import 'lan_transport.dart';
import 'peer_transport.dart';

/// Local delivery state for the UI.
class LanStatus {
  const LanStatus({this.active = false, this.peers = 0});

  /// Some transport is running (discovery + receiver).
  final bool active;

  /// Nearby member devices currently known.
  final int peers;

  @override
  bool operator ==(Object other) =>
      other is LanStatus && other.active == active && other.peers == peers;
  @override
  int get hashCode => Object.hash(active, peers);
  @override
  String toString() => 'LanStatus(active: $active, peers: $peers)';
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
  }) : transports = List.unmodifiable(transports) {
    for (final t in transports) {
      _subs.add(t.peerChanges.listen((_) => _emit()));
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

  void _emit() {
    final s = LanStatus(active: isActive, peers: peerCount);
    if (s == _status) return;
    _status = s;
    if (!_ctl.isClosed) _ctl.add(s);
  }

  Future<void> _serial(Future<void> Function() f) {
    final next = _op.then((_) => f()).then((_) {}, onError: (Object _) {});
    _op = next;
    return next;
  }

  /// Starts (needs an active session with keys) or stops every transport.
  /// Idempotent; calls are serialized.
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

  /// Restarts running transports (network changed: new addresses,
  /// sockets bound to a vanished interface).
  Future<void> restart() => _serial(() async {
    if (!_wanted) return;
    await _stopAll();
    await _startAll();
    _emit();
  });

  Future<void> _startAll() async {
    final ctx = _context();
    if (ctx == null) return;
    for (final t in transports) {
      if (t.isRunning) continue;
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
    final pk = auth.proofKey;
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
    );
  }

  /// [deviceId] is a current member: listed by the server this session
  /// (not revoked, not waiting for a re-login), its device proof verifies
  /// with our `proof_key`, and its registered device key is
  /// [staticPublicKey]. A list restored from the local cache only
  /// ([KeyManager.seedDevices]) may be days old — a device revoked
  /// meanwhile would still be in it — so it is not trusted: such a device
  /// is looked up on the server like an unknown one.
  Future<bool> authorize(String deviceId, Uint8List staticPublicKey) async {
    if (deviceId == auth.deviceId) return false;
    var known = keys.serverDeviceInfo(deviceId);
    if (known == null) {
      // Not in the server's list (joined while we were offline?) or only
      // cached: ask the server, rate limited.
      await _lookUp(deviceId);
      known = keys.serverDeviceInfo(deviceId);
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

  @override
  Future<int> deliver(PeerClip clip) async {
    var n = 0;
    for (final t in transports) {
      if (!t.isRunning) continue;
      try {
        n += await t.deliver(clip);
      } catch (_) {
        // Best effort: the server path still delivers.
      }
    }
    return n;
  }

  @override
  Future<int> announceFile(FileInfo info) async {
    var n = 0;
    for (final t in transports) {
      if (!t.isRunning) continue;
      try {
        n += await t.announceFile(info);
      } catch (_) {
        // Best effort: the server's FileAdded still announces it.
      }
    }
    return n;
  }

  @override
  List<String> get nearby => {
    for (final t in transports)
      if (t.isRunning)
        for (final p in t.peers) p.deviceId,
  }.toList();

  @override
  bool canReach(String deviceId) =>
      transports.any((t) => t.isRunning && t.knows(deviceId));

  @override
  Stream<DownloadResponse> openFile(
    String deviceId,
    String fileId,
    int fromChunk,
  ) {
    for (final t in transports) {
      if (t.isRunning && t.knows(deviceId)) {
        return t.openFile(deviceId, fileId, fromChunk);
      }
    }
    return Stream.error(const PeerFileUnavailable('not reachable'));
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
    }
    await _ctl.close();
  }
}
