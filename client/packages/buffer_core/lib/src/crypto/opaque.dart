/// Opaque clips — hidden metadata (contract v1.2, spec/crypto.md §14;
/// reference server/pkg/e2e/opaque.go; vectors testvectors/opaque.json).
library;

import 'dart:typed_data';

import '../gen/buffer/v1/common.pbenum.dart';
import 'bytes.dart';
import 'clip_crypto.dart' show validateClipKindMime;
import 'envelope.dart' show CryptoFormatException;

/// First byte of the inner envelope.
const opaqueVersion = 1;

/// Unpadded envelope size without mime and content:
/// u8(version) + u32(kind) + u32(len(mime)) + u32(len(content)).
const opaqueOverhead = 13;

/// Every envelope of at most this many bytes is padded to exactly it.
const opaqueMinPadded = 256;

/// Padmé (Nikitin et al., PETS 2019): with E = ⌊log2 L⌋ and
/// S = ⌊log2 E⌋ + 1 the low E − S bits of [l] are rounded up; L for L < 2.
int padme(int l) {
  if (l < 2) return l;
  final e = l.bitLength - 1;
  final s = e.bitLength;
  if (e < s) return l;
  final mask = (1 << (e - s)) - 1;
  return (l + mask) & ~mask;
}

/// `padded_size(L)`: 256 for L ≤ 256, else [padme] (§14.2).
int opaquePaddedSize(int l) => l <= opaqueMinPadded ? opaqueMinPadded : padme(l);

/// Padded envelope size for inner [mimeBytes]/[contentBytes] lengths (the
/// clip's `plaintext_size`; the server applies the image limit to it).
int opaquePlaintextSize(int mimeBytes, int contentBytes) =>
    opaquePaddedSize(opaqueOverhead + mimeBytes + contentBytes);

/// Decoded inner envelope of a `CLIP_KIND_OPAQUE` clip.
class OpaqueContent {
  const OpaqueContent(
      {required this.kind, required this.mime, required this.content});

  /// The real kind: TEXT or IMAGE.
  final ClipKind kind;

  /// Allowed for [kind] (spec §8.5).
  final String mime;

  /// Exactly the plaintext a TEXT/IMAGE clip would carry (≥ 1 byte).
  final Uint8List content;
}

void _validate(int kind, String mime, int contentLength) {
  if (kind != ClipKind.CLIP_KIND_TEXT.value &&
      kind != ClipKind.CLIP_KIND_IMAGE.value) {
    throw CryptoFormatException('opaque inner kind $kind must be text or image');
  }
  validateClipKindMime(ClipKind.valueOf(kind)!, mime);
  if (contentLength == 0) {
    throw CryptoFormatException('opaque content must not be empty');
  }
}

/// `u8(1) ‖ u32(kind) ‖ lp(mime) ‖ lp(content) ‖ 0x00 × (padded − L)`
/// (§14.1). Throws [CryptoFormatException] for a kind other than
/// TEXT/IMAGE, a mime not allowed for it, or empty content.
Uint8List encodeOpaque(OpaqueContent c) {
  final mime = Uint8List.fromList(c.mime.codeUnits);
  _validate(c.kind.value, c.mime, c.content.length);
  final l = opaqueOverhead + mime.length + c.content.length;
  final out = Uint8List(opaquePaddedSize(l));
  final head = concatBytes([u8(opaqueVersion), u32(c.kind.value), lp(mime), lp(c.content)]);
  out.setRange(0, head.length, head);
  return out;
}

/// Strict decoder (§14.3): version 1, kind TEXT/IMAGE with an allowed mime,
/// non-empty content, total length exactly `padded_size(L)`, all padding
/// bytes zero. Throws [CryptoFormatException] otherwise (show the clip as
/// damaged, never copy it).
OpaqueContent decodeOpaque(List<int> b) {
  if (b.length < 5 || b[0] != opaqueVersion) {
    throw CryptoFormatException('opaque envelope version');
  }
  final bytes = b is Uint8List ? b : Uint8List.fromList(b);
  final bd = ByteData.sublistView(bytes);
  final kind = bd.getUint32(1);
  var off = 5;
  Uint8List readLp(String what) {
    if (bytes.length - off < 4) {
      throw CryptoFormatException('opaque $what truncated');
    }
    final n = bd.getUint32(off);
    off += 4;
    if (bytes.length - off < n) {
      throw CryptoFormatException('opaque $what truncated');
    }
    final v = Uint8List.sublistView(bytes, off, off + n);
    off += n;
    return v;
  }

  final mimeBytes = readLp('mime');
  final content = readLp('content');
  // Allowed mimes are ASCII; anything else fails the whitelist anyway.
  final mime = String.fromCharCodes(mimeBytes);
  _validate(kind, mime, content.length);
  final l = opaqueOverhead + mimeBytes.length + content.length;
  if (bytes.length != opaquePaddedSize(l)) {
    throw CryptoFormatException(
        'opaque padded length ${bytes.length}, expected ${opaquePaddedSize(l)}');
  }
  if (!isAllZero(Uint8List.sublistView(bytes, off))) {
    throw CryptoFormatException('opaque padding not zero');
  }
  return OpaqueContent(
      kind: ClipKind.valueOf(kind)!,
      mime: mime,
      content: Uint8List.fromList(content));
}
