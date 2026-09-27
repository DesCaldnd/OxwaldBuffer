/// Native AES-256-GCM for buffer_core from the crypto library the OS already
/// ships, called through `dart:ffi` (no native build step, nothing bundled):
///
/// * macOS / iOS: CommonCrypto ([CommonCryptoAeadBackend]);
/// * Windows: CNG `bcrypt.dll` ([CngAeadBackend]);
/// * Linux: OpenSSL `libcrypto` via dlopen ([OpenSslAeadBackend]).
///
/// Android has no public native crypto library for apps; the Flutter app
/// passes a platform-channel backend (javax.crypto) to [selectAeadBackend].
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:buffer_core/crypto.dart';

import 'src/cng.dart';
import 'src/commoncrypto.dart';
import 'src/openssl.dart';

export 'src/cng.dart' show CngAeadBackend;
export 'src/commoncrypto.dart' show CommonCryptoAeadBackend;
export 'src/openssl.dart' show OpenSslAeadBackend, defaultLibcryptoNames;

/// The OS-provided FFI backend for the current platform, or null (Android,
/// Fuchsia, web-like hosts).
AeadBackend? ffiAeadBackendForPlatform() {
  if (Platform.isMacOS || Platform.isIOS) {
    return const CommonCryptoAeadBackend();
  }
  if (Platform.isWindows) return const CngAeadBackend();
  if (Platform.isLinux) return const OpenSslAeadBackend();
  return null;
}

// AES-256-GCM known answer (NIST GCM test case 16 key/iv/aad, first block).
final _katKey = hexDecode(
  'feffe9928665731c6d6a8f9467308308feffe9928665731c6d6a8f9467308308',
);
final _katNonce = hexDecode('cafebabefacedbaddecaf888');
final _katAad = hexDecode('feedfacedeadbeeffeedfacedeadbeefabaddad2');
final _katPt = hexDecode('d9313225f88406e5a55909c5aff5269a');

/// Throws unless [b] matches the pure-Dart reference on a known answer,
/// round-trips it and rejects a tampered tag.
Future<void> checkAeadKnownAnswer(AeadBackend b) async {
  const dart = DartAeadBackend();
  final want = await dart.aes256GcmEncrypt(_katKey, _katNonce, _katPt, _katAad);
  final got = await b.aes256GcmEncrypt(_katKey, _katNonce, _katPt, _katAad);
  final back = await b.aes256GcmDecrypt(_katKey, _katNonce, want, _katAad);
  if (hexEncode(got) != hexEncode(want) ||
      hexEncode(back) != hexEncode(_katPt)) {
    throw StateError('${b.name}: known-answer mismatch');
  }
  final bad = Uint8List.fromList(want)..[want.length - 1] ^= 1;
  try {
    await b.aes256GcmDecrypt(_katKey, _katNonce, bad, _katAad);
  } on CryptoAuthException {
    return;
  }
  throw StateError('${b.name}: tampered tag accepted');
}

/// Returns the first native backend that works in this process and passes
/// [checkAeadKnownAnswer]: [platformBackend] (e.g. the Android channel one),
/// then [ffiAeadBackendForPlatform]. Otherwise the pure-Dart backend moved
/// off the calling isolate ([IsolateAeadBackend]). [onFallback] receives
/// each rejected candidate's error.
Future<AeadBackend> selectAeadBackend({
  AeadBackend? platformBackend,
  void Function(Object error)? onFallback,
}) async {
  for (final b in [platformBackend, ffiAeadBackendForPlatform()]) {
    if (b == null) continue;
    try {
      await checkAeadKnownAnswer(b);
      return b;
    } on Object catch (e) {
      onFallback?.call(e);
    }
  }
  return const IsolateAeadBackend(DartAeadBackend());
}
