import 'package:buffer_core/src/crypto/fingerprint.dart';
import 'package:test/test.dart';

import '../support/vectors.dart';

void main() {
  final d = loadVectors('fingerprint.json');
  for (final v in (d['device'] as List).cast<Map<String, dynamic>>()) {
    test('device ${v['fingerprint']}', () async {
      expect(await deviceFingerprint(hx(v['public_key_hex'] as String)),
          v['fingerprint']);
    });
  }
  for (final v in (d['certificate'] as List).cast<Map<String, dynamic>>()) {
    test('certificate ${v['sha256_hex']}', () async {
      final sha = await certificateSha256(hx(v['der_hex'] as String));
      expect(toHex(sha), v['sha256_hex']);
      expect(formatCertFingerprint(sha), v['display']);
      expect(formatCertFingerprintLines(sha).length, 4);
      expect(formatCertFingerprintLines(sha).join(' '), v['display']);
    });
  }
  test('base32 no padding', () {
    expect(base32NoPad([0xff]), '74');
    expect(base32NoPad('foobar'.codeUnits), 'MZXW6YTBOI');
  });
  test('cert fingerprint requires 32 bytes', () {
    expect(() => formatCertFingerprint([1]), throwsArgumentError);
  });
}
