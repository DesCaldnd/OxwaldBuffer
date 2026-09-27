import 'dart:convert';
import 'dart:typed_data';

/// Byte helpers used by the canonical encodings of spec/crypto.md §2.

Uint8List u8(int x) => Uint8List.fromList([x & 0xff]);

Uint8List u32(int x) {
  final b = ByteData(4)..setUint32(0, x & 0xffffffff);
  return b.buffer.asUint8List();
}

/// `u64` of the two's complement of [x] (signed int64 → u64, spec §2.1).
Uint8List u64(int x) {
  final b = ByteData(8)
    ..setUint32(0, (x >> 32) & 0xffffffff)
    ..setUint32(4, x & 0xffffffff);
  return b.buffer.asUint8List();
}

/// `lp(x) = u32(len(x)) ‖ x`.
Uint8List lp(List<int> x) => concatBytes([u32(x.length), x]);

/// `lp` of the UTF-8 bytes of [s].
Uint8List lpString(String s) => lp(utf8.encode(s));

Uint8List concatBytes(Iterable<List<int>> parts) {
  final b = BytesBuilder(copy: false);
  for (final p in parts) {
    b.add(p);
  }
  return b.toBytes();
}

String hexEncode(List<int> bytes) {
  final sb = StringBuffer();
  for (final v in bytes) {
    sb.write(v.toRadixString(16).padLeft(2, '0'));
  }
  return sb.toString();
}

final _hexRe = RegExp(r'^[0-9a-fA-F]*$');

Uint8List hexDecode(String hex) {
  if (hex.length.isOdd) throw const FormatException('odd hex length');
  if (!_hexRe.hasMatch(hex)) throw FormatException('invalid hex', hex);
  final out = Uint8List(hex.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(hex.substring(2 * i, 2 * i + 2), radix: 16);
  }
  return out;
}

/// Length-independent-time comparison of two byte strings.
bool constantTimeEquals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}

bool isAllZero(List<int> a) {
  var acc = 0;
  for (final v in a) {
    acc |= v;
  }
  return acc == 0;
}
