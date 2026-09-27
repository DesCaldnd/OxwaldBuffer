import 'dart:typed_data';

import 'package:buffer_core/crypto.dart';
import 'package:test/test.dart';

import '../support/vectors.dart';
import 'clip_crypto_test.dart' as clip;
import 'envelope_test.dart' as envelope;
import 'file_crypto_test.dart' as file;
import 'primitives_test.dart' as primitives;

/// Counts calls so the suites can prove all AEAD traffic uses [aeadBackend].
class _Counting implements AeadBackend {
  _Counting(this.inner);
  final AeadBackend inner;
  int calls = 0;
  @override
  String get name => 'counting(${inner.name})';
  @override
  Future<Uint8List> aes256GcmEncrypt(
      Uint8List k, Uint8List n, Uint8List p, Uint8List a) {
    calls++;
    return inner.aes256GcmEncrypt(k, n, p, a);
  }

  @override
  Future<Uint8List> aes256GcmDecrypt(
      Uint8List k, Uint8List n, Uint8List s, Uint8List a) {
    calls++;
    return inner.aes256GcmDecrypt(k, n, s, a);
  }
}

void main() {
  final backends = <AeadBackend>[
    const DartAeadBackend(),
    const IsolateAeadBackend(DartAeadBackend(), minBytes: 0),
  ];
  for (final b in backends) {
    group('backend ${b.name}', () {
      test('conformance vectors', () async {
        final failures = await aeadConformanceFailures(
          b,
          clipVectors: loadVectors('clip.json'),
          fileVectors: loadVectors('file.json'),
          envelopeVectors: loadVectors('envelope.json'),
        );
        expect(failures, isEmpty);
      });

      group('protocol suites', () {
        final counting = _Counting(b);
        late AeadBackend saved;
        setUpAll(() {
          saved = aeadBackend;
          aeadBackend = counting;
        });
        tearDownAll(() {
          aeadBackend = saved;
          expect(counting.calls, greaterThan(0));
        });
        group('clip', clip.main);
        group('file', file.main);
        group('envelope', envelope.main);
        group('primitives', primitives.main);
      });
    });
  }
}
