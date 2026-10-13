/// Content signatures (contract v1.2, spec/crypto.md §15; reference
/// server/pkg/e2e/signing.go; vectors signing_key_proof.json,
/// clip_signature.json, file_signature.json).
library;

import 'dart:async';
import 'dart:collection';
import 'dart:io' show Platform;
import 'dart:isolate';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' as c;

import '../gen/buffer/v1/clips.pb.dart' show ClipHeader;
import '../gen/buffer/v1/common.pb.dart' show DeviceInfo;
import '../gen/buffer/v1/files.pb.dart' show FileHeader;
import 'bytes.dart';
import 'clip_crypto.dart' show clipAadBase;
import 'file_crypto.dart' show fileAadBase;
import 'primitives.dart';

/// Domain label of `signing_key_proof` (§15.1).
const signingKeyLabel = 'buffer/v1/signing-key';

/// Domain label of clip signature messages (§15.2).
const clipSignatureLabel = 'buffer/v1/clip-signature';

/// Domain label of file signature messages (§15.3).
const fileSignatureLabel = 'buffer/v1/file-signature';

/// Sizes of the Ed25519 seed, public key and signature.
const signingSeedBytes = 32;

/// Raw Ed25519 public key length.
const signingPublicKeyBytes = 32;

/// Ed25519 signature length (`ContentSignature.signature`).
const signatureBytes = 64;

final _ed25519 = c.Ed25519();

/// Fresh random 32-byte Ed25519 seed (kept in secure storage, §15.1).
Uint8List generateSigningSeed() => randomBytes(signingSeedBytes);

/// Raw Ed25519 public key of [seed] (RFC 8032).
Future<Uint8List> signingPublicKey(List<int> seed) async {
  if (seed.length != signingSeedBytes) {
    throw ArgumentError.value(seed.length, 'seed', 'must be 32 bytes');
  }
  final kp = await _ed25519.newKeyPairFromSeed(seed);
  final pub = await kp.extractPublicKey();
  return Uint8List.fromList(pub.bytes);
}

/// `lp("buffer/v1/signing-key") ‖ lp(ns) ‖ lp(device_id) ‖ lp(sign_pub)`.
Uint8List signingKeyProofInput(
        String ns, String deviceId, List<int> signingPublicKey) =>
    concatBytes([
      lpString(signingKeyLabel),
      lpString(ns),
      lpString(deviceId),
      lp(signingPublicKey),
    ]);

/// `signing_key_proof = HMAC(proof_key, signingKeyProofInput(...))` (§15.1).
Future<Uint8List> computeSigningKeyProof({
  required List<int> proofKey,
  required String namespace,
  required String deviceId,
  required List<int> signingPublicKey,
}) {
  if (signingPublicKey.length != signingPublicKeyBytes) {
    throw ArgumentError.value(
        signingPublicKey.length, 'signingPublicKey', 'must be 32 bytes');
  }
  return hmacSha256(
      proofKey, signingKeyProofInput(namespace, deviceId, signingPublicKey));
}

/// Constant-time check of a signing key proof; false unless the key and the
/// proof are 32 bytes each.
Future<bool> verifySigningKeyProof({
  required List<int> proofKey,
  required String namespace,
  required String deviceId,
  required List<int> signingPublicKey,
  required List<int> proof,
}) async {
  if (signingPublicKey.length != signingPublicKeyBytes || proof.length != 32) {
    return false;
  }
  final want = await hmacSha256(
      proofKey, signingKeyProofInput(namespace, deviceId, signingPublicKey));
  return constantTimeEquals(want, proof);
}

/// `chunk_hash_i = SHA256(ct_i)` over the transport ciphertext incl. tag.
Future<Uint8List> chunkHash(List<int> ciphertext) => sha256(ciphertext);

/// `chunks_hash = SHA256(chunk_hash_0 ‖ … ‖ chunk_hash_{n−1})`.
Future<Uint8List> chunksHashOf(Iterable<List<int>> chunkHashes) =>
    sha256(concatBytes(chunkHashes));

/// Collects `chunk_hash_i` in index order (sender while encrypting, receiver
/// while decrypting) and finishes `chunks_hash` (§15.2). Hashes of chunks
/// handled earlier (resume) are added with [addHash].
class ChunkHasher {
  final _hashes = <Uint8List>[];

  /// Hashes collected so far (index order).
  List<Uint8List> get hashes => List.unmodifiable(_hashes);

  /// Number of chunks hashed.
  int get length => _hashes.length;

  /// Hashes [ciphertext] as the next chunk and returns its hash.
  Future<Uint8List> add(List<int> ciphertext) async {
    final h = await chunkHash(ciphertext);
    _hashes.add(h);
    return h;
  }

  /// Adds an already computed chunk hash (32 bytes).
  void addHash(List<int> hash) {
    if (hash.length != 32) {
      throw ArgumentError.value(hash.length, 'hash', 'must be 32 bytes');
    }
    _hashes.add(Uint8List.fromList(hash));
  }

  /// `chunks_hash` over every hash added.
  Future<Uint8List> sum() => chunksHashOf(_hashes);
}

/// `meta_hash = SHA256(lp(meta_nonce) ‖ lp(encrypted_meta))` (§15.3).
Future<Uint8List> fileMetaHash(List<int> metaNonce, List<int> encryptedMeta) =>
    sha256(concatBytes([lp(metaNonce), lp(encryptedMeta)]));

/// `lp("buffer/v1/clip-signature") ‖ lp(aad_base) ‖ lp(chunks_hash)`.
Uint8List clipSignatureMessage(List<int> aadBase, List<int> chunksHash) =>
    concatBytes(
        [lpString(clipSignatureLabel), lp(aadBase), lp(chunksHash)]);

/// `lp("buffer/v1/file-signature") ‖ lp(aad_base) ‖ lp(meta_hash) ‖
/// lp(chunks_hash)`.
Uint8List fileSignatureMessage(
        List<int> aadBase, List<int> metaHash, List<int> chunksHash) =>
    concatBytes([
      lpString(fileSignatureLabel),
      lp(aadBase),
      lp(metaHash),
      lp(chunksHash),
    ]);

/// Signature message of a clip with [header] in [ns].
Future<Uint8List> clipSignatureMessageFor(
        String ns, ClipHeader header, List<int> chunksHash) async =>
    clipSignatureMessage(await clipAadBase(ns, header), chunksHash);

/// Signature message of a file with [header] (incl. meta) in [ns].
Future<Uint8List> fileSignatureMessageFor(
        String ns, FileHeader header, List<int> chunksHash) async =>
    fileSignatureMessage(await fileAadBase(ns, header),
        await fileMetaHash(header.metaNonce, header.encryptedMeta), chunksHash);

/// Ed25519 signature (64 bytes) of [message] with the key of [seed].
Future<Uint8List> ed25519Sign(List<int> seed, List<int> message) async {
  final kp = await _ed25519.newKeyPairFromSeed(seed);
  final sig = await _ed25519.sign(message, keyPair: kp);
  return Uint8List.fromList(sig.bytes);
}

/// Ed25519 verification; false for malformed keys/signatures.
///
/// Pure-Dart Ed25519 costs ~1.3 ms per verification on an Apple M-series
/// CPU (AOT) and several times that on phones — every received signed clip
/// and file pays it. It therefore runs on short-lived helper isolates
/// (`Isolate.run`, ~30 µs overhead): the calling (UI) isolate is not
/// blocked, and the many verifications of a resync run in parallel on up
/// to [ed25519VerifyConcurrency] cores. Falls back to the calling isolate
/// if an isolate cannot be started.
Future<bool> ed25519Verify(
    List<int> publicKey, List<int> message, List<int> signature) async {
  if (publicKey.length != signingPublicKeyBytes ||
      signature.length != signatureBytes) {
    return false;
  }
  final pk = Uint8List.fromList(publicKey);
  final msg = message is Uint8List ? message : Uint8List.fromList(message);
  final sig = Uint8List.fromList(signature);
  await _verifySlots.acquire();
  try {
    return await Isolate.run(() => _ed25519VerifyHere(pk, msg, sig));
  } on Object {
    // Isolate unavailable (spawn failure): verify here.
    return _ed25519VerifyHere(pk, msg, sig);
  } finally {
    _verifySlots.release();
  }
}

/// Maximum number of Ed25519 verifications running at once on helper
/// isolates (leaves a core for the UI).
final int ed25519VerifyConcurrency =
    (Platform.numberOfProcessors - 1).clamp(1, 4);

final _verifySlots = _Slots(ed25519VerifyConcurrency);

/// Counting semaphore.
class _Slots {
  _Slots(this._free);
  int _free;
  final _waiting = Queue<Completer<void>>();

  Future<void> acquire() {
    if (_free > 0) {
      _free--;
      return Future.value();
    }
    final c = Completer<void>();
    _waiting.add(c);
    return c.future;
  }

  void release() {
    if (_waiting.isNotEmpty) {
      _waiting.removeFirst().complete();
    } else {
      _free++;
    }
  }
}

Future<bool> _ed25519VerifyHere(
    Uint8List publicKey, Uint8List message, Uint8List signature) async {
  try {
    return await _ed25519.verify(message,
        signature: c.Signature(signature,
            publicKey:
                c.SimplePublicKey(publicKey, type: c.KeyPairType.ed25519)));
  } on Object {
    return false;
  }
}

/// Signs a clip given its `chunks_hash` (§15.2).
Future<Uint8List> signClipHash(List<int> seed, String ns, ClipHeader header,
        List<int> chunksHash) async =>
    ed25519Sign(seed, await clipSignatureMessageFor(ns, header, chunksHash));

/// Signs a file given its `chunks_hash` (§15.3).
Future<Uint8List> signFileHash(List<int> seed, String ns, FileHeader header,
        List<int> chunksHash) async =>
    ed25519Sign(seed, await fileSignatureMessageFor(ns, header, chunksHash));

/// Receiver-side authenticity of a clip or file (spec §15.4,
/// CONTRACT.md §13.3).
enum SignatureStatus {
  /// A signature is present, the sender's signing key proof verifies with
  /// our proof key and the Ed25519 signature is valid.
  verified,

  /// No signature from a sender without a signing key (≤ 1.3), or the
  /// sender's proof cannot be checked (`needs_relogin`, unknown sender, no
  /// proof key). UI: neutral hint "не подтверждено подписью".
  unverified,

  /// No signature although the sender device has a registered signing key
  /// whose proof verifies (now, or when it was first seen): the trailer was
  /// probably stripped (server downgrade). Show a warning; never auto-copy
  /// / auto-save.
  missing,

  /// A signature is present but the proof or the signature fails, or it is
  /// not 64 bytes. Show a security warning; never auto-copy / auto-save.
  invalid,

  /// The signature is valid but the sender device is revoked (spec §15.4:
  /// "revoked device"): its keys may be in a thief's hands. Show a warning;
  /// never auto-copy / auto-save.
  revokedSender;

  /// Content must not be trusted automatically (warning, no auto-copy).
  bool get untrusted =>
      this == invalid || this == revokedSender || this == missing;
}

/// Evaluates §15.4 for content whose signature message is [message].
///
/// [signature] null = no trailer. [sender] is the sender's current
/// `DeviceInfo` (null = unknown). [proofKey] null = we cannot verify proofs.
/// [knownSigner]: the sender had a verified signing key when the content
/// was created (see `KeyManager.verifyContent`, which remembers signers so
/// that a server hiding the key later does not help): unsigned content is
/// then [SignatureStatus.missing] instead of neutral `unverified`.
Future<SignatureStatus> evaluateSignature({
  required List<int>? signature,
  required List<int> message,
  required DeviceInfo? sender,
  required List<int>? proofKey,
  required String namespace,
  bool knownSigner = false,
}) async {
  if (signature == null) {
    return knownSigner ? SignatureStatus.missing : SignatureStatus.unverified;
  }
  if (signature.length != signatureBytes) return SignatureStatus.invalid;
  if (sender == null || proofKey == null || sender.needsRelogin) {
    return SignatureStatus.unverified;
  }
  final proofOk = await verifySigningKeyProof(
      proofKey: proofKey,
      namespace: namespace,
      deviceId: sender.deviceId,
      signingPublicKey: sender.signingPublicKey,
      proof: sender.signingKeyProof);
  if (!proofOk) return SignatureStatus.invalid;
  if (!await ed25519Verify(sender.signingPublicKey, message, signature)) {
    return SignatureStatus.invalid;
  }
  return sender.revoked
      ? SignatureStatus.revokedSender
      : SignatureStatus.verified;
}

/// [d] has a signing key whose proof verifies with [proofKey] (not
/// `needs_relogin`).
Future<bool> hasVerifiedSigningKey(
    DeviceInfo? d, List<int>? proofKey, String namespace) async {
  if (d == null ||
      proofKey == null ||
      d.needsRelogin ||
      d.signingPublicKey.isEmpty) {
    return false;
  }
  return verifySigningKeyProof(
      proofKey: proofKey,
      namespace: namespace,
      deviceId: d.deviceId,
      signingPublicKey: d.signingPublicKey,
      proof: d.signingKeyProof);
}
