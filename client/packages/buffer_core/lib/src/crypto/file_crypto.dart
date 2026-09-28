/// Files feed cryptography (spec/crypto.md §13; reference
/// server/pkg/e2e/file.go, filename.go; vectors testvectors/file.json).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:fixnum/fixnum.dart';
import 'package:protobuf/well_known_types/google/protobuf/timestamp.pb.dart';

import '../gen/buffer/v1/clips.pb.dart' show EncryptedChunk;
import '../gen/buffer/v1/files.pb.dart';
import 'bytes.dart';
import 'clip_crypto.dart' show chunkAad, chunkNonce, expectedChunkCount;
import 'envelope.dart' show CryptoFormatException;
import 'primitives.dart';

/// Domain label of the canonical file header (§13.2).
const fileLabel = 'buffer/v1/file';

/// Chunk size clients MUST use for files (§13.1).
const defaultFileChunkSize = 1048576;

/// Meta limits (§13.3).
const maxFileNameBytes = 1024;
const maxFileMimeBytes = 255;
const minEncryptedMetaBytes = 33;
const maxEncryptedMetaBytes = 4096;

/// Maximum UTF-8 length of a sanitized file name (§13.6).
const maxSavedFileNameBytes = 255;
const _maxExtBytes = 16;

/// Name used when sanitization leaves nothing (§13.6 step 3).
const fallbackFileName = 'file';

/// Chunk index / is_last / length / count violation (§8.6, §13.5).
class FileSequenceException implements Exception {
  FileSequenceException(this.message);
  final String message;
  @override
  String toString() => 'FileSequenceException: $message';
}

/// The upload source delivered more or fewer bytes than announced in the
/// header (§13.4: the upload is aborted).
class FileSourceChangedException implements Exception {
  FileSourceChangedException(this.expected, this.actual);
  final int expected;

  /// Bytes seen (for "longer" at least expected + 1).
  final int actual;
  @override
  String toString() =>
      'FileSourceChangedException(expected $expected bytes, got $actual)';
}

/// Plaintext of `FileHeader.encrypted_meta` (§13.3).
class FileMeta {
  const FileMeta({required this.name, required this.mime, this.mtimeMs = 0});

  /// Base name chosen by the sender (untrusted: sanitize before saving).
  final String name;

  /// MIME type; empty or "application/octet-stream" = unknown. Never trust
  /// it for anything security-relevant.
  final String mime;

  /// Modification time, Unix ms; 0 = unknown.
  final int mtimeMs;

  @override
  bool operator ==(Object other) =>
      other is FileMeta &&
      other.name == name &&
      other.mime == mime &&
      other.mtimeMs == mtimeMs;

  @override
  int get hashCode => Object.hash(name, mime, mtimeMs);

  @override
  String toString() => 'FileMeta($name, $mime, $mtimeMs)';
}

void _check(bool ok, String m) {
  if (!ok) throw CryptoFormatException(m);
}

bool _hasLoneSurrogate(String s) {
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if (c >= 0xD800 && c <= 0xDBFF) {
      if (i + 1 < s.length) {
        final n = s.codeUnitAt(i + 1);
        if (n >= 0xDC00 && n <= 0xDFFF) {
          i++;
          continue;
        }
      }
      return true;
    }
    if (c >= 0xDC00 && c <= 0xDFFF) return true;
  }
  return false;
}

void _validateMeta(FileMeta m, int nameBytes) {
  _check(nameBytes >= 1 && nameBytes <= maxFileNameBytes,
      'meta name must be 1..$maxFileNameBytes bytes');
  _check(m.mime.length <= maxFileMimeBytes,
      'meta mime longer than $maxFileMimeBytes bytes');
  for (final c in m.mime.codeUnits) {
    _check(c >= 0x20 && c <= 0x7e, 'meta mime must be printable ASCII');
  }
}

/// `lp(name) ‖ lp(mime) ‖ u64(mtime_ms)` after the sender-side checks.
Uint8List encodeFileMeta(FileMeta m) {
  _check(!_hasLoneSurrogate(m.name), 'meta name is not valid UTF-8');
  final name = utf8.encode(m.name);
  _validateMeta(m, name.length);
  return concatBytes([lp(name), lpString(m.mime), u64(m.mtimeMs)]);
}

/// Strict decoder of the meta plaintext (vectors `meta_decode_invalid`).
FileMeta decodeFileMeta(List<int> b) {
  final bd = ByteData.sublistView(Uint8List.fromList(b));
  var off = 0;
  List<int> readLp(String what) {
    _check(b.length - off >= 4, 'meta $what truncated');
    final n = bd.getUint32(off);
    off += 4;
    _check(b.length - off >= n, 'meta $what truncated');
    final v = b.sublist(off, off + n);
    off += n;
    return v;
  }

  final nameBytes = readLp('name');
  final mimeBytes = readLp('mime');
  _check(b.length - off == 8, 'meta must end with exactly 8 mtime bytes');
  final mtime = (bd.getUint32(off) << 32) | bd.getUint32(off + 4);
  final String name;
  try {
    name = utf8.decode(nameBytes);
  } on FormatException {
    throw CryptoFormatException('meta name is not valid UTF-8');
  }
  for (final c in mimeBytes) {
    _check(c >= 0x20 && c <= 0x7e, 'meta mime must be printable ASCII');
  }
  final m = FileMeta(name: name, mime: ascii.decode(mimeBytes), mtimeMs: mtime);
  _validateMeta(m, nameBytes.length);
  return m;
}

/// Fresh header (random nonce prefix; meta fields empty, see
/// [encryptFileMeta]).
FileHeader newFileHeader({
  required String fileId,
  required int epoch,
  required String senderDeviceId,
  required int plaintextSize,
  int chunkSize = defaultFileChunkSize,
  DateTime? createdAt,
}) {
  _check(chunkSize >= 1, 'chunk_size must be >= 1');
  final micros = (createdAt ?? DateTime.now()).toUtc().microsecondsSinceEpoch;
  return FileHeader(
    fileId: fileId,
    epoch: epoch,
    senderDeviceId: senderDeviceId,
    plaintextSize: Int64(plaintextSize),
    chunkSize: chunkSize,
    chunkCount: expectedChunkCount(plaintextSize, chunkSize),
    noncePrefix: randomBytes(8),
    createdAt: Timestamp(
        seconds: Int64(micros ~/ 1000000), nanos: (micros % 1000000) * 1000),
  );
}

/// canonical_file_header of §13.2.
Uint8List canonicalFileHeader(String ns, FileHeader h) => concatBytes([
      lpString(fileLabel),
      lpString(ns),
      u32(h.epoch),
      lpString(h.fileId),
      lpString(h.senderDeviceId),
      u64(h.plaintextSize.toInt()),
      u32(h.chunkSize),
      u32(h.chunkCount),
      lp(h.noncePrefix),
      u64(h.createdAt.seconds.toInt()),
      u32(h.createdAt.nanos),
    ]);

/// `aad_base = SHA256(canonical_file_header)`.
Future<Uint8List> fileAadBase(String ns, FileHeader h) =>
    sha256(canonicalFileHeader(ns, h));

/// `aad_meta = aad_base ‖ lp("meta")`.
Uint8List fileMetaAad(List<int> aadBase) =>
    concatBytes([aadBase, lpString('meta')]);

/// Identity of a stored file for download resume (§13.5): SHA-256 over the
/// canonical header, `meta_nonce` and `encrypted_meta`.
Future<Uint8List> fileHeaderFingerprint(String ns, FileHeader h) => sha256(
    concatBytes([canonicalFileHeader(ns, h), lp(h.metaNonce), lp(h.encryptedMeta)]));

/// Structural checks of §13.1 (§8.6 step 1).
void validateFileHeader(FileHeader h) {
  _check(h.noncePrefix.length == 8, 'nonce_prefix must be 8 bytes');
  _check(h.chunkSize >= 1, 'chunk_size must be >= 1');
  _check(!h.plaintextSize.isNegative, 'plaintext_size negative');
  _check(
      h.chunkCount == expectedChunkCount(h.plaintextSize.toInt(), h.chunkSize),
      'chunk_count inconsistent');
  _check(h.createdAt.nanos >= 0 && h.createdAt.nanos <= 999999999,
      'created_at.nanos out of range');
}

/// Encrypts [m] with [nonce] and returns `encrypted_meta`.
Future<Uint8List> sealFileMeta(List<int> key, String ns, FileHeader h,
    List<int> nonce, FileMeta m) async {
  _check(nonce.length == 12, 'meta_nonce must be 12 bytes');
  final pt = encodeFileMeta(m);
  return aesGcmSeal(key, nonce, pt, aad: fileMetaAad(await fileAadBase(ns, h)));
}

/// Draws a random `meta_nonce`, encrypts [m] and stores both in [h].
Future<void> encryptFileMeta(
    List<int> key, String ns, FileHeader h, FileMeta m) async {
  final nonce = randomBytes(12);
  final ct = await sealFileMeta(key, ns, h, nonce, m);
  h
    ..metaNonce = nonce
    ..encryptedMeta = ct;
}

/// Authenticates and strictly decodes `h.encrypted_meta` (§13.3). Throws
/// [CryptoFormatException] or [CryptoAuthException].
Future<FileMeta> decryptFileMeta(List<int> key, String ns, FileHeader h) async {
  _check(h.metaNonce.length == 12, 'meta_nonce must be 12 bytes');
  _check(
      h.encryptedMeta.length >= minEncryptedMetaBytes &&
          h.encryptedMeta.length <= maxEncryptedMetaBytes,
      'encrypted_meta length ${h.encryptedMeta.length}');
  final pt = await aesGcmOpen(key, h.metaNonce, h.encryptedMeta,
      aad: fileMetaAad(await fileAadBase(ns, h)));
  return decodeFileMeta(pt);
}

int _plainLen(FileHeader h, int i) {
  if (i < h.chunkCount - 1) return h.chunkSize;
  return h.plaintextSize.toInt() - (h.chunkCount - 1) * h.chunkSize;
}

Uint8List _key32(List<int> key) {
  _check(key.length == 32, 'key must be 32 bytes');
  return Uint8List.fromList(key);
}

/// Streaming chunk encryptor (§13.4): never holds more than one chunk.
class FileEncryptor {
  FileEncryptor({
    required this.namespace,
    required List<int> key,
    required this.header,
  }) : _key = _key32(key) {
    validateFileHeader(header);
  }

  final String namespace;
  final FileHeader header;
  final Uint8List _key;

  /// Re-chunks [source] (any piece sizes) into `chunk_size` chunks and
  /// encrypts them in order. Throws [FileSourceChangedException] if the
  /// source is shorter or longer than `plaintext_size`; the last chunk is
  /// only emitted after the source ended with the exact size.
  ///
  /// With [fromChunk] > 0 (resumed upload, §13.8) the first
  /// `fromChunk × chunk_size` source bytes are read and skipped and only
  /// chunks `fromChunk …` are emitted (same nonces as the first attempt).
  Stream<EncryptedChunk> encryptStream(Stream<List<int>> source,
      {int fromChunk = 0}) async* {
    _check(fromChunk >= 0 && fromChunk < header.chunkCount,
        'from_chunk $fromChunk out of range');
    final base = await fileAadBase(namespace, header);
    final total = header.plaintextSize.toInt();
    final last = header.chunkCount - 1;
    var skip = fromChunk * header.chunkSize;
    var buf = Uint8List(_plainLen(header, fromChunk));
    var fill = 0;
    var index = fromChunk;
    var seen = 0;
    Future<EncryptedChunk> seal() async {
      final isLast = index == last;
      final ct = await aesGcmSeal(_key, chunkNonce(header.noncePrefix, index),
          buf, aad: chunkAad(base, index, isLast));
      final c = EncryptedChunk(index: index, isLast: isLast, ciphertext: ct);
      index++;
      fill = 0;
      if (index <= last) buf = Uint8List(_plainLen(header, index));
      return c;
    }

    await for (final piece in source) {
      seen += piece.length;
      if (seen > total) throw FileSourceChangedException(total, seen);
      var off = 0;
      if (skip > 0) {
        final n = skip < piece.length ? skip : piece.length;
        skip -= n;
        off = n;
      }
      while (off < piece.length) {
        final n = (buf.length - fill) < (piece.length - off)
            ? buf.length - fill
            : piece.length - off;
        buf.setRange(fill, fill + n, piece, off);
        fill += n;
        off += n;
        if (fill == buf.length && index < last) yield await seal();
      }
    }
    if (seen != total || index != last || fill != buf.length) {
      throw FileSourceChangedException(total, seen);
    }
    yield await seal();
  }
}

/// Incremental chunk decryptor, optionally starting at [fromChunk] (resume,
/// §13.5). After any error it refuses further input.
class FileDecryptor {
  FileDecryptor({
    required this.namespace,
    required List<int> key,
    required this.header,
    int fromChunk = 0,
  })  : _key = _key32(key),
        _next = fromChunk {
    validateFileHeader(header);
    _check(fromChunk >= 0 && fromChunk < header.chunkCount,
        'from_chunk $fromChunk out of range');
  }

  final String namespace;
  final FileHeader header;
  final Uint8List _key;
  Uint8List? _aadBase;
  int _next;
  bool _failed = false;

  /// Index of the next chunk expected.
  int get nextIndex => _next;

  /// All chunks up to the last one verified.
  bool get isComplete => !_failed && _next == header.chunkCount;

  /// Authenticates [c] and returns its plaintext.
  Future<Uint8List> open(EncryptedChunk c) async {
    if (_failed) throw FileSequenceException('decryptor already failed');
    try {
      final i = _next;
      if (i >= header.chunkCount) {
        throw FileSequenceException('unexpected chunk after the last one');
      }
      if (c.index != i) {
        throw FileSequenceException('expected chunk $i, got ${c.index}');
      }
      final last = i == header.chunkCount - 1;
      if (c.isLast != last) throw FileSequenceException('wrong is_last flag');
      if (c.ciphertext.length != _plainLen(header, i) + 16) {
        throw FileSequenceException('wrong ciphertext length of chunk $i');
      }
      _aadBase ??= await fileAadBase(namespace, header);
      final pt = await aesGcmOpen(
          _key, chunkNonce(header.noncePrefix, i), c.ciphertext,
          aad: chunkAad(_aadBase!, i, last));
      _next++;
      return pt;
    } catch (_) {
      _failed = true;
      rethrow;
    }
  }
}

/// Convenience: decrypts [chunks] (starting at [fromChunk]) in memory,
/// enforcing that the sequence ends exactly with the last chunk.
Future<Uint8List> decryptFileChunks({
  required String namespace,
  required List<int> key,
  required FileHeader header,
  required Iterable<EncryptedChunk> chunks,
  int fromChunk = 0,
}) async {
  final d = FileDecryptor(
      namespace: namespace, key: key, header: header, fromChunk: fromChunk);
  final out = BytesBuilder(copy: false);
  for (final c in chunks) {
    out.add(await d.open(c));
  }
  if (!d.isComplete) throw FileSequenceException('file stream truncated');
  return out.toBytes();
}

/// Chunk to resume from given the verified plaintext bytes already written:
/// `floor(verified / chunk_size)` capped at `chunk_count − 1` (§13.5).
int resumeChunk(FileHeader h, int verifiedBytes) {
  if (h.chunkSize == 0 || h.chunkCount == 0) return 0;
  final i = verifiedBytes ~/ h.chunkSize;
  return i >= h.chunkCount ? h.chunkCount - 1 : i;
}

// ---------------------------------------------------------------- names

bool _replaced(int r) =>
    r < 0x20 ||
    (r >= 0x7f && r <= 0x9f) ||
    r == 0x200e ||
    r == 0x200f ||
    (r >= 0x202a && r <= 0x202e) ||
    (r >= 0x2066 && r <= 0x2069) ||
    r == 0xfffd ||
    (r >= 0xd800 && r <= 0xdfff) || // lone surrogate ≙ invalid UTF-8
    r == 0x2f || // /
    r == 0x5c || // \
    r == 0x3c || // <
    r == 0x3e || // >
    r == 0x3a || // :
    r == 0x22 || // "
    r == 0x7c || // |
    r == 0x3f || // ?
    r == 0x2a; // *

final _reserved = {
  'CON', 'PRN', 'AUX', 'NUL', //
  for (var i = 0; i <= 9; i++) ...['COM$i', 'LPT$i'],
};

int _utf8Len(String s) => utf8.encode(s).length;

String _trimLeftSpaces(String s) {
  var i = 0;
  while (i < s.length && s.codeUnitAt(i) == 0x20) {
    i++;
  }
  return s.substring(i);
}

String _trimRight(String s, {bool dots = true}) {
  var e = s.length;
  while (e > 0) {
    final c = s.codeUnitAt(e - 1);
    if (c == 0x20 || (dots && c == 0x2e)) {
      e--;
    } else {
      break;
    }
  }
  return s.substring(0, e);
}

String _asciiUpper(String s) => String.fromCharCodes(
    s.codeUnits.map((c) => c >= 0x61 && c <= 0x7a ? c - 32 : c));

/// Longest prefix of whole code points with at most [max] UTF-8 bytes.
String _truncateUtf8(String s, int max) {
  if (max <= 0) return '';
  final sb = StringBuffer();
  var len = 0;
  for (final r in s.runes) {
    final n = r < 0x80 ? 1 : r < 0x800 ? 2 : r < 0x10000 ? 3 : 4;
    if (len + n > max) break;
    len += n;
    sb.writeCharCode(r);
  }
  return sb.toString();
}

/// Splits at the last `.` if it is not the first character and the suffix
/// (with the dot) is at most 16 UTF-8 bytes; otherwise the extension is "".
(String, String) splitFileExtension(String s) {
  final i = s.lastIndexOf('.');
  if (i <= 0 || _utf8Len(s.substring(i)) > _maxExtBytes) return (s, '');
  return (s.substring(0, i), s.substring(i));
}

/// `SanitizeFileName` (§13.6): turns the untrusted decrypted name into a
/// safe single path component, identical on every platform.
String sanitizeFileName(String name) {
  final sb = StringBuffer();
  for (final r in name.runes) {
    if (_replaced(r)) {
      sb.write('_');
    } else {
      sb.writeCharCode(r);
    }
  }
  var s = _trimRight(_trimLeftSpaces(sb.toString()));
  if (s.isEmpty) return fallbackFileName;
  final dot = s.indexOf('.');
  final stem = dot >= 0 ? s.substring(0, dot) : s;
  if (_reserved.contains(_asciiUpper(_trimRight(stem, dots: false)))) {
    s = '_$s';
  }
  if (_utf8Len(s) > maxSavedFileNameBytes) {
    final (st, ext) = splitFileExtension(s);
    var cut = _trimRight(_truncateUtf8(st, maxSavedFileNameBytes - _utf8Len(ext)));
    if (cut.isEmpty) cut = fallbackFileName;
    s = cut + ext;
  }
  return s;
}

/// `FileNameWithSuffix` (§13.6): `report.pdf`, 1 → `report (1).pdf`.
String fileNameWithSuffix(String name, int n) {
  var (stem, ext) = splitFileExtension(name);
  final suffix = ' ($n)';
  final room = maxSavedFileNameBytes - _utf8Len(suffix) - _utf8Len(ext);
  if (_utf8Len(stem) > room) stem = _truncateUtf8(stem, room);
  return '$stem$suffix$ext';
}
