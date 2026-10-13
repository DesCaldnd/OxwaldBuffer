import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../crypto/bytes.dart';
import '../crypto/primitives.dart';
import '../gen/buffer/v1/clips.pb.dart';
import '../gen/buffer/v1/files.pb.dart';
import '../gen/buffer/v1/lan.pb.dart';
import 'framing.dart';
import 'lan_crypto.dart';
import 'lan_discovery.dart';
import 'peer_transport.dart';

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
}

/// Largest handshake frame (hello / finish).
const maxHandshakeFrame = 1024;

/// Largest frame carrying clip metadata (info, signature, end, ack).
const maxMetaFrame = 16 * 1024;

/// Most chunks a delivered clip may have (clients use 1 MiB chunks).
const maxPeerChunks = 16384;

class _Peer {
  _Peer(this.deviceId, this.address, this.port, this.lastSeen);
  final String deviceId;
  InternetAddress address;
  int port;
  DateTime lastSeen;
}

/// Wi-Fi / LAN [PeerTransport]: encrypted UDP beacons for discovery
/// ([LanDiscovery]) and one authenticated, encrypted TCP connection per
/// delivered clip (spec/lan.md).
class LanTransport implements PeerTransport {
  LanTransport({this.options = const LanOptions(), LanDiscovery? discovery})
    : _discoveryOverride = discovery;

  final LanOptions options;
  final LanDiscovery? _discoveryOverride;
  LanDiscovery? _discovery;

  /// The active discovery (null while stopped).
  LanDiscovery? get discovery => _discovery;

  @override
  String get name => 'lan';

  PeerContext? _ctx;
  LanKeys? _keys;
  ServerSocket? _server;
  StreamSubscription<LanSighting>? _sightingSub;
  Timer? _expiry;
  final _peers = <String, _Peer>{};
  final _peersCtl = StreamController<List<PeerInfo>>.broadcast();
  final _sockets = <Socket>{};
  int _incoming = 0;

  /// Client hello nonces already seen (handshake replay protection).
  final _seenNonces = <String>{};

  /// TCP port of the clip receiver (null while stopped).
  int? get port => _server?.port;

  /// Counters for diagnostics and tests.
  int rejectedHandshakes = 0;
  int acceptedConnections = 0;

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

  @override
  Future<void> start(PeerContext context) async {
    if (_server != null) return;
    _ctx = context;
    final keys = _keys = await LanKeys.derive(
      context.namespace,
      context.proofKey,
    );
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
        ..lastSeen = s.at;
      _peers[s.deviceId] = known;
      return;
    }
    _peers[s.deviceId] = _Peer(s.deviceId, s.address, s.tcpPort, s.at);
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
    for (final s in _sockets.toList()) {
      s.destroy();
    }
    _sockets.clear();
    _ctx = null;
    _keys = null;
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
    if (_incoming >= options.maxConnections || _ctx == null) {
      s.destroy();
      return;
    }
    _incoming++;
    _sockets.add(s);
    unawaited(s.done.then((_) {}, onError: (Object _) {}));
    unawaited(
      _serve(s)
          .then(
            (_) {},
            onError: (Object e) {
              if (e is LanHandshakeException) rejectedHandshakes++;
            },
          )
          .whenComplete(() {
            _incoming--;
            _sockets.remove(s);
            s.destroy();
          }),
    );
  }

  bool _rememberNonce(List<int> nonce) {
    final k = hexEncode(nonce);
    if (!_seenNonces.add(k)) return false;
    while (_seenNonces.length > 4096) {
      _seenNonces.remove(_seenNonces.first);
    }
    return true;
  }

  Future<void> _serve(Socket s) async {
    final ctx = _ctx!;
    final keys = _keys!;
    final r = FrameReader(s);
    try {
      final deadline = DateTime.now().add(options.handshakeTimeout);
      Duration left() => deadline.difference(DateTime.now());
      final ch = LanHello.fromBuffer(
        await r.next(maxBytes: maxHandshakeFrame, timeout: left()),
      );
      if (!await verifyHello(keys, LanRole.client, ch)) {
        throw const LanHandshakeException('bad client hello');
      }
      if (!_rememberNonce(ch.nonce)) {
        throw const LanHandshakeException('replayed client hello');
      }
      if (ch.deviceId == ctx.deviceId) {
        throw const LanHandshakeException('own device id');
      }
      final staticC = Uint8List.fromList(ch.staticPublicKey);
      if (!await ctx
          .authorize(ch.deviceId, staticC)
          .timeout(options.transferTimeout)) {
        throw const LanHandshakeException('device not authorized');
      }
      final eph = randomBytes(32);
      final sh = await makeHello(
        keys: keys,
        role: LanRole.server,
        deviceId: ctx.deviceId,
        staticPublicKey: ctx.staticPublicKey,
        ephemeralPublicKey: await x25519PublicKey(eph),
        peerNonce: ch.nonce,
      );
      s.add(encodeFrame(sh.writeToBuffer()));
      final k = await deriveSessionKeys(
        keys: keys,
        client: ch,
        server: sh,
        ee: await x25519(eph, ch.ephemeralPublicKey),
        se: await x25519(eph, staticC),
        es: await x25519(ctx.staticPrivateKey, ch.ephemeralPublicKey),
      );
      final fin = LanFinish.fromBuffer(
        await r.next(maxBytes: maxHandshakeFrame, timeout: left()),
      );
      if (!constantTimeEquals(await finishMac(k, LanRole.client), fin.mac)) {
        throw const LanHandshakeException('bad client finish');
      }
      s.add(
        encodeFrame(
          LanFinish(mac: await finishMac(k, LanRole.server)).writeToBuffer(),
        ),
      );
      acceptedConnections++;
      final rx = FrameCipher(k.clientToServer);
      final tx = FrameCipher(k.serverToClient);
      final maxChunk = ctx.maxChunkSize > 0 ? ctx.maxChunkSize : 1 << 20;
      final first = LanFrame.fromBuffer(
        await rx.open(
          await r.next(
            maxBytes: maxMetaFrame + 16,
            timeout: options.transferTimeout,
          ),
        ),
      );
      Future<void> ack(LanAckStatus status) async {
        s.add(
          encodeFrame(
            await tx.seal(
              LanFrame(ack: LanAck(status: status)).writeToBuffer(),
            ),
          ),
        );
        await s.flush().timeout(options.handshakeTimeout);
      }

      if (first.hasFileRequest()) {
        await _serveFile(s, tx, ch.deviceId, first.fileRequest, ctx, ack);
        return;
      }
      final LanAckStatus status;
      if (first.hasClip()) {
        status = await _receiveClip(
          r,
          rx,
          first,
          ch.deviceId,
          ctx,
          maxChunk,
        ).timeout(options.transferTimeout);
      } else if (first.hasFileAnnounce()) {
        status = await _receiveAnnounce(
          first.fileAnnounce,
          ch.deviceId,
          ctx,
          maxChunk,
        ).timeout(options.transferTimeout);
      } else {
        status = LanAckStatus.LAN_ACK_STATUS_REJECTED;
      }
      await ack(status);
    } finally {
      await r.cancel();
    }
  }

  Future<LanAckStatus> _receiveClip(
    FrameReader r,
    FrameCipher rx,
    LanFrame first,
    String peer,
    PeerContext ctx,
    int maxChunk,
  ) async {
    Future<LanFrame> frame(int max) async => LanFrame.fromBuffer(
      await rx.open(
        await r.next(maxBytes: max + 16, timeout: options.transferTimeout),
      ),
    );

    if (!first.hasClip() || !first.clip.hasInfo()) {
      return LanAckStatus.LAN_ACK_STATUS_REJECTED;
    }
    final info = first.clip.info;
    final h = info.header;
    final size = h.plaintextSize.toInt();
    if (h.senderDeviceId != peer ||
        h.chunkSize < 1 ||
        h.chunkSize > maxChunk ||
        size < 0 ||
        size > ctx.maxClipBytes() ||
        h.chunkCount < 1 ||
        h.chunkCount > maxPeerChunks) {
      return LanAckStatus.LAN_ACK_STATUS_REJECTED;
    }
    final chunks = <EncryptedChunk>[];
    ContentSignature? signature;
    var total = 0;
    final maxTotal = size + 16 * h.chunkCount;
    while (true) {
      final f = await frame(maxChunk + 1024);
      if (f.hasEnd()) break;
      if (!f.hasClip() || signature != null) {
        return LanAckStatus.LAN_ACK_STATUS_REJECTED;
      }
      final m = f.clip;
      if (m.hasChunk()) {
        total += m.chunk.ciphertext.length;
        if (chunks.length >= h.chunkCount || total > maxTotal) {
          return LanAckStatus.LAN_ACK_STATUS_REJECTED;
        }
        chunks.add(m.chunk);
      } else if (m.hasSignature()) {
        signature = m.signature;
      } else {
        return LanAckStatus.LAN_ACK_STATUS_REJECTED;
      }
    }
    try {
      return await ctx.onClip(
        peer,
        PeerClip(info: info, chunks: chunks, signature: signature),
      );
    } catch (_) {
      return LanAckStatus.LAN_ACK_STATUS_REJECTED;
    }
  }

  Future<LanAckStatus> _receiveAnnounce(
    LanFileAnnounce a,
    String peer,
    PeerContext ctx,
    int maxChunk,
  ) async {
    final cb = ctx.onFileAnnounce;
    final h = a.info.header;
    if (cb == null ||
        !a.hasInfo() ||
        h.senderDeviceId != peer ||
        h.chunkSize < 1 ||
        h.chunkSize > maxChunk) {
      return LanAckStatus.LAN_ACK_STATUS_REJECTED;
    }
    try {
      return await cb(peer, a.info);
    } catch (_) {
      return LanAckStatus.LAN_ACK_STATUS_REJECTED;
    }
  }

  int _serving = 0;

  /// Downloads currently served to peers (diagnostics, tests).
  int get activeFileServes => _serving;

  /// File chunk frames sent to peers (diagnostics, tests).
  int fileChunksSent = 0;

  /// Streams a file held locally to the authenticated member [peer]:
  /// `file` frames (info, chunks, signature) then `end`, or one `ack`
  /// refusal.
  /// Every frame must be accepted by the socket within
  /// [LanOptions.fileIdleTimeout] (a stalled reader is dropped).
  Future<void> _serveFile(
    Socket s,
    FrameCipher tx,
    String peer,
    LanFileRequest req,
    PeerContext ctx,
    Future<void> Function(LanAckStatus) ack,
  ) async {
    final serve = ctx.serveFile;
    if (serve == null) return ack(LanAckStatus.LAN_ACK_STATUS_REJECTED);
    if (_serving >= options.maxFileServes) {
      return ack(LanAckStatus.LAN_ACK_STATUS_BUSY);
    }
    _serving++;
    try {
      final Stream<DownloadResponse>? stream;
      try {
        stream = await serve(
          peer,
          req.fileId,
          req.fromChunk,
        ).timeout(options.fileFirstFrameTimeout);
      } on PeerServeBusy {
        return ack(LanAckStatus.LAN_ACK_STATUS_BUSY);
      } catch (_) {
        return ack(LanAckStatus.LAN_ACK_STATUS_REJECTED);
      }
      if (stream == null) return ack(LanAckStatus.LAN_ACK_STATUS_NOT_FOUND);
      await for (final m in stream) {
        if (m.hasChunk()) fileChunksSent++;
        s.add(encodeFrame(await tx.seal(LanFrame(file: m).writeToBuffer())));
        await s.flush().timeout(options.fileIdleTimeout);
      }
      s.add(
        encodeFrame(await tx.seal(LanFrame(end: LanClipEnd()).writeToBuffer())),
      );
      await s.flush().timeout(options.fileIdleTimeout);
    } finally {
      _serving--;
    }
  }

  // ------------------------------------------------------------ sending

  @override
  Future<int> deliver(PeerClip clip) =>
      _toAll((p) => sendTo(p.deviceId, p.address, p.port, clip));

  @override
  Future<int> announceFile(FileInfo info) => _toAll(
    (p) => _request(p.deviceId, p.address, p.port, [
      LanFrame(fileAnnounce: LanFileAnnounce(info: info)),
    ]),
  );

  Future<int> _toAll(Future<LanAckStatus> Function(_Peer) send) async {
    if (_ctx == null) return 0;
    final targets = _peers.values.toList();
    final results = await Future.wait([
      for (final p in targets)
        send(p).then<LanAckStatus?>((v) => v, onError: (Object _) => null),
    ]);
    return results
        .where(
          (s) =>
              s == LanAckStatus.LAN_ACK_STATUS_ACCEPTED ||
              s == LanAckStatus.LAN_ACK_STATUS_DUPLICATE,
        )
        .length;
  }

  /// Delivers [clip] to the device [deviceId] at [address]:[port]; returns
  /// its ack. Throws [LanHandshakeException] when the peer is not the
  /// expected member device, socket / timeout errors otherwise.
  Future<LanAckStatus> sendTo(
    String deviceId,
    InternetAddress address,
    int port,
    PeerClip clip,
  ) => _request(deviceId, address, port, [
    for (final m in clip.messages) LanFrame(clip: m),
    LanFrame(end: LanClipEnd()),
  ]);

  /// Sends [frames] on a new connection to [deviceId] and returns its ack.
  Future<LanAckStatus> _request(
    String deviceId,
    InternetAddress address,
    int port,
    List<LanFrame> frames,
  ) async {
    final c = await _connect(deviceId, address, port);
    try {
      return await () async {
        for (final f in frames) {
          c.socket.add(encodeFrame(await c.tx.seal(f.writeToBuffer())));
        }
        await c.socket.flush();
        final ack = LanFrame.fromBuffer(
          await c.rx.open(
            await c.reader.next(
              maxBytes: maxMetaFrame,
              timeout: options.transferTimeout,
            ),
          ),
        );
        if (!ack.hasAck()) throw const LanHandshakeException('no ack');
        return ack.ack.status;
      }().timeout(options.transferTimeout);
    } finally {
      await c.close();
    }
  }

  @override
  bool knows(String deviceId) => _ctx != null && _peers.containsKey(deviceId);

  @override
  Stream<DownloadResponse> openFile(
    String deviceId,
    String fileId,
    int fromChunk,
  ) {
    late final StreamController<DownloadResponse> ctl;
    _Conn? conn;
    var cancelled = false;
    Completer<void>? resumed;
    void wake() {
      final w = resumed;
      resumed = null;
      if (w != null && !w.isCompleted) w.complete();
    }

    Future<void> pump() async {
      final p = _peers[deviceId];
      final ctx = _ctx;
      if (p == null || ctx == null) {
        throw const PeerFileUnavailable('not a nearby peer');
      }
      final c = conn = await _connect(deviceId, p.address, p.port);
      if (cancelled) return;
      c.socket.add(
        encodeFrame(
          await c.tx.seal(
            LanFrame(
              fileRequest: LanFileRequest(fileId: fileId, fromChunk: fromChunk),
            ).writeToBuffer(),
          ),
        ),
      );
      await c.socket.flush();
      final maxChunk = ctx.maxChunkSize > 0 ? ctx.maxChunkSize : 1 << 20;
      var max = maxMetaFrame;
      var first = true;
      while (!cancelled) {
        final f = LanFrame.fromBuffer(
          await c.rx.open(
            await c.reader.next(
              maxBytes: max + 16,
              timeout: first
                  ? options.fileFirstFrameTimeout
                  : options.fileIdleTimeout,
            ),
          ),
        );
        first = false;
        if (f.hasEnd()) return;
        if (f.hasAck()) {
          throw PeerFileUnavailable(f.ack.status.name);
        }
        if (!f.hasFile()) throw const LanHandshakeException('bad file frame');
        max = maxChunk + 1024;
        ctl.add(f.file);
        // Consumer busy (writing to disk): wait before reading on, so at
        // most one chunk is buffered here.
        while (ctl.isPaused && !cancelled) {
          await (resumed = Completer<void>()).future;
        }
      }
    }

    ctl = StreamController<DownloadResponse>(
      onListen: () {
        pump()
            .then(
              (_) {},
              onError: (Object e, StackTrace st) {
                if (!cancelled && !ctl.isClosed) ctl.addError(e, st);
              },
            )
            .whenComplete(() async {
              await conn?.close();
              if (!ctl.isClosed) await ctl.close();
            });
      },
      onResume: wake,
      onCancel: () async {
        cancelled = true;
        wake();
        await conn?.close();
      },
    );
    return ctl.stream;
  }

  /// Connects to [deviceId] and runs the handshake as the client.
  Future<_Conn> _connect(
    String deviceId,
    InternetAddress address,
    int port,
  ) async {
    final ctx = _ctx;
    final keys = _keys;
    if (ctx == null || keys == null) throw StateError('transport stopped');
    final s = await Socket.connect(
      address,
      port,
      timeout: options.connectTimeout,
    );
    _sockets.add(s);
    unawaited(s.done.then((_) {}, onError: (Object _) {}));
    final r = FrameReader(s);
    final conn = _Conn(this, s, r);
    try {
      final hsTimeout = options.handshakeTimeout;
      final eph = randomBytes(32);
      final ch = await makeHello(
        keys: keys,
        role: LanRole.client,
        deviceId: ctx.deviceId,
        staticPublicKey: ctx.staticPublicKey,
        ephemeralPublicKey: await x25519PublicKey(eph),
      );
      s.add(encodeFrame(ch.writeToBuffer()));
      final sh = LanHello.fromBuffer(
        await r.next(maxBytes: maxHandshakeFrame, timeout: hsTimeout),
      );
      if (!await verifyHello(keys, LanRole.server, sh, peerNonce: ch.nonce)) {
        throw const LanHandshakeException('bad server hello');
      }
      final staticS = Uint8List.fromList(sh.staticPublicKey);
      if (sh.deviceId != deviceId ||
          !await ctx
              .authorize(sh.deviceId, staticS)
              .timeout(options.transferTimeout)) {
        throw const LanHandshakeException('server device not authorized');
      }
      final k = await deriveSessionKeys(
        keys: keys,
        client: ch,
        server: sh,
        ee: await x25519(eph, sh.ephemeralPublicKey),
        se: await x25519(ctx.staticPrivateKey, sh.ephemeralPublicKey),
        es: await x25519(eph, staticS),
      );
      s.add(
        encodeFrame(
          LanFinish(mac: await finishMac(k, LanRole.client)).writeToBuffer(),
        ),
      );
      final fin = LanFinish.fromBuffer(
        await r.next(maxBytes: maxHandshakeFrame, timeout: hsTimeout),
      );
      if (!constantTimeEquals(await finishMac(k, LanRole.server), fin.mac)) {
        throw const LanHandshakeException('bad server finish');
      }
      conn
        ..tx = FrameCipher(k.clientToServer)
        ..rx = FrameCipher(k.serverToClient);
      return conn;
    } catch (_) {
      await conn.close();
      rethrow;
    }
  }

  /// Releases the transport for good.
  Future<void> dispose() async {
    await stop();
    await _peersCtl.close();
  }
}

/// An authenticated client connection.
class _Conn {
  _Conn(this._t, this.socket, this.reader);
  final LanTransport _t;
  final Socket socket;
  final FrameReader reader;
  late FrameCipher tx;
  late FrameCipher rx;
  bool _closed = false;

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _t._sockets.remove(socket);
    socket.destroy();
    await reader.cancel();
  }
}
