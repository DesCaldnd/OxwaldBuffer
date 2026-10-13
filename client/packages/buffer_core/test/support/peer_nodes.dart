import 'dart:async';
import 'dart:typed_data';

import 'package:buffer_core/api.dart';
import 'package:buffer_core/crypto.dart';
import 'package:buffer_core/src/lan/peer_protocol.dart';
import 'package:buffer_core/src/lan/peer_transport.dart';
import 'package:fixnum/fixnum.dart';
import 'package:test/test.dart';

Future<void> until(
  bool Function() c, {
  String what = 'condition',
  Duration limit = const Duration(seconds: 5),
}) async {
  final sw = Stopwatch()..start();
  while (!c()) {
    if (sw.elapsed > limit) fail('timeout: $what');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

const peerNs = 'family';

/// A simulated member device for transport-level tests: identity, the
/// devices it accepts, what it received, and a file it can serve.
class PeerNode {
  PeerNode(this.id, this.proofKey, this.priv, this.pub);
  final String id;
  final Uint8List proofKey;
  final Uint8List priv;
  final Uint8List pub;

  /// device id → registered key (the namespace device list).
  final members = <String, Uint8List>{};
  final received = <(String, PeerClip)>[];
  final announced = <(String, FileInfo)>[];
  LanAckStatus answer = LanAckStatus.LAN_ACK_STATUS_ACCEPTED;
  int maxClip = 1 << 20;

  /// Files this node serves: file id → Download messages.
  final files = <String, List<DownloadResponse>>{};
  int serves = 0;

  static Future<PeerNode> create(String id, Uint8List proofKey) async {
    final priv = randomBytes(32);
    return PeerNode(id, proofKey, priv, await x25519PublicKey(priv));
  }

  /// Both know each other.
  static void link(Iterable<PeerNode> nodes) {
    for (final a in nodes) {
      for (final b in nodes) {
        if (!identical(a, b)) a.members[b.id] = b.pub;
      }
    }
  }

  PeerContext context({String namespace = peerNs}) => PeerContext(
    namespace: namespace,
    proofKey: proofKey,
    deviceId: id,
    staticPrivateKey: priv,
    staticPublicKey: pub,
    authorize: (d, k) async {
      final m = members[d];
      return m != null && constantTimeEquals(m, k);
    },
    onClip: (from, c) async {
      received.add((from, c));
      return answer;
    },
    maxClipBytes: () => maxClip,
    maxChunkSize: 1 << 16,
    onFileAnnounce: (from, info) async {
      announced.add((from, info));
      return LanAckStatus.LAN_ACK_STATUS_ACCEPTED;
    },
    serveFile: (to, fileId, from) async {
      final f = files[fileId];
      if (f == null) return null;
      serves++;
      return Stream.fromIterable([
        f.first,
        for (final m in f.skip(1))
          if (!m.hasChunk() || m.chunk.index >= from) m,
      ]);
    },
    memberDeviceIds: () => members.keys.toList(),
  );
}

PeerClip fakePeerClip(String sender, {int size = 40, int chunkSize = 16}) {
  final h = newClipHeader(
    clipId: uuidV7(),
    epoch: 1,
    senderDeviceId: sender,
    kind: ClipKind.CLIP_KIND_TEXT,
    mime: textMime,
    plaintextSize: size,
    chunkSize: chunkSize,
  );
  final chunks = <EncryptedChunk>[];
  for (var i = 0; i < h.chunkCount; i++) {
    final len = i < h.chunkCount - 1 ? chunkSize : size - i * chunkSize;
    chunks.add(
      EncryptedChunk(
        index: i,
        isLast: i == h.chunkCount - 1,
        ciphertext: randomBytes(len + 16),
      ),
    );
  }
  return PeerClip(
    info: ClipInfo(header: h, senderDisplayName: sender),
    chunks: chunks,
    signature: ContentSignature(signature: randomBytes(64)),
  );
}

/// A fake file as Download messages: info (header with [size] bytes in
/// chunks of [chunkSize]), random chunks, a signature.
List<DownloadResponse> fakeFile(
  String sender, {
  required int size,
  int chunkSize = 4096,
}) {
  final count = size == 0 ? 1 : (size + chunkSize - 1) ~/ chunkSize;
  final h = FileHeader(
    fileId: uuidV7(),
    epoch: 1,
    senderDeviceId: sender,
    plaintextSize: Int64(size),
    chunkSize: chunkSize,
    chunkCount: count,
  );
  return [
    DownloadResponse(info: FileInfo(header: h)),
    for (var i = 0; i < count; i++)
      DownloadResponse(
        chunk: EncryptedChunk(
          index: i,
          isLast: i == count - 1,
          ciphertext: randomBytes(
            (i < count - 1 ? chunkSize : size - i * chunkSize) + 16,
          ),
        ),
      ),
    DownloadResponse(signature: ContentSignature(signature: randomBytes(64))),
  ];
}

/// One end of an in-memory duplex byte stream ([MemoryCarrier.pair]).
class MemoryCarrier implements PeerCarrier {
  MemoryCarrier._();

  late MemoryCarrier _other;
  final _in = StreamController<List<int>>();
  bool _destroyed = false;

  /// Applied to every chunk this end sends (tampering in transit).
  List<int> Function(List<int> bytes)? tamper;

  /// Bytes sent by this end.
  int bytesSent = 0;

  static (MemoryCarrier, MemoryCarrier) pair() {
    final a = MemoryCarrier._();
    final b = MemoryCarrier._();
    a._other = b;
    b._other = a;
    return (a, b);
  }

  bool get destroyed => _destroyed;

  @override
  Stream<List<int>> get input => _in.stream;

  @override
  void add(List<int> bytes) {
    if (_destroyed || _other._destroyed) return;
    bytesSent += bytes.length;
    final t = tamper;
    _other._in.add(Uint8List.fromList(t == null ? bytes : t(bytes)));
  }

  @override
  Future<void> flush() async {
    if (_destroyed) throw StateError('carrier closed');
  }

  @override
  void destroy() {
    if (_destroyed) return;
    _destroyed = true;
    unawaited(_in.close());
    _other.destroy();
  }
}
