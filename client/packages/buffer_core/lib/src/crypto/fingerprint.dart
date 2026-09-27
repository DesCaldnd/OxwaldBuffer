import 'dart:typed_data';

import 'bytes.dart';
import 'primitives.dart';

const _b32 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';

/// RFC 4648 base32 without padding.
String base32NoPad(List<int> data) {
  final sb = StringBuffer();
  var buffer = 0;
  var bits = 0;
  for (final b in data) {
    buffer = (buffer << 8) | b;
    bits += 8;
    while (bits >= 5) {
      sb.write(_b32[(buffer >> (bits - 5)) & 31]);
      bits -= 5;
    }
    buffer &= (1 << bits) - 1;
  }
  if (bits > 0) sb.write(_b32[(buffer << (5 - bits)) & 31]);
  return sb.toString();
}

/// Device fingerprint `XXXX · XXXX · XXXX · XXXX` (spec §6.2).
Future<String> deviceFingerprint(List<int> publicKey) async {
  final fp = base32NoPad((await sha256(publicKey)).sublist(0, 10));
  return [for (var i = 0; i < 16; i += 4) fp.substring(i, i + 4)]
      .join(' · ');
}

/// SHA-256 of a leaf certificate DER.
Future<Uint8List> certificateSha256(List<int> der) => sha256(der);

List<String> _groups(List<int> sha) {
  if (sha.length != 32) {
    throw ArgumentError.value(sha.length, 'sha', 'must be 32 bytes');
  }
  final h = hexEncode(sha).toUpperCase();
  return [for (var i = 0; i < 64; i += 4) h.substring(i, i + 4)];
}

/// Uppercase hex in 16 groups of 4 (spec §9.3).
String formatCertFingerprint(List<int> sha) => _groups(sha).join(' ');

/// Same as [formatCertFingerprint] but as 4 lines of 4 groups (S03).
List<String> formatCertFingerprintLines(List<int> sha) {
  final g = _groups(sha);
  return [for (var i = 0; i < 16; i += 4) g.sublist(i, i + 4).join(' ')];
}
