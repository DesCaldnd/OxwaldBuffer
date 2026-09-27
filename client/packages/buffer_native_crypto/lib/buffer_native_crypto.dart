/// Native AES-256-GCM for buffer_core: BoringSSL (`package:boring`, built
/// from source by a native-assets hook) with hardware AES/PMULL/CLMUL on
/// Android, iOS, macOS (arm64 + x86_64), Windows and Linux.
library;

import 'dart:ffi';
import 'dart:typed_data';

import 'package:boring/boring.dart' as bssl;
import 'package:buffer_core/crypto.dart';

/// [AeadBackend] backed by BoringSSL's `EVP_AEAD` AES-256-GCM. Calls are
/// synchronous FFI on the calling isolate but run at GiB/s, so a 1 MiB chunk
/// costs well under a millisecond on desktop (low ms on phones).
class BoringAeadBackend implements AeadBackend {
  const BoringAeadBackend();

  @override
  String get name => 'boringssl';

  @override
  Future<Uint8List> aes256GcmEncrypt(
    Uint8List key,
    Uint8List nonce,
    Uint8List plaintext,
    Uint8List aad,
  ) async => _run(key, nonce, plaintext, aad, seal: true);

  @override
  Future<Uint8List> aes256GcmDecrypt(
    Uint8List key,
    Uint8List nonce,
    Uint8List sealed,
    Uint8List aad,
  ) async {
    if (sealed.length < 16) throw CryptoAuthException('ciphertext too short');
    return _run(key, nonce, sealed, aad, seal: false);
  }
}

Uint8List _run(
  Uint8List key,
  Uint8List nonce,
  Uint8List input,
  Uint8List aad, {
  required bool seal,
}) {
  final a = bssl.opensslAllocator;
  // +1 so zero-length buffers still get a valid pointer.
  final k = a<Uint8>(key.length);
  final n = a<Uint8>(nonce.length);
  final inp = a<Uint8>(input.length + 1);
  final ad = a<Uint8>(aad.length + 1);
  final maxOut = seal ? input.length + 16 : input.length;
  final out = a<Uint8>(maxOut + 1);
  final outLen = a<Size>(1);
  Pointer<bssl.EVP_AEAD_CTX> ctx = nullptr;
  try {
    k.asTypedList(key.length).setAll(0, key);
    n.asTypedList(nonce.length).setAll(0, nonce);
    inp.asTypedList(input.length).setAll(0, input);
    ad.asTypedList(aad.length).setAll(0, aad);
    ctx = bssl.EVP_AEAD_CTX_new(bssl.EVP_aead_aes_256_gcm(), k, key.length, 16);
    if (ctx == nullptr) {
      bssl.ERR_clear_error();
      throw StateError('EVP_AEAD_CTX_new failed');
    }
    final ok = seal
        ? bssl.EVP_AEAD_CTX_seal(
            ctx,
            out,
            outLen,
            maxOut,
            n,
            nonce.length,
            inp,
            input.length,
            ad,
            aad.length,
          )
        : bssl.EVP_AEAD_CTX_open(
            ctx,
            out,
            outLen,
            maxOut,
            n,
            nonce.length,
            inp,
            input.length,
            ad,
            aad.length,
          );
    if (ok != 1) {
      bssl.ERR_clear_error();
      if (seal) throw StateError('EVP_AEAD_CTX_seal failed');
      throw CryptoAuthException('AEAD authentication failed');
    }
    return Uint8List.fromList(out.asTypedList(outLen.value));
  } finally {
    if (ctx != nullptr) bssl.EVP_AEAD_CTX_free(ctx);
    // opensslAllocator cleanses (zeroes) every buffer before freeing it.
    for (final p in [k, n, inp, ad, out]) {
      a.free(p);
    }
    a.free(outLen);
  }
}

// AES-256-GCM known answer (NIST GCM test case 16 key/iv/aad, first block).
final _katKey = hexDecode(
  'feffe9928665731c6d6a8f9467308308feffe9928665731c6d6a8f9467308308',
);
final _katNonce = hexDecode('cafebabefacedbaddecaf888');
final _katAad = hexDecode('feedfacedeadbeeffeedfacedeadbeefabaddad2');
final _katPt = hexDecode('d9313225f88406e5a55909c5aff5269a');

/// Returns the fastest backend that works in this process: the native
/// [BoringAeadBackend] if its library loads and matches the pure-Dart
/// reference on a known answer, else the pure-Dart backend moved off the
/// calling isolate ([IsolateAeadBackend]). [onFallback] receives the reason.
Future<AeadBackend> selectAeadBackend({
  void Function(Object error)? onFallback,
}) async {
  const native = BoringAeadBackend();
  const dart = DartAeadBackend();
  try {
    final want = await dart.aes256GcmEncrypt(
      _katKey,
      _katNonce,
      _katPt,
      _katAad,
    );
    final got = await native.aes256GcmEncrypt(
      _katKey,
      _katNonce,
      _katPt,
      _katAad,
    );
    final back = await native.aes256GcmDecrypt(
      _katKey,
      _katNonce,
      want,
      _katAad,
    );
    if (hexEncode(got) != hexEncode(want) ||
        hexEncode(back) != hexEncode(_katPt)) {
      throw StateError('BoringSSL known-answer mismatch');
    }
    return native;
  } on Object catch (e) {
    onFallback?.call(e);
    return const IsolateAeadBackend(dart);
  }
}
