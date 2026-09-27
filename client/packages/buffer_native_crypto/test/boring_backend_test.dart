import 'dart:convert';
import 'dart:io';

import 'package:buffer_core/crypto.dart';
import 'package:buffer_native_crypto/buffer_native_crypto.dart';
import 'package:test/test.dart';

Map<String, dynamic> _vectors(String name) =>
    jsonDecode(
          File(
            '${Directory.current.path}/../../../testvectors/$name',
          ).readAsStringSync(),
        )
        as Map<String, dynamic>;

void main() {
  test('selectAeadBackend picks boringssl', () async {
    Object? err;
    final b = await selectAeadBackend(onFallback: (e) => err = e);
    expect(err, isNull);
    expect(b, isA<BoringAeadBackend>());
  });

  for (final b in <AeadBackend>[
    const BoringAeadBackend(),
    const IsolateAeadBackend(BoringAeadBackend(), minBytes: 0),
  ]) {
    test('${b.name} passes all AEAD vectors', () async {
      final failures = await aeadConformanceFailures(
        b,
        clipVectors: _vectors('clip.json'),
        fileVectors: _vectors('file.json'),
        envelopeVectors: _vectors('envelope.json'),
      );
      expect(failures, isEmpty);
    });
  }
}
