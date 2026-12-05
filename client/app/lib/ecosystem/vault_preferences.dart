import 'dart:convert';

import 'package:grpc/grpc.dart';
import 'package:oxwald_auth/oxwald_auth.dart' show SecureStorage;
import 'package:oxwald_vault/oxwald_vault.dart';

import 'buffer_identity.dart';

/// A separate E2E key held in platform secure storage. Clipboard data and
/// device-specific paths stay outside the account preferences slot.
class VaultPreferences {
  VaultPreferences(this._storage, this._channel, this._accessToken);

  static const _slot = 'buffer.preferences.v1';
  final SecureStorage _storage;
  final ClientChannel _channel;
  final Future<String> Function(bool) _accessToken;
  OxwaldVaultClient? _active;
  int _generation = 0;

  static Future<String> newRecoveryKey() async => base64UrlEncode(
    await VaultKeyManager().generateMasterKey().extractBytes(),
  ).replaceAll('=', '');

  Future<({bool files, bool clips})?> restore(String userId) async {
    final generation = _generation;
    final key = await _storage.read('vault.$userId');
    if (key == null) return null;
    final vault = _client(key);
    final preferences = await _read(vault);
    if (generation != _generation) return null;
    _active = vault;
    return preferences;
  }

  Future<({bool files, bool clips})> connect(
    String userId,
    String recovery, {
    required bool files,
    required bool clips,
  }) async {
    final generation = _generation;
    final key = recovery.trim();
    final vault = _client(key);
    var preferences = await _read(vault);
    if (preferences == null) {
      try {
        await vault.putJson(_slot, {
          'files': files,
          'clips': clips,
        }, expectedVersion: 0);
        preferences = (files: files, clips: clips);
      } on VaultVersionConflictException {
        preferences = await _read(vault);
      }
    }
    if (preferences == null) throw StateError('Vault preferences unavailable');
    await _storage.write('vault.$userId', key);
    if (generation == _generation) _active = vault;
    return preferences;
  }

  Future<void> save({required bool files, required bool clips}) async {
    final vault = _active;
    if (vault == null) return;
    await vault.updateWithRetry(
      _slot,
      (data) => {...?data, 'files': files, 'clips': clips},
    );
  }

  void close() {
    _generation++;
    _active = null;
  }

  OxwaldVaultClient _client(String encoded) {
    if (!RegExp(r'^[a-zA-Z0-9_-]{43}$').hasMatch(encoded)) {
      throw const FormatException('Invalid Vault recovery key');
    }
    final bytes = base64Url.decode('$encoded=');
    if (base64UrlEncode(bytes).replaceAll('=', '') != encoded) {
      throw const FormatException('Invalid Vault recovery key');
    }
    return OxwaldVaultClient(
      appId: bufferAppId,
      masterKey: SecretKey(bytes),
      kdfSalt: VaultKeyManager().generateSalt(),
      transport: GrpcVaultTransport(
        VaultServiceClient(_channel),
        callOptionsProvider: () => CallOptions(
          timeout: const Duration(seconds: 10),
          providers: [
            (metadata, _) async {
              metadata['authorization'] = 'Bearer ${await _accessToken(false)}';
            },
          ],
        ),
      ),
    );
  }

  Future<({bool files, bool clips})?> _read(OxwaldVaultClient vault) async {
    try {
      final result = await vault.getJson(_slot);
      final files = result.data['files'];
      final clips = result.data['clips'];
      if (files is! bool || clips is! bool) {
        throw const FormatException('Invalid Vault preferences');
      }
      return (files: files, clips: clips);
    } on VaultNotFoundException {
      return null;
    }
  }
}
