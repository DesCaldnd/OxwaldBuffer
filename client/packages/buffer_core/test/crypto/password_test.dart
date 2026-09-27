import 'package:buffer_core/src/crypto/bytes.dart';
import 'package:buffer_core/src/crypto/password.dart';
import 'package:test/test.dart';

import '../support/vectors.dart';

void main() {
  final pw = loadVectors('password.json');
  final parse = loadVectors('password_hash_parse.json');
  const hasher = DartArgon2idHasher();

  group('password.json', () {
    for (final v in (pw['vectors'] as List).cast<Map<String, dynamic>>()) {
      final a = v['argon2'] as Map<String, dynamic>;
      final params = Argon2idParams(
          memoryKib: a['memory_kib'] as int,
          iterations: a['iterations'] as int,
          parallelism: a['parallelism'] as int);
      test(v['name'], () async {
        final pwBytes = normalizePassword(v['password'] as String);
        expect(hexEncode(pwBytes), v['password_nfc_utf8_hex']);
        final salt = hx(v['salt_hex'] as String);
        final secrets = await derivePasswordSecrets(
            password: v['password'] as String,
            salt: salt,
            params: params,
            hasher: hasher);
        expect(hexEncode(secrets.master), v['master_hex']);
        expect(hexEncode(secrets.authSecret), v['auth_secret_hex']);
        expect(hexEncode(secrets.proofKey), v['proof_key_hex']);
        expect(hexEncode(await verifierFor(secrets.authSecret)),
            v['verifier_hex']);
        final ph = PasswordHash(
            params: params,
            salt: salt,
            verifier: await verifierFor(secrets.authSecret));
        expect(ph.format(), v['password_hash']);
        expect(hexEncode(await passwordVersion(ph.format())), v['pwv_hex']);
      }, tags: v['slow'] == true ? ['slow'] : null);
    }
  });

  group('password_hash_parse.json', () {
    for (final v in (parse['valid'] as List).cast<Map<String, dynamic>>()) {
      test('valid ${v['name']}', () async {
        final ph = PasswordHash.parse(v['input'] as String);
        final a = v['argon2'] as Map<String, dynamic>;
        expect(ph.params.memoryKib, a['memory_kib']);
        expect(ph.params.iterations, a['iterations']);
        expect(ph.params.parallelism, a['parallelism']);
        expect(hexEncode(ph.salt), v['salt_hex']);
        expect(hexEncode(ph.verifier), v['verifier_hex']);
        expect(ph.format(), v['input']);
        expect(hexEncode(await passwordVersion(ph.format())), v['pwv_hex']);
      });
    }
    for (final v in (parse['invalid'] as List).cast<Map<String, dynamic>>()) {
      test('invalid ${v['name']}', () {
        expect(() => PasswordHash.parse(v['input'] as String),
            throwsFormatException);
      });
    }
  });

  group('params validation', () {
    test('accepts bounds', () {
      const Argon2idParams(memoryKib: 8, iterations: 1, parallelism: 1)
          .validate();
      const Argon2idParams(memoryKib: 4194304, iterations: 1000, parallelism: 1)
          .validate();
    });
    test('rejects out of range', () {
      for (final p in const [
        Argon2idParams(memoryKib: 7, iterations: 1, parallelism: 1),
        Argon2idParams(memoryKib: 4194305, iterations: 1, parallelism: 1),
        Argon2idParams(memoryKib: 64, iterations: 0, parallelism: 1),
        Argon2idParams(memoryKib: 64, iterations: 1001, parallelism: 1),
        Argon2idParams(memoryKib: 64, iterations: 1, parallelism: 2),
      ]) {
        expect(p.validate, throwsA(isA<UnsupportedParamsException>()),
            reason: '$p');
      }
    });
    test('derive refuses bad params and empty password', () async {
      await expectLater(
          derivePasswordSecrets(
              password: 'x',
              salt: List.filled(16, 0),
              params: const Argon2idParams(
                  memoryKib: 64, iterations: 1, parallelism: 2),
              hasher: hasher),
          throwsA(isA<UnsupportedParamsException>()));
      expect(() => normalizePassword(''), throwsArgumentError);
    });
    test('equality and toString', () {
      const a = Argon2idParams(memoryKib: 64, iterations: 1, parallelism: 1);
      expect(a, const Argon2idParams(memoryKib: 64, iterations: 1, parallelism: 1));
      expect(a.hashCode,
          const Argon2idParams(memoryKib: 64, iterations: 1, parallelism: 1).hashCode);
      expect(a.toString(), contains('m=64'));
      expect(Argon2idParams.defaults.memoryKib, 65536);
      expect(UnsupportedParamsException('x').toString(), contains('x'));
    });
  });
}
