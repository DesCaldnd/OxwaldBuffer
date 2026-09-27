import 'dart:ffi';
import 'dart:typed_data';

import 'package:buffer_core/crypto.dart';
import 'package:ffi/ffi.dart';

import 'native_buffers.dart';

typedef _Handle = Pointer<Void>;

/// BCRYPT_AUTHENTICATED_CIPHER_MODE_INFO (bcrypt.h).
final class _AuthInfo extends Struct {
  @Uint32()
  external int cbSize;
  @Uint32()
  external int dwInfoVersion;
  external Pointer<Uint8> pbNonce;
  @Uint32()
  external int cbNonce;
  external Pointer<Uint8> pbAuthData;
  @Uint32()
  external int cbAuthData;
  external Pointer<Uint8> pbTag;
  @Uint32()
  external int cbTag;
  external Pointer<Uint8> pbMacContext;
  @Uint32()
  external int cbMacContext;
  @Uint32()
  external int cbAAD;
  @Uint64()
  external int cbData;
  @Uint32()
  external int dwFlags;
}

// NTSTATUS BCryptOpenAlgorithmProvider(BCRYPT_ALG_HANDLE*, LPCWSTR, LPCWSTR, ULONG)
typedef _OpenNative =
    Int32 Function(Pointer<_Handle>, Pointer<Uint16>, Pointer<Uint16>, Uint32);
typedef _Open =
    int Function(Pointer<_Handle>, Pointer<Uint16>, Pointer<Uint16>, int);
// NTSTATUS BCryptSetProperty(BCRYPT_HANDLE, LPCWSTR, PUCHAR, ULONG, ULONG)
typedef _SetPropNative =
    Int32 Function(_Handle, Pointer<Uint16>, Pointer<Uint16>, Uint32, Uint32);
typedef _SetProp =
    int Function(_Handle, Pointer<Uint16>, Pointer<Uint16>, int, int);
// NTSTATUS BCryptGenerateSymmetricKey(alg, &key, pbKeyObject, cbKeyObject,
//     pbSecret, cbSecret, flags)
typedef _GenKeyNative =
    Int32 Function(
      _Handle,
      Pointer<_Handle>,
      Pointer<Uint8>,
      Uint32,
      Pointer<Uint8>,
      Uint32,
      Uint32,
    );
typedef _GenKey =
    int Function(
      _Handle,
      Pointer<_Handle>,
      Pointer<Uint8>,
      int,
      Pointer<Uint8>,
      int,
      int,
    );
// NTSTATUS BCryptDestroyKey(BCRYPT_KEY_HANDLE)
typedef _DestroyNative = Int32 Function(_Handle);
typedef _Destroy = int Function(_Handle);
// NTSTATUS BCrypt{En,De}crypt(key, pbInput, cbInput, pPaddingInfo, pbIV,
//     cbIV, pbOutput, cbOutput, &cbResult, flags)
typedef _CryptNative =
    Int32 Function(
      _Handle,
      Pointer<Uint8>,
      Uint32,
      Pointer<_AuthInfo>,
      Pointer<Uint8>,
      Uint32,
      Pointer<Uint8>,
      Uint32,
      Pointer<Uint32>,
      Uint32,
    );
typedef _Crypt =
    int Function(
      _Handle,
      Pointer<Uint8>,
      int,
      Pointer<_AuthInfo>,
      Pointer<Uint8>,
      int,
      Pointer<Uint8>,
      int,
      Pointer<Uint32>,
      int,
    );

const _statusAuthTagMismatch = 0xC000A002; // STATUS_AUTH_TAG_MISMATCH

Pointer<Uint16> _wide(String s) {
  final p = calloc<Uint16>(s.length + 1);
  p.asTypedList(s.length).setAll(0, s.codeUnits);
  return p;
}

final class _Cng {
  _Cng(DynamicLibrary l)
    : genKey = l.lookupFunction<_GenKeyNative, _GenKey>(
        'BCryptGenerateSymmetricKey',
      ),
      destroyKey = l.lookupFunction<_DestroyNative, _Destroy>(
        'BCryptDestroyKey',
      ),
      encrypt = l.lookupFunction<_CryptNative, _Crypt>('BCryptEncrypt'),
      decrypt = l.lookupFunction<_CryptNative, _Crypt>('BCryptDecrypt') {
    final open = l.lookupFunction<_OpenNative, _Open>(
      'BCryptOpenAlgorithmProvider',
    );
    final setProp = l.lookupFunction<_SetPropNative, _SetProp>(
      'BCryptSetProperty',
    );
    final h = calloc<_Handle>();
    final aes = _wide('AES');
    final prop = _wide('ChainingMode');
    final gcm = _wide('ChainingModeGCM');
    try {
      var st = open(h, aes, nullptr, 0);
      if (st != 0) throw StateError('BCryptOpenAlgorithmProvider: $st');
      // cbInput is in bytes, including the terminating NUL.
      st = setProp(h.value, prop, gcm, ('ChainingModeGCM'.length + 1) * 2, 0);
      if (st != 0) throw StateError('BCryptSetProperty(GCM): $st');
      alg = h.value;
    } finally {
      calloc
        ..free(h)
        ..free(aes)
        ..free(prop)
        ..free(gcm);
    }
  }

  // The provider handle is shared for the process lifetime (CNG algorithm
  // handles are thread-safe); keys are created per call.
  late final _Handle alg;
  final _GenKey genKey;
  final _Destroy destroyKey;
  final _Crypt encrypt;
  final _Crypt decrypt;
}

_Cng? _cng;
_Cng get _lib => _cng ??= _Cng(DynamicLibrary.open('bcrypt.dll'));

/// AES-256-GCM from Windows CNG (`bcrypt.dll`, AES-NI + CLMUL), part of the
/// OS since Vista, so nothing is bundled or built.
class CngAeadBackend implements AeadBackend {
  const CngAeadBackend();

  @override
  String get name => 'cng';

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
  final c = _lib;
  final m = NativeBuffers();
  final hKey = calloc<_Handle>();
  final info = calloc<_AuthInfo>();
  final res = calloc<Uint32>();
  try {
    final k = m.copy(key, secret: true), n = m.copy(nonce), a = m.copy(aad);
    final inp = m.copy(input, secret: seal);
    final dataLen = seal ? input.length : input.length - 16;
    final out = m.alloc(dataLen + 16, secret: !seal);
    // Encrypt: tag written after the ciphertext; decrypt: tag read from the
    // end of the sealed input.
    final tag = seal ? out + dataLen : inp + dataLen;
    var st = c.genKey(c.alg, hKey, nullptr, 0, k, key.length, 0);
    if (st != 0) throw StateError('BCryptGenerateSymmetricKey: $st');
    info.ref
      ..cbSize = sizeOf<_AuthInfo>()
      ..dwInfoVersion =
          1 // BCRYPT_AUTHENTICATED_CIPHER_MODE_INFO_VERSION
      ..pbNonce = n
      ..cbNonce = nonce.length
      ..pbAuthData = aad.isEmpty ? nullptr : a
      ..cbAuthData = aad.length
      ..pbTag = tag
      ..cbTag = 16;
    final f = seal ? c.encrypt : c.decrypt;
    st = f(
      hKey.value,
      dataLen == 0 ? nullptr : inp,
      dataLen,
      info,
      nullptr,
      0,
      dataLen == 0 ? nullptr : out,
      dataLen,
      res,
      0,
    );
    if (st != 0) {
      if (!seal) {
        throw CryptoAuthException(
          (st & 0xFFFFFFFF) == _statusAuthTagMismatch
              ? 'AEAD authentication failed'
              : 'AEAD decrypt failed ($st)',
        );
      }
      throw StateError('BCryptEncrypt: $st');
    }
    if (res.value != dataLen) {
      throw StateError('CNG returned ${res.value} bytes');
    }
    return m.result(out, seal ? dataLen + 16 : dataLen);
  } finally {
    if (hKey.value != nullptr) c.destroyKey(hKey.value);
    calloc
      ..free(hKey)
      ..free(info)
      ..free(res);
    m.free();
  }
}
