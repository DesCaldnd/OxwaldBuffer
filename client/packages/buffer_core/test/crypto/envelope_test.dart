import 'package:buffer_core/src/crypto/bytes.dart';
import 'package:buffer_core/src/crypto/envelope.dart';
import 'package:buffer_core/src/crypto/primitives.dart';
import 'package:test/test.dart';

import '../support/vectors.dart';

void main() {
  final d = loadVectors('envelope.json');
  for (final v in (d['vectors'] as List).cast<Map<String, dynamic>>()) {
    test('vector ${v['name']}', () async {
      final ctx = envelopeContext(
        namespace: v['namespace'] as String,
        epoch: v['epoch'] as int,
        senderDeviceId: v['sender_device_id'] as String,
        recipientDeviceId: v['recipient_device_id'] as String,
        senderPublicKey: hx(v['sender_public_hex'] as String),
        recipientPublicKey: hx(v['recipient_public_hex'] as String),
      );
      expect(hexEncode(ctx), v['context_hex']);
      final shared = await x25519(hx(v['sender_private_hex'] as String),
          hx(v['recipient_public_hex'] as String));
      expect(hexEncode(shared), v['shared_secret_hex']);
      expect(
          hexEncode(await hkdfSha256(
              ikm: shared, salt: hx(v['hkdf_salt_hex'] as String), info: ctx)),
          v['wrap_key_hex']);
      final sealed = await wrapEnvelope(
        namespace: v['namespace'] as String,
        epoch: v['epoch'] as int,
        senderDeviceId: v['sender_device_id'] as String,
        senderPrivateKey: hx(v['sender_private_hex'] as String),
        recipientDeviceId: v['recipient_device_id'] as String,
        recipientPublicKey: hx(v['recipient_public_hex'] as String),
        namespaceKey: hx(v['k_ns_hex'] as String),
        hkdfSalt: hx(v['hkdf_salt_hex'] as String),
        nonce: hx(v['nonce_hex'] as String),
      );
      expect(hexEncode(sealed.ciphertext), v['ciphertext_hex']);
      final k = await unwrapEnvelope(
        namespace: v['namespace'] as String,
        epoch: v['epoch'] as int,
        senderDeviceId: v['sender_device_id'] as String,
        senderPublicKey: hx(v['sender_public_hex'] as String),
        recipientDeviceId: v['recipient_device_id'] as String,
        recipientPrivateKey: hx(v['recipient_private_hex'] as String),
        sealed: sealed,
      );
      expect(hexEncode(k), v['k_ns_hex']);
    });
  }

  for (final v in (d['negative'] as List).cast<Map<String, dynamic>>()) {
    test('negative ${v['name']} (${v['error']})', () async {
      final f = unwrapEnvelope(
        namespace: v['namespace'] as String,
        epoch: v['epoch'] as int,
        senderDeviceId: v['sender_device_id'] as String,
        senderPublicKey: hx(v['sender_public_hex'] as String),
        recipientDeviceId: v['recipient_device_id'] as String,
        recipientPrivateKey: hx(v['recipient_private_hex'] as String),
        recipientPublicKey: hx(v['recipient_public_hex'] as String),
        sealed: SealedEnvelope(
          hkdfSalt: hx(v['hkdf_salt_hex'] as String),
          nonce: hx(v['nonce_hex'] as String),
          ciphertext: hx(v['ciphertext_hex'] as String),
        ),
      );
      await expectLater(
          f,
          throwsA(v['error'] == 'auth'
              ? isA<CryptoAuthException>()
              : isA<CryptoFormatException>()));
    });
  }

  test('random wrap round trip', () async {
    final sPriv = randomBytes(32), rPriv = randomBytes(32);
    final rPub = await x25519PublicKey(rPriv);
    final k = randomBytes(32);
    final sealed = await wrapEnvelope(
        namespace: 'ns',
        epoch: 7,
        senderDeviceId: 's',
        senderPrivateKey: sPriv,
        recipientDeviceId: 'r',
        recipientPublicKey: rPub,
        namespaceKey: k);
    expect(sealed.hkdfSalt.length, 32);
    expect(sealed.nonce.length, 12);
    expect(
        await unwrapEnvelope(
            namespace: 'ns',
            epoch: 7,
            senderDeviceId: 's',
            senderPublicKey: await x25519PublicKey(sPriv),
            recipientDeviceId: 'r',
            recipientPrivateKey: rPriv,
            sealed: sealed),
        k);
  });

  test('wrap rejects bad sizes and low-order keys', () async {
    await expectLater(
        wrapEnvelope(
            namespace: 'ns',
            epoch: 1,
            senderDeviceId: 's',
            senderPrivateKey: randomBytes(32),
            recipientDeviceId: 'r',
            recipientPublicKey: [1],
            namespaceKey: randomBytes(32)),
        throwsA(isA<CryptoFormatException>()));
    await expectLater(
        wrapEnvelope(
            namespace: 'ns',
            epoch: 1,
            senderDeviceId: 's',
            senderPrivateKey: randomBytes(32),
            recipientDeviceId: 'r',
            recipientPublicKey: List.filled(32, 0),
            namespaceKey: randomBytes(32)),
        throwsA(isA<CryptoFormatException>()));
    await expectLater(
        wrapEnvelope(
            namespace: 'ns',
            epoch: 1,
            senderDeviceId: 's',
            senderPrivateKey: randomBytes(32),
            recipientDeviceId: 'r',
            recipientPublicKey: randomBytes(32),
            namespaceKey: [1, 2]),
        throwsA(isA<CryptoFormatException>()));
    expect(CryptoFormatException('m').toString(), contains('m'));
  });
}
