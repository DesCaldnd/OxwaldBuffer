import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' as c;

import 'aead.dart';

export 'aead.dart';

final _sha256 = c.Sha256();
final _hmac = c.Hmac.sha256();
final _x25519 = c.X25519();
final _rng = Random.secure();

Uint8List _u(List<int> b) => b is Uint8List ? b : Uint8List.fromList(b);

/// SHA-256. Inputs of at least [sha256IsolateMinBytes] (file chunks, large
/// clips) are hashed on a short-lived helper isolate: pure-Dart SHA-256
/// runs at ~150 MiB/s (AOT, Apple M-series; far less on phones), so a
/// 1 MiB chunk would otherwise block the calling (UI) isolate for
/// milliseconds, and transfers can overlap hashing with decryption, disk
/// and network work.
Future<Uint8List> sha256(List<int> data) async {
  if (data.length < sha256IsolateMinBytes) return _sha256Here(data);
  final d = _u(data);
  try {
    return await Isolate.run(() => _sha256Here(d));
  } on Object {
    // Isolate unavailable (spawn failure): hash here.
    return _sha256Here(d);
  }
}

/// Inputs from this size on are hashed off the calling isolate.
const sha256IsolateMinBytes = 128 * 1024;

Future<Uint8List> _sha256Here(List<int> data) async =>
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

void _checkKeyNonce(List<int> key, List<int> nonce) {
  if (key.length != 32) throw ArgumentError('AES-256-GCM key must be 32 bytes');
  if (nonce.length != 12) throw ArgumentError('AES-GCM nonce must be 12 bytes');
}

/// AES-256-GCM seal via [aeadBackend]: returns `ciphertext ‖ tag`.
Future<Uint8List> aesGcmSeal(
  List<int> key,
  List<int> nonce,
  List<int> plaintext, {
  required List<int> aad,
}) async {
  _checkKeyNonce(key, nonce);
  return aeadBackend.aes256GcmEncrypt(
    _u(key),
    _u(nonce),
    _u(plaintext),
    _u(aad),
  );
}

/// AES-256-GCM open of `ciphertext ‖ tag` via [aeadBackend]; throws
/// [CryptoAuthException].
Future<Uint8List> aesGcmOpen(
  List<int> key,
  List<int> nonce,
  List<int> sealed, {
  required List<int> aad,
}) async {
  _checkKeyNonce(key, nonce);
  if (sealed.length < 16) throw CryptoAuthException('ciphertext too short');
  return aeadBackend.aes256GcmDecrypt(_u(key), _u(nonce), _u(sealed), _u(aad));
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
