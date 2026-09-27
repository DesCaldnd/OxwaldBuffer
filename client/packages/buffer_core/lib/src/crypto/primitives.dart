import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' as c;

/// Thrown when an AEAD tag or any authenticity check fails.
class CryptoAuthException implements Exception {
  CryptoAuthException(this.message);
  final String message;
  @override
  String toString() => 'CryptoAuthException: $message';
}

final _sha256 = c.Sha256();
final _hmac = c.Hmac.sha256();
final _aes = c.AesGcm.with256bits(nonceLength: 12);
final _x25519 = c.X25519();
final _rng = Random.secure();

Uint8List _u(List<int> b) => b is Uint8List ? b : Uint8List.fromList(b);

Future<Uint8List> sha256(List<int> data) async =>
    _u((await _sha256.hash(data)).bytes);

Future<Uint8List> hmacSha256(List<int> key, List<int> data) async {
  final mac = await _hmac.calculateMac(data, secretKey: c.SecretKey(key));
  return _u(mac.bytes);
}

/// HKDF-SHA-256 (RFC 5869) with L = 32.
Future<Uint8List> hkdfSha256({
  required List<int> ikm,
  required List<int> salt,
  required List<int> info,
}) async {
  // Implemented directly (extract + one expand block) so an all-zero salt and
  // arbitrary info are handled exactly as in the spec.
  final prk = await hmacSha256(salt, ikm);
  return hmacSha256(prk, [...info, 1]);
}

/// AES-256-GCM seal: returns `ciphertext ‖ tag`.
Future<Uint8List> aesGcmSeal(
  List<int> key,
  List<int> nonce,
  List<int> plaintext, {
  required List<int> aad,
}) async {
  final box = await _aes.encrypt(plaintext,
      secretKey: c.SecretKey(key), nonce: nonce, aad: aad);
  final out = Uint8List(box.cipherText.length + 16)
    ..setAll(0, box.cipherText)
    ..setAll(box.cipherText.length, box.mac.bytes);
  return out;
}

/// AES-256-GCM open of `ciphertext ‖ tag`; throws [CryptoAuthException].
Future<Uint8List> aesGcmOpen(
  List<int> key,
  List<int> nonce,
  List<int> sealed, {
  required List<int> aad,
}) async {
  if (sealed.length < 16) throw CryptoAuthException('ciphertext too short');
  final n = sealed.length - 16;
  final box = c.SecretBox(sealed.sublist(0, n),
      nonce: nonce, mac: c.Mac(sealed.sublist(n)));
  try {
    return _u(await _aes.decrypt(box, secretKey: c.SecretKey(key), aad: aad));
  } on c.SecretBoxAuthenticationError {
    throw CryptoAuthException('AEAD authentication failed');
  }
}

/// X25519 public key for a 32-byte private key.
Future<Uint8List> x25519PublicKey(List<int> privateKey) async {
  final kp = await _x25519.newKeyPairFromSeed(privateKey);
  return _u((await kp.extractPublicKey()).bytes);
}

/// Raw X25519 shared secret (not checked for all-zero; callers do that).
Future<Uint8List> x25519(List<int> privateKey, List<int> publicKey) async {
  final kp = await _x25519.newKeyPairFromSeed(privateKey);
  final s = await _x25519.sharedSecretKey(
    keyPair: kp,
    remotePublicKey: c.SimplePublicKey(publicKey, type: c.KeyPairType.x25519),
  );
  return _u(await s.extractBytes());
}

/// CSPRNG bytes.
Uint8List randomBytes(int n) {
  final out = Uint8List(n);
  for (var i = 0; i < n; i++) {
    out[i] = _rng.nextInt(256);
  }
  return out;
}
