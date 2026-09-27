import 'dart:ffi';
import 'dart:typed_data';

import 'package:buffer_core/crypto.dart';
import 'package:ffi/ffi.dart';

import 'native_buffers.dart';

typedef _Ptr = Pointer<Void>;

typedef _NewNative = _Ptr Function();
typedef _FreeNative = Void Function(_Ptr);
typedef _Free = void Function(_Ptr);
// EVP_{En,De}cryptInit_ex(ctx, cipher, engine, key, iv)
typedef _InitNative =
    Int32 Function(_Ptr, _Ptr, _Ptr, Pointer<Uint8>, Pointer<Uint8>);
typedef _Init = int Function(_Ptr, _Ptr, _Ptr, Pointer<Uint8>, Pointer<Uint8>);
// EVP_{En,De}cryptUpdate(ctx, out, &outl, in, inl)
typedef _UpdateNative =
    Int32 Function(_Ptr, Pointer<Uint8>, Pointer<Int32>, Pointer<Uint8>, Int32);
typedef _Update =
    int Function(_Ptr, Pointer<Uint8>, Pointer<Int32>, Pointer<Uint8>, int);
// EVP_{En,De}cryptFinal_ex(ctx, out, &outl)
typedef _FinalNative = Int32 Function(_Ptr, Pointer<Uint8>, Pointer<Int32>);
typedef _Final = int Function(_Ptr, Pointer<Uint8>, Pointer<Int32>);
// EVP_CIPHER_CTX_ctrl(ctx, type, arg, ptr)
typedef _CtrlNative = Int32 Function(_Ptr, Int32, Int32, Pointer<Uint8>);
typedef _Ctrl = int Function(_Ptr, int, int, Pointer<Uint8>);

const _setIvLen = 0x9; // EVP_CTRL_GCM_SET_IVLEN
const _getTag = 0x10; // EVP_CTRL_GCM_GET_TAG
const _setTag = 0x11; // EVP_CTRL_GCM_SET_TAG

final class _OpenSsl {
  _OpenSsl(DynamicLibrary l)
    : ctxNew = l.lookupFunction<_NewNative, _Ptr Function()>(
        'EVP_CIPHER_CTX_new',
      ),
      ctxFree = l.lookupFunction<_FreeNative, _Free>('EVP_CIPHER_CTX_free'),
      cipher = l.lookupFunction<_NewNative, _Ptr Function()>(
        'EVP_aes_256_gcm',
      )(),
      encInit = l.lookupFunction<_InitNative, _Init>('EVP_EncryptInit_ex'),
      encUpdate = l.lookupFunction<_UpdateNative, _Update>('EVP_EncryptUpdate'),
      encFinal = l.lookupFunction<_FinalNative, _Final>('EVP_EncryptFinal_ex'),
      decInit = l.lookupFunction<_InitNative, _Init>('EVP_DecryptInit_ex'),
      decUpdate = l.lookupFunction<_UpdateNative, _Update>('EVP_DecryptUpdate'),
      decFinal = l.lookupFunction<_FinalNative, _Final>('EVP_DecryptFinal_ex'),
      ctrl = l.lookupFunction<_CtrlNative, _Ctrl>('EVP_CIPHER_CTX_ctrl');

  final _Ptr Function() ctxNew;
  final _Free ctxFree;
  final _Ptr cipher;
  final _Init encInit, decInit;
  final _Update encUpdate, decUpdate;
  final _Final encFinal, decFinal;
  final _Ctrl ctrl;
}

/// Sonames tried in order: OpenSSL 3, 1.1, then the unversioned dev link.
const defaultLibcryptoNames = [
  'libcrypto.so.3',
  'libcrypto.so.1.1',
  'libcrypto.so',
];

final _loaded = <String, _OpenSsl>{};

_OpenSsl _open(List<String> names) {
  final cacheKey = names.join('|');
  final hit = _loaded[cacheKey];
  if (hit != null) return hit;
  Object? last;
  for (final n in names) {
    try {
      return _loaded[cacheKey] = _OpenSsl(DynamicLibrary.open(n));
    } on Object catch (e) {
      last = e;
    }
  }
  throw StateError('libcrypto not found (${names.join(', ')}): $last');
}

/// AES-256-GCM from the system OpenSSL `libcrypto` (Linux), loaded with
/// `dlopen` at runtime, so nothing is bundled or built. [libraries] are
/// tried in order (a path works too, e.g. Homebrew's libcrypto on macOS for
/// tests).
class OpenSslAeadBackend implements AeadBackend {
  const OpenSslAeadBackend({this.libraries = defaultLibcryptoNames});

  final List<String> libraries;

  @override
  String get name => 'openssl';

  @override
  Future<Uint8List> aes256GcmEncrypt(
    Uint8List key,
    Uint8List nonce,
    Uint8List plaintext,
    Uint8List aad,
  ) async {
    final o = _open(libraries);
    final m = NativeBuffers();
    final outl = calloc<Int32>();
    final ctx = o.ctxNew();
    try {
      if (ctx == nullptr) throw StateError('EVP_CIPHER_CTX_new failed');
      final k = m.copy(key, secret: true), n = m.copy(nonce), a = m.copy(aad);
      final inp = m.copy(plaintext, secret: true);
      final out = m.alloc(plaintext.length + 16);
      var ok =
          o.encInit(ctx, o.cipher, nullptr, nullptr, nullptr) == 1 &&
          o.ctrl(ctx, _setIvLen, nonce.length, nullptr) == 1 &&
          o.encInit(ctx, nullptr, nullptr, k, n) == 1 &&
          o.encUpdate(ctx, nullptr, outl, a, aad.length) == 1 &&
          o.encUpdate(ctx, out, outl, inp, plaintext.length) == 1;
      var len = outl.value;
      ok = ok && o.encFinal(ctx, out + len, outl) == 1;
      len += outl.value;
      ok =
          ok &&
          len == plaintext.length &&
          o.ctrl(ctx, _getTag, 16, out + len) == 1;
      if (!ok) throw StateError('OpenSSL AES-GCM encrypt failed');
      return m.result(out, len + 16);
    } finally {
      if (ctx != nullptr) o.ctxFree(ctx);
      calloc.free(outl);
      m.free();
    }
  }

  @override
  Future<Uint8List> aes256GcmDecrypt(
    Uint8List key,
    Uint8List nonce,
    Uint8List sealed,
    Uint8List aad,
  ) async {
    if (sealed.length < 16) throw CryptoAuthException('ciphertext too short');
    final o = _open(libraries);
    final ctLen = sealed.length - 16;
    final m = NativeBuffers();
    final outl = calloc<Int32>();
    final ctx = o.ctxNew();
    try {
      if (ctx == nullptr) throw StateError('EVP_CIPHER_CTX_new failed');
      final k = m.copy(key, secret: true), n = m.copy(nonce), a = m.copy(aad);
      final inp = m.copy(sealed);
      final out = m.alloc(ctLen, secret: true);
      final setup =
          o.decInit(ctx, o.cipher, nullptr, nullptr, nullptr) == 1 &&
          o.ctrl(ctx, _setIvLen, nonce.length, nullptr) == 1 &&
          o.decInit(ctx, nullptr, nullptr, k, n) == 1;
      if (!setup) throw StateError('OpenSSL AES-GCM init failed');
      var ok =
          o.decUpdate(ctx, nullptr, outl, a, aad.length) == 1 &&
          o.decUpdate(ctx, out, outl, inp, ctLen) == 1;
      var len = outl.value;
      ok = ok && o.ctrl(ctx, _setTag, 16, inp + ctLen) == 1;
      ok = ok && o.decFinal(ctx, out + len, outl) == 1;
      len += outl.value;
      if (!ok || len != ctLen) {
        throw CryptoAuthException('AEAD authentication failed');
      }
      return m.result(out, ctLen);
    } finally {
      if (ctx != nullptr) o.ctxFree(ctx);
      calloc.free(outl);
      m.free();
    }
  }
}
