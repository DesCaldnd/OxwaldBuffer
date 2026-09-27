import 'dart:typed_data';

import 'package:buffer_core/src/crypto/bytes.dart';
import 'package:test/test.dart';

void main() {
  test('lp prefixes with u32 big-endian length', () {
    expect(hexEncode(lp(Uint8List.fromList('ab'.codeUnits))), '000000026162');
    expect(hexEncode(lpString('ab')), '000000026162');
    expect(hexEncode(lpString('')), '00000000');
  });

  test('u8/u32/u64 big endian incl. two\'s complement', () {
    expect(hexEncode(u8(1)), '01');
    expect(hexEncode(u32(0x01020304)), '01020304');
    expect(hexEncode(u64(80)), '0000000000000050');
    expect(hexEncode(u64(-1)), 'ffffffffffffffff');
    expect(hexEncode(u64(1767225600)), '000000006955b900');
  });

  test('hex round trip and validation', () {
    expect(hexDecode('00ffAB'), [0, 255, 171]);
    expect(hexEncode([0, 255, 171]), '00ffab');
    expect(() => hexDecode('abc'), throwsFormatException);
    expect(() => hexDecode('zz'), throwsFormatException);
    expect(() => hexDecode('+f'), throwsFormatException);
  });

  test('concat and constantTimeEquals', () {
    expect(concatBytes([
      [1],
      [2, 3],
    ]), [1, 2, 3]);
    expect(constantTimeEquals([1, 2], [1, 2]), isTrue);
    expect(constantTimeEquals([1, 2], [1, 3]), isFalse);
    expect(constantTimeEquals([1, 2], [1]), isFalse);
  });

  test('isAllZero', () {
    expect(isAllZero(Uint8List(4)), isTrue);
    expect(isAllZero([0, 1]), isFalse);
  });
}
