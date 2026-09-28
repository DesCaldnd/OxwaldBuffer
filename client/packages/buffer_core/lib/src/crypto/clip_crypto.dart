import 'dart:typed_data';

import 'package:fixnum/fixnum.dart';

import '../gen/buffer/v1/clips.pb.dart';
import '../gen/buffer/v1/common.pbenum.dart';
import 'package:protobuf/well_known_types/google/protobuf/timestamp.pb.dart';
import 'bytes.dart';
import 'envelope.dart';
import 'primitives.dart';

/// Chunk size clients MUST use (spec §8.3).
const defaultChunkSize = 1048576;

/// MIME of plain-text clips (v1).
const textMime = 'text/plain; charset=utf-8';

/// MIME of HTML text clips (contract v1.2, spec §8.5). The plaintext is the
/// markup source; receivers render it only on demand and sanitized.
const htmlMime = 'text/html; charset=utf-8';

/// MIME of Markdown text clips (contract v1.2, spec §8.5).
const markdownMime = 'text/markdown; charset=utf-8';

/// MIME types allowed for text clips (spec §8.5; Go `e2e.TextMimes`).
/// Clients <= 1.3 only accept [textMime] (CONTRACT.md §13.5).
const textMimes = [textMime, htmlMime, markdownMime];

/// MIME types allowed for image clips (spec §8.5; Go `e2e.ImageMimes`).
const imageMimes = ['image/png', 'image/jpeg', 'image/webp', 'image/gif'];

/// MIME of opaque clips (contract v1.2, spec §14; Go `e2e.MimeOpaque`).
const opaqueMime = 'application/octet-stream';

/// Range of a non-zero `ClipHeader.sensitive_ttl_seconds` (spec §8.2).
const minSensitiveTtlSeconds = 10;

/// Upper bound of a non-zero `ClipHeader.sensitive_ttl_seconds` (24 h).
const maxSensitiveTtlSeconds = 86400;

/// Label of the sensitive canonical-header extension (spec §8.2).
const sensitiveLabel = 'sensitive';

/// Kind/MIME pairing of spec §8.5 (Go `e2e.ValidateKindMime`): text → one of
/// [textMimes], image → one of [imageMimes], opaque → [opaqueMime]. Throws
/// [CryptoFormatException] otherwise (a sender must not smuggle an unknown
/// mime or kind into the receiver's clipboard).
void validateClipKindMime(ClipKind kind, String mime) {
  switch (kind) {
    case ClipKind.CLIP_KIND_TEXT:
      if (textMimes.contains(mime)) return;
    case ClipKind.CLIP_KIND_IMAGE:
      if (imageMimes.contains(mime)) return;
    case ClipKind.CLIP_KIND_OPAQUE:
      if (mime == opaqueMime) return;
    default:
      throw CryptoFormatException('unknown clip kind ${kind.value}');
  }
  throw CryptoFormatException(
      'mime "$mime" not allowed for kind ${kind.value}');
}

/// Transport rule of spec §8.2: `sensitive_ttl_seconds ∈ {0} ∪ [10, 86400]`.
/// Throws [CryptoFormatException] otherwise.
void validateSensitiveTtl(int ttlSeconds) {
  if (ttlSeconds == 0) return;
  if (ttlSeconds < minSensitiveTtlSeconds ||
      ttlSeconds > maxSensitiveTtlSeconds) {
    throw CryptoFormatException('sensitive_ttl_seconds $ttlSeconds outside '
        '{0} ∪ [$minSensitiveTtlSeconds, $maxSensitiveTtlSeconds]');
  }
}

/// Thrown on chunk index/is_last/length/count violations (spec §8.6).
class ClipSequenceException implements Exception {
  ClipSequenceException(this.message);
  final String message;
  @override
  String toString() => 'ClipSequenceException: $message';
}

int expectedChunkCount(int size, int chunkSize) =>
    size == 0 ? 1 : (size + chunkSize - 1) ~/ chunkSize;

/// Builds a fresh header with a random nonce prefix. A non-zero
/// [sensitiveTtlSeconds] (10…86400, contract v1.2) makes it a sensitive
/// clip (authenticated via the canonical header extension, spec §8.2).
ClipHeader newClipHeader({
  required String clipId,
  required int epoch,
  required String senderDeviceId,
  required ClipKind kind,
  required String mime,
  required int plaintextSize,
  int chunkSize = defaultChunkSize,
  DateTime? createdAt,
  int sensitiveTtlSeconds = 0,
}) {
  validateSensitiveTtl(sensitiveTtlSeconds);
  final t = (createdAt ?? DateTime.now()).toUtc();
  final micros = t.microsecondsSinceEpoch;
  return ClipHeader(
    clipId: clipId,
    epoch: epoch,
    senderDeviceId: senderDeviceId,
    kind: kind,
    mime: mime,
    plaintextSize: Int64(plaintextSize),
    chunkSize: chunkSize,
    chunkCount: expectedChunkCount(plaintextSize, chunkSize),
    noncePrefix: randomBytes(8),
    createdAt: Timestamp(
        seconds: Int64(micros ~/ 1000000), nanos: (micros % 1000000) * 1000),
    sensitiveTtlSeconds: sensitiveTtlSeconds == 0 ? null : sensitiveTtlSeconds,
  );
}

/// canonical_header of spec §8.2, including the v1.2 extension
/// `lp("sensitive") ‖ u32(sensitive_ttl_seconds)` when the TTL is non-zero
/// (nothing is appended for 0, so v1 headers encode byte-identically).
Uint8List canonicalClipHeader(String ns, ClipHeader h) => concatBytes([
      lpString('buffer/v1/clip'),
      lpString(ns),
      u32(h.epoch),
      lpString(h.clipId),
      lpString(h.senderDeviceId),
      u32(h.kind.value),
      lpString(h.mime),
      u64(h.plaintextSize.toInt()),
      u32(h.chunkSize),
      u32(h.chunkCount),
      lp(h.noncePrefix),
      u64(h.createdAt.seconds.toInt()),
      u32(h.createdAt.nanos),
      if (h.sensitiveTtlSeconds != 0) ...[
        lpString(sensitiveLabel),
        u32(h.sensitiveTtlSeconds),
      ],
    ]);

Future<Uint8List> clipAadBase(String ns, ClipHeader h) =>
    sha256(canonicalClipHeader(ns, h));

Uint8List chunkNonce(List<int> prefix, int i) => concatBytes([prefix, u32(i)]);

Uint8List chunkAad(List<int> aadBase, int i, bool isLast) =>
    concatBytes([aadBase, u32(i), u8(isLast ? 1 : 0)]);

/// Header consistency checks of spec §8.6 step 1.
void validateClipHeader(ClipHeader h) {
  void check(bool ok, String m) {
    if (!ok) throw CryptoFormatException(m);
  }

  check(h.noncePrefix.length == 8, 'nonce_prefix must be 8 bytes');
  check(h.chunkSize >= 1, 'chunk_size must be >= 1');
  check(!h.plaintextSize.isNegative, 'plaintext_size negative');
  check(
      h.chunkCount ==
          expectedChunkCount(h.plaintextSize.toInt(), h.chunkSize),
      'chunk_count inconsistent');
  check(h.createdAt.nanos >= 0 && h.createdAt.nanos <= 999999999,
      'created_at.nanos out of range');
  validateClipKindMime(h.kind, h.mime);
  validateSensitiveTtl(h.sensitiveTtlSeconds);
}

int _chunkLen(ClipHeader h, int i) {
  final size = h.plaintextSize.toInt();
  if (i < h.chunkCount - 1) return h.chunkSize;
  return size - (h.chunkCount - 1) * h.chunkSize;
}

/// Encrypts a plaintext into chunks (spec §8.4).
class ClipEncryptor {
  ClipEncryptor({
    required this.namespace,
    required List<int> key,
    required this.header,
  }) : _key = Uint8List.fromList(key) {
    if (key.length != 32) throw CryptoFormatException('key must be 32 bytes');
    validateClipHeader(header);
  }

  final String namespace;
  final ClipHeader header;
  final Uint8List _key;

  Stream<EncryptedChunk> encrypt(List<int> plaintext) async* {
    if (plaintext.length != header.plaintextSize.toInt()) {
      throw CryptoFormatException('plaintext length != plaintext_size');
    }
    final base = await clipAadBase(namespace, header);
    for (var i = 0; i < header.chunkCount; i++) {
      final start = i * header.chunkSize;
      final chunk = plaintext.sublist(start, start + _chunkLen(header, i));
      final last = i == header.chunkCount - 1;
      final ct = await aesGcmSeal(_key, chunkNonce(header.noncePrefix, i), chunk,
          aad: chunkAad(base, i, last));
      yield EncryptedChunk(index: i, isLast: last, ciphertext: ct);
    }
  }
}

/// Incremental STREAM decryptor enforcing spec §8.6.
class ClipDecryptor {
  ClipDecryptor({
    required this.namespace,
    required List<int> key,
    required this.header,
  }) : _key = Uint8List.fromList(key) {
    if (key.length != 32) throw CryptoFormatException('key must be 32 bytes');
    validateClipHeader(header);
  }

  final String namespace;
  final ClipHeader header;
  final Uint8List _key;
  final _out = BytesBuilder(copy: false);
  Uint8List? _aadBase;
  var _next = 0;
  var _failed = false;

  bool get isComplete => !_failed && _next == header.chunkCount;

  Future<void> add(EncryptedChunk c) async {
    if (_failed) throw ClipSequenceException('decryptor already failed');
    try {
      final i = _next;
      if (i >= header.chunkCount) {
        throw ClipSequenceException('chunk after the last one');
      }
      if (c.index != i) throw ClipSequenceException('unexpected index ${c.index}');
      final last = i == header.chunkCount - 1;
      if (c.isLast != last) throw ClipSequenceException('wrong is_last flag');
      if (c.ciphertext.length != _chunkLen(header, i) + 16) {
        throw ClipSequenceException('wrong ciphertext length');
      }
      _aadBase ??= await clipAadBase(namespace, header);
      final pt = await aesGcmOpen(
          _key, chunkNonce(header.noncePrefix, i), c.ciphertext,
          aad: chunkAad(_aadBase!, i, last));
      _out.add(pt);
      _next++;
    } catch (_) {
      _failed = true;
      rethrow;
    }
  }

  /// Returns the plaintext; only valid after all chunks were opened.
  Uint8List finish() {
    if (!isComplete) {
      _failed = true;
      throw ClipSequenceException('clip is truncated');
    }
    return _out.toBytes();
  }
}

/// Convenience: decrypts a whole list of chunks.
Future<Uint8List> decryptClip({
  required String namespace,
  required List<int> key,
  required ClipHeader header,
  required Iterable<EncryptedChunk> chunks,
}) async {
  final d = ClipDecryptor(namespace: namespace, key: key, header: header);
  for (final c in chunks) {
    await d.add(c);
  }
  return d.finish();
}
