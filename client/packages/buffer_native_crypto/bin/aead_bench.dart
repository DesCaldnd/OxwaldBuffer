/// AES-256-GCM microbenchmark on 1 MiB chunks for every AEAD backend.
///
/// AOT: `dart build cli -t bin/aead_bench.dart && build/cli/*/bundle/bin/aead_bench`
/// (or `dart run bin/aead_bench.dart` for JIT). Optional arg: MiB per run.
library;

import 'package:buffer_core/crypto.dart';
import 'package:buffer_native_crypto/buffer_native_crypto.dart';

Future<void> main(List<String> args) async {
  final mib = args.isEmpty ? 32 : int.parse(args.first);
  final key = randomBytes(32), nonce = randomBytes(12), aad = randomBytes(60);
  final chunk = randomBytes(1 << 20);
  final backends = <AeadBackend>[
    const DartAeadBackend(),
    const IsolateAeadBackend(DartAeadBackend()),
    ?ffiAeadBackendForPlatform(),
    if (ffiAeadBackendForPlatform() case final n?) IsolateAeadBackend(n),
  ];
  print('AES-256-GCM, 1 MiB chunks, $mib MiB per direction');
  for (final b in backends) {
    final n = b.name.startsWith('dart') ? (mib < 16 ? mib : 16) : mib * 8;
    final ct = await b.aes256GcmEncrypt(key, nonce, chunk, aad); // warm-up
    await b.aes256GcmDecrypt(key, nonce, ct, aad);
    final sw = Stopwatch()..start();
    for (var i = 0; i < n; i++) {
      await b.aes256GcmEncrypt(key, nonce, chunk, aad);
    }
    final enc = n / (sw.elapsedMicroseconds / 1e6);
    sw.reset();
    for (var i = 0; i < n; i++) {
      await b.aes256GcmDecrypt(key, nonce, ct, aad);
    }
    final dec = n / (sw.elapsedMicroseconds / 1e6);
    print(
      '${b.name.padRight(18)} encrypt ${enc.toStringAsFixed(1).padLeft(8)} '
      'MiB/s   decrypt ${dec.toStringAsFixed(1).padLeft(8)} MiB/s',
    );
  }
}
