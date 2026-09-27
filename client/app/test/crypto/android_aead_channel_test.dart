import 'dart:convert';
import 'dart:io';

import 'package:buffer_app/platform/android_aead.dart';
import 'package:buffer_core/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _vectors(String name) => jsonDecode(
        File('${Directory.current.path}/../../testvectors/$name')
            .readAsStringSync())
    as Map<String, dynamic>;

// Dart glue of the Android backend against a fake `app.buffer/aead` that
// behaves like MainActivity.onAead (javax.crypto): result bytes, or error
// code "auth" on a bad tag.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const dart = DartAeadBackend();

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('app.buffer/aead'),
            (call) async {
      final a = (call.arguments as Map).cast<String, Object?>();
      final key = a['key']! as Uint8List, nonce = a['nonce']! as Uint8List;
      final data = a['data']! as Uint8List, aad = a['aad']! as Uint8List;
      if (call.method == 'seal') {
        return dart.aes256GcmEncrypt(key, nonce, data, aad);
      }
      try {
        return await dart.aes256GcmDecrypt(key, nonce, data, aad);
      } on CryptoAuthException {
        throw PlatformException(code: 'auth');
      }
    });
  });

  test('javax.crypto channel backend passes all AEAD vectors', () async {
    final failures = await aeadConformanceFailures(const AndroidAeadBackend(),
        clipVectors: _vectors('clip.json'),
        fileVectors: _vectors('file.json'),
        envelopeVectors: _vectors('envelope.json'));
    expect(failures, isEmpty);
  });
}
