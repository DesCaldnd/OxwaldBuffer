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
import 'peer_transport.dart';

/// A reliable, ordered duplex byte stream carrying one peer session
/// (spec/lan.md §4): a TCP socket on the LAN, a GATT link over Bluetooth
/// (spec/bt.md). The session protocol — handshake, encrypted frames,
/// clip / file operations, limits — is the same on every carrier.
abstract interface class PeerCarrier {
  /// Bytes from the other side; done when it closed.
  Stream<List<int>> get input;

  /// Queues [bytes] for sending.
  void add(List<int> bytes);

  /// Completes when every queued byte was handed to the carrier.
  Future<void> flush();

  /// Closes at once (both directions), dropping unsent bytes.
  void destroy();
}

/// [PeerCarrier] over a TCP socket.
class SocketCarrier implements PeerCarrier {
  SocketCarrier(this.socket) {
    unawaited(socket.done.then((_) {}, onError: (Object _) {}));
  }
  final Socket socket;

  @override
  Stream<List<int>> get input => socket;
  @override
  void add(List<int> bytes) => socket.add(bytes);
  @override
  Future<void> flush() => socket.flush();
  @override
  void destroy() => socket.destroy();
}

/// A carrier removed from [set] when destroyed (transports close every
/// open carrier on stop).
class TrackedCarrier implements PeerCarrier {
  TrackedCarrier(PeerCarrier inner, Set<PeerCarrier> set)
    : _inner = inner,
      _set = set;
  final PeerCarrier _inner;
  final Set<PeerCarrier> _set;

  @override
  Stream<List<int>> get input => _inner.input;
  @override
  void add(List<int> bytes) => _inner.add(bytes);
  @override
  Future<void> flush() => _inner.flush();
  @override
  void destroy() {
    _set.remove(this);
    _inner.destroy();
  }
}

/// Timeouts and limits of the session protocol; carriers differ (a BLE
/// link moves ~10–100 KB/s, a LAN socket megabytes).
class PeerProtocolOptions {
  const PeerProtocolOptions({
    this.handshakeTimeout = const Duration(seconds: 5),
    this.transferTimeout = const Duration(seconds: 60),
    this.fileIdleTimeout = const Duration(seconds: 15),
    this.fileFirstFrameTimeout = const Duration(seconds: 120),
    this.maxFileServes = 2,
    this.maxFileBytes,
    this.sealHellos = false,
  });

  /// Limit for the whole handshake (both hellos and finishes).
  final Duration handshakeTimeout;

  /// Limit for one whole clip / announce operation (after the handshake).
  final Duration transferTimeout;

  /// File downloads have no overall deadline: a frame not received (or
  /// not accepted by the carrier) for this long aborts the transfer.
  final Duration fileIdleTimeout;

  /// Limit for the first answer to a file request (the holder verifies
  /// its whole copy first).
  final Duration fileFirstFrameTimeout;

  /// Concurrent file downloads served to peers; more are answered BUSY.
  final int maxFileServes;

  /// Largest file served / downloaded over this carrier (null = no limit
  /// beyond the namespace's). Checked by both sides.
  final int? maxFileBytes;

  /// Hellos travel encrypted under a namespace key ([sealHello]): their
  /// device id and static key are hidden from non-members. Bluetooth
  /// (spec/bt.md §6: GATT links are unencrypted and can be sniffed, and a
  /// replayed tag makes a device connect and send its hello to anybody);
  /// both sides of a carrier must agree.
  final bool sealHellos;
}

/// `nonce(12) ‖ AES-GCM(k_seal, nonce, LanHello, aad = lp(label) ‖
/// lp(role))` with `k_seal = HKDF(k_hello, lp("buffer/v1/bt/hello-seal") ‖
/// lp(namespace))` — a sealed hello ([PeerProtocolOptions.sealHellos]).
Future<Uint8List> sealHello(Uint8List key, LanRole role, LanHello h) async {
  final nonce = randomBytes(12);
  return concatBytes([
    nonce,
    await aesGcmSeal(key, nonce, h.writeToBuffer(), aad: _helloAad(role)),
  ]);
}

/// The hello inside a sealed [frame]; throws [LanHandshakeException] when
/// it does not open (not a member, tampered, wrong role).
Future<LanHello> openSealedHello(
  Uint8List key,
  LanRole role,
  List<int> frame,
) async {
  if (frame.length < 12 + 16) {
    throw const LanHandshakeException('short sealed hello');
  }
  try {
    return LanHello.fromBuffer(
      await aesGcmOpen(
        key,
        frame.sublist(0, 12),
        frame.sublist(12),
        aad: _helloAad(role),
      ),
    );
  } on LanHandshakeException {
    rethrow;
  } catch (_) {
    throw const LanHandshakeException('sealed hello does not open');
  }
}

List<int> _helloAad(LanRole role) => concatBytes([
  lpString('buffer/v1/bt/hello'),
  lpString(role.label),
]);

/// Key of sealed hellos for the namespace of [keys].
Future<Uint8List> helloSealKey(LanKeys keys) => hkdfSha256(
  ikm: keys.hello,
  salt: Uint8List(32),
  info: concatBytes([
    lpString('buffer/v1/bt/hello-seal'),
    lpString(keys.namespace),
  ]),
);

/// Largest handshake frame (hello / finish).
const maxHandshakeFrame = 1024;

/// Largest frame carrying clip metadata (info, signature, end, ack).
const maxMetaFrame = 16 * 1024;

/// Most chunks a delivered clip may have (clients use 1 MiB chunks).
const maxPeerChunks = 16384;

/// An authenticated client session on a carrier.
class PeerConnection {
  PeerConnection._(this.carrier, this.reader);
  final PeerCarrier carrier;
  final FrameReader reader;
  late final FrameCipher tx;
  late final FrameCipher rx;
  bool _closed = false;

  /// Sends one encrypted frame.
  Future<void> send(LanFrame f) async =>
      carrier.add(encodeFrame(await tx.seal(f.writeToBuffer())));

  /// Next encrypted frame (body at most [maxBytes]).
  Future<LanFrame> receive({required int maxBytes, Duration? timeout}) async =>
      LanFrame.fromBuffer(
        await rx.open(
          await reader.next(maxBytes: maxBytes + 16, timeout: timeout),
        ),
      );

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    carrier.destroy();
    await reader.cancel();
  }
}

/// The LAN session protocol (spec/lan.md §4, §8.3), independent of the
/// carrier: authenticated X25519 handshake bound to the namespace
/// `proof_key`, AES-GCM frames with per-direction counters, and the clip /
/// file announce / file request operations. One instance per transport;
/// [attach] binds it to a namespace session.
class PeerProtocol {
  PeerProtocol({this.options = const PeerProtocolOptions()});

  final PeerProtocolOptions options;

  PeerContext? _ctx;
  LanKeys? _keys;

  /// Client hello nonces already seen (handshake replay protection).
  final _seenNonces = <String>{};

  /// Counters for diagnostics and tests.
  int rejectedHandshakes = 0;
  int acceptedConnections = 0;

  /// File chunk frames sent to peers (diagnostics, tests).
  int fileChunksSent = 0;
  int _serving = 0;

  /// Downloads currently served to peers (diagnostics, tests).
  int get activeFileServes => _serving;

  /// Called with the device id of every peer that completed a handshake
  /// (either side).
  void Function(String deviceId)? onAuthenticated;

  void _authenticated(String deviceId) {
    try {
      onAuthenticated?.call(deviceId);
    } catch (_) {
      // Diagnostics only.
    }
  }

  PeerContext? get context => _ctx;
  LanKeys? get keys => _keys;
  bool get isAttached => _ctx != null;

  void attach(PeerContext context, LanKeys keys) {
    _ctx = context;
    _keys = keys;
    _sealKey = null;
  }

  Future<Uint8List>? _sealKey;

  /// [h] as a handshake frame body (sealed when configured).
  Future<List<int>> _helloOut(LanKeys keys, LanRole role, LanHello h) async {
    if (!options.sealHellos) return h.writeToBuffer();
    return sealHello(await (_sealKey ??= helloSealKey(keys)), role, h);
  }

  /// The hello of a handshake frame body [b] sent by [role].
  Future<LanHello> _helloIn(LanKeys keys, LanRole role, List<int> b) async {
    if (!options.sealHellos) return LanHello.fromBuffer(b);
    return openSealedHello(await (_sealKey ??= helloSealKey(keys)), role, b);
  }

  void detach() {
    _ctx = null;
    _keys = null;
  }

  bool _rememberNonce(List<int> nonce) {
    final k = hexEncode(nonce);
    if (!_seenNonces.add(k)) return false;
    while (_seenNonces.length > 4096) {
      _seenNonces.remove(_seenNonces.first);
    }
    return true;
  }

  int get _maxChunk {
    final m = _ctx?.maxChunkSize ?? 0;
    return m > 0 ? m : 1 << 20;
  }

  // ------------------------------------------------------------ receiving

  /// Serves one incoming session on [c] (the responder side): handshake,
  /// then the operation selected by the first frame. Never throws; the
  /// caller closes [c] afterwards.
  Future<void> serve(PeerCarrier c) async {
    try {
      await _serve(c);
    } on LanHandshakeException {
      rejectedHandshakes++;
    } catch (_) {
      // Carrier error, timeout, malformed frame: the connection is dropped.
    }
  }

  Future<void> _serve(PeerCarrier s) async {
    final ctx = _ctx;
    final keys = _keys;
    if (ctx == null || keys == null) return;
    final r = FrameReader(s.input);
    try {
      final deadline = DateTime.now().add(options.handshakeTimeout);
      Duration left() => deadline.difference(DateTime.now());
      final ch = await _helloIn(
        keys,
        LanRole.client,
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
      s.add(encodeFrame(await _helloOut(keys, LanRole.server, sh)));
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
      _authenticated(ch.deviceId);
      final rx = FrameCipher(k.clientToServer);
      final tx = FrameCipher(k.serverToClient);
      final maxChunk = _maxChunk;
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

  /// Streams a file held locally to the authenticated member [peer]:
  /// `file` frames (info, chunks, signature) then `end`, or one `ack`
  /// refusal. Every frame must be accepted by the carrier within
  /// [PeerProtocolOptions.fileIdleTimeout] (a stalled reader is dropped).
  Future<void> _serveFile(
    PeerCarrier s,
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
        await ack(LanAckStatus.LAN_ACK_STATUS_BUSY);
        return;
      } catch (_) {
        await ack(LanAckStatus.LAN_ACK_STATUS_REJECTED);
        return;
      }
      if (stream == null) {
        await ack(LanAckStatus.LAN_ACK_STATUS_NOT_FOUND);
        return;
      }
      final cap = options.maxFileBytes;
      var first = true;
      await for (final m in stream) {
        if (first &&
            cap != null &&
            m.hasInfo() &&
            m.info.header.plaintextSize.toInt() > cap) {
          // Too large for this carrier: the requester goes elsewhere
          // (cancels the serve stream).
          await ack(LanAckStatus.LAN_ACK_STATUS_REJECTED);
          return;
        }
        first = false;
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

  /// Runs the handshake as the client on [c], expecting the member device
  /// [deviceId] on the other side. Closes [c] on failure.
  Future<PeerConnection> connect(PeerCarrier c, String deviceId) async {
    final ctx = _ctx;
    final keys = _keys;
    if (ctx == null || keys == null) {
      c.destroy();
      throw StateError('transport stopped');
    }
    final r = FrameReader(c.input);
    final conn = PeerConnection._(c, r);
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
      c.add(encodeFrame(await _helloOut(keys, LanRole.client, ch)));
      final sh = await _helloIn(
        keys,
        LanRole.server,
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
      c.add(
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
      _authenticated(deviceId);
      return conn;
    } catch (_) {
      await conn.close();
      rethrow;
    }
  }

  /// Frames delivering [clip] (info, chunks, signature, end).
  static List<LanFrame> clipFrames(PeerClip clip) => [
    for (final m in clip.messages) LanFrame(clip: m),
    LanFrame(end: LanClipEnd()),
  ];

  /// Frames announcing the file [info].
  static List<LanFrame> announceFrames(FileInfo info) => [
    LanFrame(fileAnnounce: LanFileAnnounce(info: info)),
  ];

  /// Opens a session to [deviceId] over the carrier from [dial], sends
  /// [frames] and returns the peer's ack. Throws [LanHandshakeException]
  /// when the peer is not the expected member device, carrier / timeout
  /// errors otherwise.
  Future<LanAckStatus> request(
    Future<PeerCarrier> Function() dial,
    String deviceId,
    List<LanFrame> frames,
  ) async {
    final c = await connect(await dial(), deviceId);
    try {
      return await () async {
        for (final f in frames) {
          await c.send(f);
        }
        await c.carrier.flush();
        final ack = await c.receive(
          maxBytes: maxMetaFrame - 16,
          timeout: options.transferTimeout,
        );
        if (!ack.hasAck()) throw const LanHandshakeException('no ack');
        return ack.ack.status;
      }().timeout(options.transferTimeout);
    } finally {
      await c.close();
    }
  }

  /// Downloads [fileId] from [deviceId] (reached through [dial]) starting
  /// at [fromChunk]: the holder's Download message sequence. Fails with
  /// [PeerFileUnavailable] when the holder refuses (or the file exceeds
  /// [PeerProtocolOptions.maxFileBytes]), carrier / timeout / handshake
  /// errors otherwise; cancelling closes the connection. At most one frame
  /// is buffered ahead of the consumer.
  Stream<DownloadResponse> openFile(
    Future<PeerCarrier> Function() dial,
    String deviceId,
    String fileId,
    int fromChunk,
  ) {
    late final StreamController<DownloadResponse> ctl;
    PeerConnection? conn;
    var cancelled = false;
    Completer<void>? resumed;
    void wake() {
      final w = resumed;
      resumed = null;
      if (w != null && !w.isCompleted) w.complete();
    }

    Future<void> pump() async {
      if (_ctx == null) throw const PeerFileUnavailable('transport stopped');
      final c = conn = await connect(await dial(), deviceId);
      if (cancelled) return;
      await c.send(
        LanFrame(
          fileRequest: LanFileRequest(fileId: fileId, fromChunk: fromChunk),
        ),
      );
      await c.carrier.flush();
      final maxChunk = _maxChunk;
      final cap = options.maxFileBytes;
      var max = maxMetaFrame;
      var first = true;
      while (!cancelled) {
        final f = await c.receive(
          maxBytes: max,
          timeout: first
              ? options.fileFirstFrameTimeout
              : options.fileIdleTimeout,
        );
        if (f.hasEnd()) return;
        if (f.hasAck()) {
          throw PeerFileUnavailable(f.ack.status.name);
        }
        if (!f.hasFile()) throw const LanHandshakeException('bad file frame');
        if (first &&
            cap != null &&
            f.file.hasInfo() &&
            f.file.info.header.plaintextSize.toInt() > cap) {
          throw const PeerFileUnavailable('too large for this transport');
        }
        first = false;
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
}
