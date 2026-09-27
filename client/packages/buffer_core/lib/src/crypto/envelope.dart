import 'dart:typed_data';

import 'bytes.dart';
import 'primitives.dart';

/// Thrown for malformed inputs (wrong sizes, low-order keys, bad headers).
class CryptoFormatException implements Exception {
  CryptoFormatException(this.message);
  final String message;
  @override
  String toString() => 'CryptoFormatException: $message';
}

/// Wire fields of a key envelope (spec §7.2).
class SealedEnvelope {
  SealedEnvelope({
    required this.hkdfSalt,
    required this.nonce,
    required this.ciphertext,
  });
  final Uint8List hkdfSalt;
  final Uint8List nonce;
  final Uint8List ciphertext;
}

/// `ctx` of spec §7.2 (HKDF info and GCM AAD).
Uint8List envelopeContext({
  required String namespace,
  required int epoch,
  required String senderDeviceId,
  required String recipientDeviceId,
  required List<int> senderPublicKey,
  required List<int> recipientPublicKey,
}) =>
    concatBytes([
      lpString('buffer/v1/envelope'),
      lpString(namespace),
      u32(epoch),
      lpString(senderDeviceId),
      lpString(recipientDeviceId),
      lp(senderPublicKey),
      lp(recipientPublicKey),
    ]);

void _check(bool ok, String what) {
  if (!ok) throw CryptoFormatException(what);
}

Future<Uint8List> _shared(List<int> priv, List<int> pub) async {
  _check(priv.length == 32, 'private key must be 32 bytes');
  _check(pub.length == 32, 'public key must be 32 bytes');
  final s = await x25519(priv, pub);
  _check(!isAllZero(s), 'X25519 shared secret is all zeros');
  return s;
}

/// Wraps K_ns for a recipient. [hkdfSalt]/[nonce] are random unless given
/// (tests only).
Future<SealedEnvelope> wrapEnvelope({
  required String namespace,
  required int epoch,
  required String senderDeviceId,
  required List<int> senderPrivateKey,
  required String recipientDeviceId,
  required List<int> recipientPublicKey,
  required List<int> namespaceKey,
  List<int>? hkdfSalt,
  List<int>? nonce,
}) async {
  _check(namespaceKey.length == 32, 'K_ns must be 32 bytes');
  final shared = await _shared(senderPrivateKey, recipientPublicKey);
  final senderPublic = await x25519PublicKey(senderPrivateKey);
  final ctx = envelopeContext(
    namespace: namespace,
    epoch: epoch,
    senderDeviceId: senderDeviceId,
    recipientDeviceId: recipientDeviceId,
    senderPublicKey: senderPublic,
    recipientPublicKey: recipientPublicKey,
  );
  final salt = Uint8List.fromList(hkdfSalt ?? randomBytes(32));
  final n = Uint8List.fromList(nonce ?? randomBytes(12));
  final wrapKey = await hkdfSha256(ikm: shared, salt: salt, info: ctx);
  final ct = await aesGcmSeal(wrapKey, n, namespaceKey, aad: ctx);
  return SealedEnvelope(hkdfSalt: salt, nonce: n, ciphertext: ct);
}

/// Unwraps an envelope (spec §7.3). The caller MUST have verified the
/// sender's device proof first. Throws [CryptoFormatException] or
/// [CryptoAuthException].
Future<Uint8List> unwrapEnvelope({
  required String namespace,
  required int epoch,
  required String senderDeviceId,
  required List<int> senderPublicKey,
  required String recipientDeviceId,
  required List<int> recipientPrivateKey,
  List<int>? recipientPublicKey,
  required SealedEnvelope sealed,
}) async {
  _check(sealed.hkdfSalt.length == 32, 'hkdf_salt must be 32 bytes');
  _check(sealed.nonce.length == 12, 'nonce must be 12 bytes');
  _check(sealed.ciphertext.length == 48, 'ciphertext must be 48 bytes');
  final shared = await _shared(recipientPrivateKey, senderPublicKey);
  final rPub = await x25519PublicKey(recipientPrivateKey);
  if (recipientPublicKey != null && !constantTimeEquals(rPub, recipientPublicKey)) {
    throw CryptoAuthException('recipient public key does not match');
  }
  final ctx = envelopeContext(
    namespace: namespace,
    epoch: epoch,
    senderDeviceId: senderDeviceId,
    recipientDeviceId: recipientDeviceId,
    senderPublicKey: senderPublicKey,
    recipientPublicKey: rPub,
  );
  final wrapKey = await hkdfSha256(ikm: shared, salt: sealed.hkdfSalt, info: ctx);
  return aesGcmOpen(wrapKey, sealed.nonce, sealed.ciphertext, aad: ctx);
}
