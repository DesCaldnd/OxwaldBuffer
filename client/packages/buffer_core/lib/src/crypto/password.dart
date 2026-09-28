import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/dart.dart' as cd;
import 'package:cryptography/cryptography.dart' as c;
import 'package:unorm_dart/unorm_dart.dart' as unorm;

import 'primitives.dart';

/// Argon2id cost parameters (spec/crypto.md §3.2).
class Argon2idParams {
  const Argon2idParams({
    required this.memoryKib,
    required this.iterations,
    required this.parallelism,
  });

  static const defaults =
      Argon2idParams(memoryKib: 65536, iterations: 3, parallelism: 1);

  /// Weakest cost a client accepts from a server (OWASP minimum for
  /// Argon2id: 19 MiB, 2 passes). [validate] alone allows far cheaper
  /// params (test vectors); a malicious server must not be able to make
  /// offline guessing of the password cheap by serving them.
  static const serverFloor =
      Argon2idParams(memoryKib: 19456, iterations: 2, parallelism: 1);

  final int memoryKib;
  final int iterations;
  final int parallelism;

  /// Throws [UnsupportedParamsException] when outside the v1 allowed range
  /// (protection against a malicious server forcing huge work).
  void validate() {
    if (memoryKib < 8 || memoryKib > 4194304) {
      throw UnsupportedParamsException('memory_kib $memoryKib out of range');
    }
    if (iterations < 1 || iterations > 1000) {
      throw UnsupportedParamsException('iterations $iterations out of range');
    }
    if (parallelism != 1) {
      throw UnsupportedParamsException('parallelism must be 1');
    }
  }

  /// [validate] plus: memory and iterations at least those of [floor].
  /// Throws [WeakParamsException] below it.
  void validateServerParams([Argon2idParams floor = serverFloor]) {
    validate();
    if (memoryKib < floor.memoryKib || iterations < floor.iterations) {
      throw WeakParamsException(this, floor);
    }
  }

  @override
  bool operator ==(Object other) =>
      other is Argon2idParams &&
      other.memoryKib == memoryKib &&
      other.iterations == iterations &&
      other.parallelism == parallelism;

  @override
  int get hashCode => Object.hash(memoryKib, iterations, parallelism);

  @override
  String toString() => 'Argon2idParams(m=$memoryKib,t=$iterations,p=$parallelism)';
}

class UnsupportedParamsException implements Exception {
  UnsupportedParamsException(this.message);
  final String message;
  @override
  String toString() => 'UnsupportedParamsException: $message';
}

/// The server asks for Argon2id parameters below the client floor
/// ([Argon2idParams.serverFloor]): the login is refused before the password
/// is used.
class WeakParamsException extends UnsupportedParamsException {
  WeakParamsException(this.params, this.floor)
      : super('server Argon2id params $params are weaker than the minimum '
            'm=${floor.memoryKib},t=${floor.iterations}');
  final Argon2idParams params;
  final Argon2idParams floor;
  @override
  String toString() => 'WeakParamsException: $message';
}

/// Computes Argon2id (v0x13, 32-byte output). Injectable so the app can use
/// a faster native implementation.
abstract interface class PasswordHasher {
  Future<Uint8List> argon2id(
      List<int> password, List<int> salt, Argon2idParams params);
}

/// Pure-Dart Argon2id from `package:cryptography`.
class DartArgon2idHasher implements PasswordHasher {
  const DartArgon2idHasher();

  @override
  Future<Uint8List> argon2id(
      List<int> password, List<int> salt, Argon2idParams params) async {
    final algo = cd.DartArgon2id(
      parallelism: params.parallelism,
      memory: params.memoryKib,
      iterations: params.iterations,
      hashLength: 32,
    );
    final key =
        await algo.deriveKey(secretKey: c.SecretKey(password), nonce: salt);
    return Uint8List.fromList(await key.extractBytes());
  }
}

/// `UTF-8(NFC(password))` (spec §3.1). Password must be non-empty.
Uint8List normalizePassword(String password) {
  if (password.isEmpty) {
    throw ArgumentError.value(password, 'password', 'must not be empty');
  }
  return Uint8List.fromList(utf8.encode(unorm.nfc(password)));
}

/// Secrets derived from the namespace password (spec §3–§4).
class PasswordSecrets {
  PasswordSecrets(this.master, this.authSecret, this.proofKey);
  final Uint8List master;
  final Uint8List authSecret;
  final Uint8List proofKey;
}

final _zeroSalt = Uint8List(32);

Future<PasswordSecrets> derivePasswordSecrets({
  required String password,
  required List<int> salt,
  required Argon2idParams params,
  required PasswordHasher hasher,
}) async {
  params.validate();
  final pw = normalizePassword(password);
  final master = await hasher.argon2id(pw, salt, params);
  final auth = await hkdfSha256(
      ikm: master, salt: _zeroSalt, info: utf8.encode('buffer/v1/auth'));
  final proof = await hkdfSha256(
      ikm: master,
      salt: _zeroSalt,
      info: utf8.encode('buffer/v1/device-proof'));
  return PasswordSecrets(master, auth, proof);
}

/// `verifier = SHA256(auth_secret)`.
Future<Uint8List> verifierFor(List<int> authSecret) => sha256(authSecret);

/// `pwv = SHA256(UTF-8(password_hash))[0:8]` (spec §3.4).
Future<Uint8List> passwordVersion(String passwordHash) async =>
    (await sha256(utf8.encode(passwordHash))).sublist(0, 8);

final _phRe = RegExp(
    r'^\$buffer\$v1\$argon2id\$m=([1-9][0-9]*),t=([1-9][0-9]*),p=([1-9][0-9]*)\$([A-Za-z0-9+/]{22})\$([A-Za-z0-9+/]{43})$');

/// `$buffer$v1$argon2id$m=..,t=..,p=..$<salt>$<verifier>` (spec §3.3).
class PasswordHash {
  PasswordHash({
    required this.params,
    required this.salt,
    required this.verifier,
  });

  final Argon2idParams params;
  final Uint8List salt;
  final Uint8List verifier;

  /// Strict parser; throws [FormatException].
  factory PasswordHash.parse(String input) {
    final m = _phRe.firstMatch(input);
    if (m == null) throw FormatException('invalid password_hash', input);
    int num(String s) {
      if (s.length > 10) throw FormatException('number too large', s);
      final v = int.parse(s);
      if (v > 0xffffffff) throw FormatException('number exceeds u32', s);
      return v;
    }

    final params = Argon2idParams(
        memoryKib: num(m[1]!), iterations: num(m[2]!), parallelism: num(m[3]!));
    try {
      params.validate();
    } on UnsupportedParamsException catch (e) {
      throw FormatException(e.message, input);
    }
    final ph = PasswordHash(
        params: params, salt: _b64(m[4]!), verifier: _b64(m[5]!));
    if (ph.format() != input) {
      throw FormatException('non-canonical password_hash', input);
    }
    return ph;
  }

  String format() => '\$buffer\$v1\$argon2id\$m=${params.memoryKib},'
      't=${params.iterations},p=${params.parallelism}'
      '\$${_b64enc(salt)}\$${_b64enc(verifier)}';

  static Uint8List _b64(String s) =>
      base64.decode(s.padRight((s.length + 3) & ~3, '='));

  static String _b64enc(List<int> b) => base64.encode(b).replaceAll('=', '');
}
