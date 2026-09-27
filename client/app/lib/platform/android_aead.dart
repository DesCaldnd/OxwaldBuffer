import 'package:buffer_core/crypto.dart';
import 'package:flutter/services.dart';

/// AES-256-GCM on Android through `javax.crypto` (Conscrypt = BoringSSL with
/// ARMv8 AES/PMULL), channel `app.buffer/aead` in MainActivity.kt. Android
/// exposes no native crypto library to apps, so this is the fast path there;
/// the platform side runs on a background task queue, off the UI thread.
class AndroidAeadBackend implements AeadBackend {
  const AndroidAeadBackend();

  static const _ch = MethodChannel('app.buffer/aead');

  @override
  String get name => 'javax.crypto';

  Future<Uint8List> _call(String method, Uint8List key, Uint8List nonce,
      Uint8List data, Uint8List aad) async {
    try {
      final r = await _ch.invokeMethod<Uint8List>(method, {
        'key': key,
        'nonce': nonce,
        'data': data,
        'aad': aad,
      });
      if (r == null) throw StateError('app.buffer/aead $method: no result');
      return r;
    } on PlatformException catch (e) {
      if (e.code == 'auth') {
        throw CryptoAuthException('AEAD authentication failed');
      }
      rethrow;
    }
  }

  @override
  Future<Uint8List> aes256GcmEncrypt(Uint8List key, Uint8List nonce,
          Uint8List plaintext, Uint8List aad) =>
      _call('seal', key, nonce, plaintext, aad);

  @override
  Future<Uint8List> aes256GcmDecrypt(
      Uint8List key, Uint8List nonce, Uint8List sealed, Uint8List aad) async {
    if (sealed.length < 16) {
      throw CryptoAuthException('ciphertext too short');
    }
    return _call('open', key, nonce, sealed, aad);
  }
}
