import 'dart:ffi';
import 'dart:typed_data';

import 'package:buffer_core/crypto.dart';

// CCCryptorStatus CCCryptorGCMOneshotEncrypt(CCAlgorithm alg,
//     const void *key, size_t keyLength, const void *iv, size_t ivLength,
//     const void *aData, size_t aDataLength, const void *dataIn,
//     size_t dataInLength, void *cipherOut, void *tagOut, size_t tagLength);
// (CommonCryptorSPI.h; Decrypt has the same shape with `const void *tagIn`.)
// Resolved from the process (libSystem), as no native asset provides them.
typedef _GcmNative =
    Int32 Function(
      Uint32,
      Pointer<Uint8>,
      Size,
      Pointer<Uint8>,
      Size,
      Pointer<Uint8>,
      Size,
      Pointer<Uint8>,
      Size,
      Pointer<Uint8>,
      Pointer<Uint8>,
      Size,
    );

@Native<_GcmNative>(symbol: 'CCCryptorGCMOneshotEncrypt', isLeaf: true)
external int _ccEncrypt(
  int alg,
  Pointer<Uint8> key,
  int keyLength,
  Pointer<Uint8> iv,
  int ivLength,
  Pointer<Uint8> aad,
  int aadLength,
  Pointer<Uint8> dataIn,
  int dataInLength,
  Pointer<Uint8> dataOut,
  Pointer<Uint8> tag,
  int tagLength,
);

@Native<_GcmNative>(symbol: 'CCCryptorGCMOneshotDecrypt', isLeaf: true)
external int _ccDecrypt(
  int alg,
  Pointer<Uint8> key,
  int keyLength,
  Pointer<Uint8> iv,
  int ivLength,
  Pointer<Uint8> aad,
  int aadLength,
  Pointer<Uint8> dataIn,
  int dataInLength,
  Pointer<Uint8> dataOut,
  Pointer<Uint8> tag,
  int tagLength,
);

const _kCCAlgorithmAES = 0;
const _kCCSuccess = 0;

/// AES-256-GCM from Apple's CommonCrypto (corecrypto: AES + PMULL on Apple
/// silicon, AES-NI + CLMUL on Intel), part of libSystem on macOS and iOS, so
/// nothing is bundled or built. Leaf FFI calls read and write the Dart typed
/// data in place (no native copies of keys or plaintext).
class CommonCryptoAeadBackend implements AeadBackend {
  const CommonCryptoAeadBackend();

  @override
  String get name => 'commoncrypto';

  @override
  Future<Uint8List> aes256GcmEncrypt(
    Uint8List key,
    Uint8List nonce,
    Uint8List plaintext,
    Uint8List aad,
  ) async {
    final len = plaintext.length;
    final out = Uint8List(len + 16);
    final st = _ccEncrypt(
      _kCCAlgorithmAES,
      key.address,
      key.length,
      nonce.address,
      nonce.length,
      aad.address,
      aad.length,
      plaintext.address,
      len,
      out.address,
      Uint8List.sublistView(out, len).address,
      16,
    );
    if (st != _kCCSuccess) {
      throw StateError('CCCryptorGCMOneshotEncrypt failed: $st');
    }
    return out;
  }

  @override
  Future<Uint8List> aes256GcmDecrypt(
    Uint8List key,
    Uint8List nonce,
    Uint8List sealed,
    Uint8List aad,
  ) async {
    if (sealed.length < 16) throw CryptoAuthException('ciphertext too short');
    final len = sealed.length - 16;
    final out = Uint8List(len);
    final st = _ccDecrypt(
      _kCCAlgorithmAES,
      key.address,
      key.length,
      nonce.address,
      nonce.length,
      aad.address,
      aad.length,
      sealed.address,
      len,
      out.address,
      Uint8List.sublistView(sealed, len).address,
      16,
    );
    if (st != _kCCSuccess) {
      out.fillRange(0, len, 0); // never leak unauthenticated plaintext
      throw CryptoAuthException('AEAD authentication failed');
    }
    return out;
  }
}
