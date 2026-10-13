import 'dart:async';
import 'dart:io';

import '../gen/buffer/v1/files.pb.dart';
import 'lan_address_book.dart';
import 'lan_crypto.dart';
import 'lan_discovery.dart';
import 'peer_protocol.dart';
import 'peer_transport.dart';

export 'peer_protocol.dart' show maxHandshakeFrame, maxMetaFrame, maxPeerChunks;

/// Tunables of the LAN transport (defaults for production; tests use
/// loopback addresses, explicit targets and short timeouts).
class LanOptions {
  const LanOptions({
    this.discoveryPort = UdpLanDiscovery.defaultPort,
    this.bindAddress,
    this.beaconTargets,
    this.beaconInterval = const Duration(seconds: 5),
    this.peerTimeout = const Duration(seconds: 17),
    this.connectTimeout = const Duration(seconds: 3),
    this.handshakeTimeout = const Duration(seconds: 5),
    this.transferTimeout = const Duration(seconds: 60),
    this.maxConnections = 8,
    this.maxPeers = 32,
    this.fileIdleTimeout = const Duration(seconds: 15),
    this.fileFirstFrameTimeout = const Duration(seconds: 120),
    this.maxFileServes = 2,
  });

  /// UDP port of discovery beacons (0 = ephemeral, tests).
  final int discoveryPort;

  /// Address the UDP and TCP sockets bind to (default: any IPv4).
  final InternetAddress? bindAddress;

  /// Beacon destinations; null = broadcast on [discoveryPort].
  final List<LanEndpoint>? beaconTargets;
  final Duration beaconInterval;

  /// A peer not heard from for this long is forgotten.
  final Duration peerTimeout;
  final Duration connectTimeout;

  /// Limit for the whole handshake (both hellos and finishes).
  final Duration handshakeTimeout;

  /// Limit for one whole connection (handshake + clip + ack).
  final Duration transferTimeout;

  /// Concurrent incoming connections; more are closed at once.
  final int maxConnections;

  /// Peers remembered from beacons (oldest dropped beyond).
  final int maxPeers;

  /// File downloads have no overall deadline: a frame not received (or a
  /// chunk not accepted by the socket) for this long aborts the transfer.
  final Duration fileIdleTimeout;

  /// Limit for the first answer to a file request: the holder re-encrypts
  /// and verifies its whole local copy before it sends anything.
  final Duration fileFirstFrameTimeout;

  /// Concurrent file downloads served to peers; more are answered BUSY.
  final int maxFileServes;

  /// The session protocol's timeouts and limits.
  PeerProtocolOptions get protocol => PeerProtocolOptions(
    handshakeTimeout: handshakeTimeout,
    transferTimeout: transferTimeout,
    fileIdleTimeout: fileIdleTimeout,
    fileFirstFrameTimeout: fileFirstFrameTimeout,
    maxFileServes: maxFileServes,
  );
}

class _Peer {
  _Peer(this.deviceId, this.address, this.port, this.lastSeen, this.udpPort);
  final String deviceId;
  InternetAddress address;
  int port;
  DateTime lastSeen;
  int udpPort;
}

/// Wi-Fi / LAN [PeerTransport]: encrypted UDP beacons for discovery
/// ([LanDiscovery]) and one authenticated, encrypted TCP connection per
/// operation ([PeerProtocol] over a [SocketCarrier]; spec/lan.md).
class LanTransport implements PeerTransport {
  LanTransport({
    this.options = const LanOptions(),
    LanDiscovery? discovery,
    LanAddressBook? addressBook,
  }) : _discoveryOverride = discovery,
       addressBook = addressBook ?? LanAddressBook() {
    _protocol.onAuthenticated = _onAuthenticated;
  }

  final LanOptions options;
  final LanDiscovery? _discoveryOverride;
  LanDiscovery? _discovery;

  /// Discovery endpoints of authenticated peers (unicast beacons,
  /// spec/lan.md §3.1).
  final LanAddressBook addressBook;

  late final PeerProtocol _protocol = PeerProtocol(options: options.protocol);

  /// The active discovery (null while stopped).
  LanDiscovery? get discovery => _discovery;

  @override
  String get name => 'lan';

  @override
  int? get maxPayloadBytes => null;

  ServerSocket? _server;
  StreamSubscription<LanSighting>? _sightingSub;
  Timer? _expiry;
  final _peers = <String, _Peer>{};
  final _peersCtl = StreamController<List<PeerInfo>>.broadcast();
  final _carriers = <PeerCarrier>{};
  int _incoming = 0;

  /// TCP port of the clip receiver (null while stopped).
  int? get port => _server?.port;

  /// Counters for diagnostics and tests.
  int get rejectedHandshakes => _protocol.rejectedHandshakes;
  int get acceptedConnections => _protocol.acceptedConnections;

  /// Downloads currently served to peers (diagnostics, tests).
  int get activeFileServes => _protocol.activeFileServes;

  /// File chunk frames sent to peers (diagnostics, tests).
  int get fileChunksSent => _protocol.fileChunksSent;

  @override
  bool get isRunning => _server != null;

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

  /// A handshake with [deviceId] succeeded: its beacon endpoint is worth
  /// remembering (unicast beacons).
  void _onAuthenticated(String deviceId) {
    final p = _peers[deviceId];
    if (p == null || p.udpPort <= 0) return;
    addressBook.remember(deviceId, LanEndpoint(p.address, p.udpPort));
  }

  @override
  Future<void> start(PeerContext context) async {
    if (_server != null) return;
    final keys = await LanKeys.derive(context.namespace, context.proofKey);
    _protocol.attach(context, keys);
    await addressBook.load();
    final server = _server = await ServerSocket.bind(
      options.bindAddress ?? InternetAddress.anyIPv4,
      0,
    );
    server.listen(_accept, onError: (Object _) {});
    final d = _discovery =
        _discoveryOverride ??
        UdpLanDiscovery(
          port: options.discoveryPort,
          bindAddress: options.bindAddress,
          targets: options.beaconTargets,
          interval: options.beaconInterval,
          unicastTargets: () => addressBook.endpoints,
        );
    _sightingSub = d.sightings.listen(_onSighting);
    try {
      await d.start(
        keys: keys,
        deviceId: context.deviceId,
        tcpPort: server.port,
      );
    } catch (_) {
      // No UDP (port taken, no network): still reachable for peers that
      // find us, and able to connect to peers we learn about later.
    }
    _expiry = Timer.periodic(
      Duration(
        milliseconds: (options.peerTimeout.inMilliseconds ~/ 3).clamp(50, 5000),
      ),
      (_) => _expire(),
    );
  }

  void _onSighting(LanSighting s) {
    final known = _peers.remove(s.deviceId);
    if (known != null) {
      known
        ..address = s.address
        ..port = s.tcpPort
        ..lastSeen = s.at
        ..udpPort = s.udpPort;
      _peers[s.deviceId] = known;
      return;
    }
    _peers[s.deviceId] = _Peer(
      s.deviceId,
      s.address,
      s.tcpPort,
      s.at,
      s.udpPort,
    );
    while (_peers.length > options.maxPeers) {
      _peers.remove(_peers.keys.first);
    }
    _emitPeers();
  }

  void _expire() {
    final cutoff = DateTime.now().subtract(options.peerTimeout);
    final before = _peers.length;
    _peers.removeWhere((_, p) => p.lastSeen.isBefore(cutoff));
    if (_peers.length != before) _emitPeers();
  }

  @override
  Future<void> stop() async {
    _expiry?.cancel();
    _expiry = null;
    await _sightingSub?.cancel();
    _sightingSub = null;
    await _discovery?.stop();
    _discovery = null;
    await _server?.close();
    _server = null;
    for (final c in _carriers.toList()) {
      c.destroy();
    }
    _carriers.clear();
    _protocol.detach();
    await addressBook.flush();
    if (_peers.isNotEmpty) {
      _peers.clear();
      _emitPeers();
    }
  }

  /// Forgets every peer and re-announces (network changed).
  void refresh() {
    if (_peers.isNotEmpty) {
      _peers.clear();
      _emitPeers();
    }
    _discovery?.announce();
  }

  // ------------------------------------------------------------ receiving

  void _accept(Socket s) {
    if (_incoming >= options.maxConnections || !_protocol.isAttached) {
      s.destroy();
      return;
    }
    _incoming++;
    final c = SocketCarrier(s);
    _carriers.add(c);
    unawaited(
      _protocol.serve(c).whenComplete(() {
        _incoming--;
        _carriers.remove(c);
        c.destroy();
      }),
    );
  }

  // ------------------------------------------------------------ sending

  @override
  Future<int> deliver(PeerClip clip) =>
      _toAll((p) => sendTo(p.deviceId, p.address, p.port, clip));

  @override
  Future<int> announceFile(FileInfo info) =>
      _toAll((p) => sendFileAnnounce(p.deviceId, info));

  @override
  Future<LanAckStatus> sendClip(String deviceId, PeerClip clip) {
    final p = _peers[deviceId];
    if (p == null || !_protocol.isAttached) {
      return Future.error(const PeerFileUnavailable('not a nearby peer'));
    }
    return sendTo(deviceId, p.address, p.port, clip);
  }

  @override
  Future<LanAckStatus> sendFileAnnounce(String deviceId, FileInfo info) {
    final p = _peers[deviceId];
    if (p == null || !_protocol.isAttached) {
      return Future.error(const PeerFileUnavailable('not a nearby peer'));
    }
    return _protocol.request(
      _dialer(p.address, p.port),
      deviceId,
      PeerProtocol.announceFrames(info),
    );
  }

  Future<int> _toAll(Future<LanAckStatus> Function(_Peer) send) async {
    if (!_protocol.isAttached) return 0;
    final targets = _peers.values.toList();
    final results = await Future.wait([
      for (final p in targets)
        send(p).then<LanAckStatus?>((v) => v, onError: (Object _) => null),
    ]);
    return results.where(ackDelivered).length;
  }

  /// Delivers [clip] to the device [deviceId] at [address]:[port]; returns
  /// its ack. Throws [LanHandshakeException] when the peer is not the
  /// expected member device, socket / timeout errors otherwise.
  Future<LanAckStatus> sendTo(
    String deviceId,
    InternetAddress address,
    int port,
    PeerClip clip,
  ) => _protocol.request(
    _dialer(address, port),
    deviceId,
    PeerProtocol.clipFrames(clip),
  );

  /// Opens a TCP carrier to [address]:[port] (closed on stop).
  Future<PeerCarrier> Function() _dialer(InternetAddress address, int port) =>
      () async {
        if (!_protocol.isAttached) throw StateError('transport stopped');
        final s = await Socket.connect(
          address,
          port,
          timeout: options.connectTimeout,
        );
        final c = TrackedCarrier(SocketCarrier(s), _carriers);
        _carriers.add(c);
        return c;
      };

  @override
  bool knows(String deviceId) =>
      _protocol.isAttached && _peers.containsKey(deviceId);

  @override
  Stream<DownloadResponse> openFile(
    String deviceId,
    String fileId,
    int fromChunk,
  ) {
    final p = _peers[deviceId];
    if (p == null || !_protocol.isAttached) {
      return Stream.error(const PeerFileUnavailable('not a nearby peer'));
    }
    return _protocol.openFile(
      _dialer(p.address, p.port),
      deviceId,
      fileId,
      fromChunk,
    );
  }

  /// Releases the transport for good.
  Future<void> dispose() async {
    await stop();
    await _peersCtl.close();
  }
}
