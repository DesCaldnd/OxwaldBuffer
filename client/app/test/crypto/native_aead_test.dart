import 'dart:convert';
import 'dart:io';

import 'package:buffer_core/crypto.dart';
import 'package:buffer_native_crypto/buffer_native_crypto.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _vectors(String name) => jsonDecode(
        File('${Directory.current.path}/../../testvectors/$name')
            .readAsStringSync())
    as Map<String, dynamic>;

void main() {
  final native = ffiAeadBackendForPlatform();

  test('native AES-GCM backend loads in the Flutter host', () async {
    final errors = <Object>[];
    final b = await selectAeadBackend(onFallback: errors.add);
    expect(errors, isEmpty);
    expect(b.name, native!.name);
  }, skip: native == null ? 'no FFI AES-GCM backend on this host' : false);

  for (final b in <AeadBackend>[
    ?native,
    const IsolateAeadBackend(DartAeadBackend()),
  ]) {
    test('${b.name} passes all AEAD vectors', () async {
      final failures = await aeadConformanceFailures(b,
          clipVectors: _vectors('clip.json'),
          fileVectors: _vectors('file.json'),
          envelopeVectors: _vectors('envelope.json'));
      expect(failures, isEmpty);
    });
  }
}
