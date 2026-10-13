import 'dart:convert';
import 'dart:typed_data';

import 'package:buffer_core/src/crypto/bytes.dart';
import 'package:buffer_core/src/crypto/primitives.dart';
import 'package:test/test.dart';

void main() {
  test('sha256 known answer', () async {
    expect(hexEncode(await sha256(utf8.encode('abc'))),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
  });

  test('sha256 of large inputs (helper isolate), also as List<int>',
      () async {
    final data = [for (var i = 0; i < 1024; i++) ...List.generate(256, (j) => j)];
    expect(data.length, greaterThanOrEqualTo(sha256IsolateMinBytes));
    const want =
        '2312394bd99545d9de131c24efb781e765ac1aec243f2ed9347597a793a415e9';
    expect(hexEncode(await sha256(Uint8List.fromList(data))), want);
    expect(hexEncode(await sha256(data)), want);
    // A view hashes only its range.
    final big = Uint8List(data.length + 10)..setAll(5, data);
    expect(hexEncode(await sha256(Uint8List.sublistView(big, 5, 5 + data.length))),
        want);
    final many = await Future.wait(
        [for (var i = 0; i < 8; i++) sha256(Uint8List.fromList(data))]);
    expect(many.map(hexEncode).toSet(), {want});
  });

  test('hmac-sha256 RFC 4231 case 2', () async {
    final mac = await hmacSha256(
        utf8.encode('Jefe'), utf8.encode('what do ya want for nothing?'));
    expect(hexEncode(mac),
        '5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843');
  });

  test('hkdf RFC 5869 case 1 (first 32 bytes)', () async {
    final okm = await hkdfSha256(
      ikm: hexDecode('0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b'),
      salt: hexDecode('000102030405060708090a0b0c'),
      info: hexDecode('f0f1f2f3f4f5f6f7f8f9'),
    );
    expect(hexEncode(okm),
        '3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf');
  });

  test('aes-gcm round trip and tamper detection', () async {
    final key = Uint8List(32);
    final nonce = Uint8List(12);
    final ct = await aesGcmSeal(key, nonce, [1, 2, 3], aad: [9]);
    expect(ct.length, 3 + 16);
    expect(await aesGcmOpen(key, nonce, ct, aad: [9]), [1, 2, 3]);
    await expectLater(aesGcmOpen(key, nonce, ct, aad: [8]),
        throwsA(isA<CryptoAuthException>()));
    await expectLater(aesGcmOpen(key, nonce, ct.sublist(0, 10), aad: [9]),
        throwsA(isA<CryptoAuthException>()));
  });

  test('x25519 RFC 7748 §6.1', () async {
    final alicePriv = hexDecode(
        '77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a');
    final bobPub = hexDecode(
        'de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f');
    expect(hexEncode(await x25519PublicKey(alicePriv)),
        '8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a');
    expect(hexEncode(await x25519(alicePriv, bobPub)),
        '4a5d9d5ba4ce2de1728e3bf480350f25e07e21c947d19e3376f09b3c1e161742');
  });

  test('randomBytes has requested length', () {
    expect(randomBytes(12).length, 12);
  });
}
