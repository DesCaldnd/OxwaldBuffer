import 'package:buffer_core/src/crypto/bytes.dart';
import 'package:buffer_core/src/crypto/device_proof.dart';
import 'package:test/test.dart';

import '../support/vectors.dart';

void main() {
  final d = loadVectors('device_proof.json');
  for (final v in (d['vectors'] as List).cast<Map<String, dynamic>>()) {
    test('vector ${v['name']}', () async {
      final input = deviceProofInput(v['namespace'] as String,
          v['device_id'] as String, hx(v['public_key_hex'] as String));
      expect(hexEncode(input), v['input_hex']);
      final proof = await computeDeviceProof(
          proofKey: hx(v['proof_key_hex'] as String),
          namespace: v['namespace'] as String,
          deviceId: v['device_id'] as String,
          publicKey: hx(v['public_key_hex'] as String));
      expect(hexEncode(proof), v['proof_hex']);
      expect(
          await verifyDeviceProof(
              proofKey: hx(v['proof_key_hex'] as String),
              namespace: v['namespace'] as String,
              deviceId: v['device_id'] as String,
              publicKey: hx(v['public_key_hex'] as String),
              proof: proof),
          isTrue);
    });
  }
  for (final v in (d['negative'] as List).cast<Map<String, dynamic>>()) {
    test('negative ${v['name']}', () async {
      expect(
          await verifyDeviceProof(
              proofKey: hx(v['proof_key_hex'] as String),
              namespace: v['namespace'] as String,
              deviceId: v['device_id'] as String,
              publicKey: hx(v['public_key_hex'] as String),
              proof: hx(v['proof_hex'] as String)),
          isFalse);
    });
  }
  test('computeDeviceProof rejects short public key', () async {
    await expectLater(
        computeDeviceProof(
            proofKey: List.filled(32, 1),
            namespace: 'a',
            deviceId: 'b',
            publicKey: [1, 2]),
        throwsArgumentError);
  });
}
