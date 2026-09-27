import 'dart:typed_data';

import 'bytes.dart';
import 'primitives.dart';

/// `lp("buffer/v1/device") ‖ lp(ns) ‖ lp(device_id) ‖ lp(dev_pub)` (spec §5).
Uint8List deviceProofInput(String ns, String deviceId, List<int> publicKey) =>
    concatBytes([
      lpString('buffer/v1/device'),
      lpString(ns),
      lpString(deviceId),
      lp(publicKey),
    ]);

Future<Uint8List> computeDeviceProof({
  required List<int> proofKey,
  required String namespace,
  required String deviceId,
  required List<int> publicKey,
}) async {
  if (publicKey.length != 32) {
    throw ArgumentError.value(publicKey.length, 'publicKey', 'must be 32 bytes');
  }
  return hmacSha256(
      proofKey, deviceProofInput(namespace, deviceId, publicKey));
}

/// Constant-time verification; false for wrong sizes.
Future<bool> verifyDeviceProof({
  required List<int> proofKey,
  required String namespace,
  required String deviceId,
  required List<int> publicKey,
  required List<int> proof,
}) async {
  if (publicKey.length != 32 || proof.length != 32) return false;
  final expected = await hmacSha256(
      proofKey, deviceProofInput(namespace, deviceId, publicKey));
  return constantTimeEquals(expected, proof);
}
