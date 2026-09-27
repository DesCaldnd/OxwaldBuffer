import 'dart:isolate';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' as c;

/// Thrown when an AEAD tag or any authenticity check fails.
class CryptoAuthException implements Exception {
  CryptoAuthException(this.message);
  final String message;
  @override
  String toString() => 'CryptoAuthException: $message';
}

/// Pluggable AES-256-GCM implementation (96-bit nonce, 128-bit tag).
///
/// Every AEAD operation of the protocol (clips, files, file meta, envelopes)
/// goes through [aeadBackend]. Implementations must be byte-for-byte
/// compatible (see `testvectors/` and [aeadConformanceFailures]).
///
/// Callers ([aesGcmSeal]/[aesGcmOpen] in `primitives.dart`) already validate
/// key (32 bytes) and nonce (12 bytes) lengths and that a sealed input has at
/// least 16 bytes.
abstract interface class AeadBackend {
  /// Human-readable backend name (diagnostics / benchmarks).
  String get name;

  /// Returns `ciphertext ‖ tag`.
  Future<Uint8List> aes256GcmEncrypt(
    Uint8List key,
    Uint8List nonce,
    Uint8List plaintext,
    Uint8List aad,
  );

  /// Opens `ciphertext ‖ tag`; throws [CryptoAuthException] on any
  /// authentication failure.
  Future<Uint8List> aes256GcmDecrypt(
    Uint8List key,
    Uint8List nonce,
    Uint8List sealed,
    Uint8List aad,
  );
}

/// The backend used by all protocol code in this isolate. Defaults to the
/// pure-Dart [DartAeadBackend]; apps may install a native one at startup.
AeadBackend aeadBackend = const DartAeadBackend();

final _aes = c.AesGcm.with256bits(nonceLength: 12);

/// Pure-Dart AES-256-GCM (`package:cryptography`). Portable but slow
/// (~20 MiB/s AOT on Apple M-series, several times slower on phones).
class DartAeadBackend implements AeadBackend {
  const DartAeadBackend();

  @override
  String get name => 'dart';

  @override
  Future<Uint8List> aes256GcmEncrypt(
    Uint8List key,
    Uint8List nonce,
    Uint8List plaintext,
    Uint8List aad,
  ) async {
    final box = await _aes.encrypt(
      plaintext,
      secretKey: c.SecretKey(key),
      nonce: nonce,
      aad: aad,
    );
    return Uint8List(box.cipherText.length + 16)
      ..setAll(0, box.cipherText)
      ..setAll(box.cipherText.length, box.mac.bytes);
  }

  @override
  Future<Uint8List> aes256GcmDecrypt(
    Uint8List key,
    Uint8List nonce,
    Uint8List sealed,
    Uint8List aad,
  ) async {
    if (sealed.length < 16) throw CryptoAuthException('ciphertext too short');
    final n = sealed.length - 16;
    final box = c.SecretBox(
      Uint8List.sublistView(sealed, 0, n),
      nonce: nonce,
      mac: c.Mac(Uint8List.sublistView(sealed, n)),
    );
    try {
      final pt = await _aes.decrypt(box, secretKey: c.SecretKey(key), aad: aad);
      return pt is Uint8List ? pt : Uint8List.fromList(pt);
    } on c.SecretBoxAuthenticationError {
      throw CryptoAuthException('AEAD authentication failed');
    }
  }
}

/// Runs operations on payloads of at least [minBytes] in a short-lived
/// isolate (`Isolate.run`) so a CPU-heavy [inner] backend doesn't block the
/// calling (UI) isolate. Only one payload copy is in flight per call, so
/// memory stays bounded by the caller's chunk pipeline.
class IsolateAeadBackend implements AeadBackend {
  const IsolateAeadBackend(this.inner, {this.minBytes = 64 * 1024});

  /// Must be sendable to another isolate (e.g. a const object).
  final AeadBackend inner;
  final int minBytes;

  @override
  String get name => '${inner.name}+isolate';

  @override
  Future<Uint8List> aes256GcmEncrypt(
    Uint8List key,
    Uint8List nonce,
    Uint8List plaintext,
    Uint8List aad,
  ) {
    if (plaintext.length < minBytes) {
      return inner.aes256GcmEncrypt(key, nonce, plaintext, aad);
    }
    final b = inner;
    return Isolate.run(() => b.aes256GcmEncrypt(key, nonce, plaintext, aad));
  }

  @override
  Future<Uint8List> aes256GcmDecrypt(
    Uint8List key,
    Uint8List nonce,
    Uint8List sealed,
    Uint8List aad,
  ) {
    if (sealed.length < minBytes) {
      return inner.aes256GcmDecrypt(key, nonce, sealed, aad);
    }
    final b = inner;
    return Isolate.run(() => b.aes256GcmDecrypt(key, nonce, sealed, aad));
  }
}
