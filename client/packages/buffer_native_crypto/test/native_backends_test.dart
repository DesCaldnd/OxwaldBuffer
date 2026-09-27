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

Future<List<String>> _conformance(AeadBackend b) => aeadConformanceFailures(
  b,
  clipVectors: _vectors('clip.json'),
  fileVectors: _vectors('file.json'),
  envelopeVectors: _vectors('envelope.json'),
);

// Homebrew OpenSSL, to exercise the Linux backend on a Mac too.
const _brewLibcrypto = [
  '/opt/homebrew/opt/openssl@3/lib/libcrypto.3.dylib',
  '/usr/local/opt/openssl@3/lib/libcrypto.3.dylib',
];

void main() {
  final native = ffiAeadBackendForPlatform();

  test(
    'selectAeadBackend picks the OS backend',
    () async {
      final errors = <Object>[];
      final b = await selectAeadBackend(onFallback: errors.add);
      expect(errors, isEmpty);
      expect(b.name, native!.name);
    },
    skip: native == null ? 'no FFI backend on this OS' : false,
  );

  final backends = <AeadBackend>[
    ?native,
    if (native != null) IsolateAeadBackend(native, minBytes: 0),
    if (Platform.isMacOS && _brewLibcrypto.any((p) => File(p).existsSync()))
      const OpenSslAeadBackend(libraries: _brewLibcrypto),
  ];
  for (final b in backends) {
    test('${b.name} passes all AEAD vectors', () async {
      expect(await _conformance(b), isEmpty);
    });
  }

  test('a broken backend falls back to pure Dart off-isolate', () async {
    final errors = <Object>[];
    final b = await selectAeadBackend(
      platformBackend: const OpenSslAeadBackend(libraries: ['nope.so']),
      onFallback: errors.add,
    );
    expect(errors, isNotEmpty);
    if (native == null) expect(b, isA<IsolateAeadBackend>());
  });
}
