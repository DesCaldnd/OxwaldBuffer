import 'dart:convert';
import 'dart:typed_data';

import 'stores.dart';

/// Device identity for one namespace (spec §6.1).
class DeviceIdentity {
  DeviceIdentity({
    required this.deviceId,
    required this.privateKey,
    required this.publicKey,
  });
  final String deviceId;
  final Uint8List privateKey;
  final Uint8List publicKey;
}

/// Refresh token with expiry.
class StoredRefreshToken {
  StoredRefreshToken(this.token, this.expiresAt);
  final String token;
  final DateTime? expiresAt;
}

/// Typed access to the secrets of one namespace in [SecureStore]
/// (spec §11): proof_key, device key pair, device_id, K_ns per epoch,
/// refresh token, pinned certificate. Never the password/master/auth_secret.
class NamespaceSecrets {
  NamespaceSecrets(this._store, this.namespaceId);

  final SecureStore _store;
  final String namespaceId;

  String get _prefix => 'buffer.ns.$namespaceId.';
  String _k(String f) => '$_prefix$f';

  Future<Uint8List?> _bytes(String f) async {
    final v = await _store.read(_k(f));
    return v == null ? null : base64.decode(v);
  }

  Future<void> _putBytes(String f, List<int> v) =>
      _store.write(_k(f), base64.encode(v));

  Future<Uint8List?> readProofKey() => _bytes('proof_key');
  Future<void> writeProofKey(List<int> v) => _putBytes('proof_key', v);

  Future<DeviceIdentity?> readIdentity() async {
    final id = await _store.read(_k('device_id'));
    final priv = await _bytes('device_priv');
    final pub = await _bytes('device_pub');
    if (id == null || priv == null || pub == null) return null;
    return DeviceIdentity(deviceId: id, privateKey: priv, publicKey: pub);
  }

  Future<void> writeIdentity(DeviceIdentity d) async {
    await _store.write(_k('device_id'), d.deviceId);
    await _putBytes('device_priv', d.privateKey);
    await _putBytes('device_pub', d.publicKey);
  }

  Future<void> deleteIdentity() async {
    await _store.delete(_k('device_id'));
    await _store.delete(_k('device_priv'));
    await _store.delete(_k('device_pub'));
  }

  Future<StoredRefreshToken?> readRefreshToken() async {
    final v = await _store.read(_k('refresh'));
    if (v == null) return null;
    final m = jsonDecode(v) as Map<String, dynamic>;
    final exp = m['exp'] as int?;
    return StoredRefreshToken(m['token'] as String,
        exp == null ? null : DateTime.fromMillisecondsSinceEpoch(exp, isUtc: true));
  }

  Future<void> writeRefreshToken(StoredRefreshToken t) => _store.write(
      _k('refresh'),
      jsonEncode({
        'token': t.token,
        'exp': t.expiresAt?.millisecondsSinceEpoch,
      }));

  Future<void> deleteRefreshToken() => _store.delete(_k('refresh'));

  /// K_ns by epoch.
  Future<Map<int, Uint8List>> readEpochKeys() async {
    final v = await _store.read(_k('epoch_keys'));
    if (v == null) return {};
    final m = jsonDecode(v) as Map<String, dynamic>;
    return {
      for (final e in m.entries) int.parse(e.key): base64.decode(e.value as String)
    };
  }

  Future<void> writeEpochKeys(Map<int, List<int>> keys) => _store.write(
      _k('epoch_keys'),
      jsonEncode({for (final e in keys.entries) '${e.key}': base64.encode(e.value)}));

  /// Server limits from the last login (restored sessions have no
  /// LoginResponse; files need `max_file_bytes` / quota before upload).
  Future<Uint8List?> readLimits() => _bytes('limits');
  Future<void> writeLimits(List<int> v) => _putBytes('limits', v);

  Future<String?> readCertPin() => _store.read(_k('cert_pin'));
  Future<void> writeCertPin(String hex) => _store.write(_k('cert_pin'), hex);

  /// Removes every secret of this namespace.
  Future<void> wipe() async {
    final all = await _store.readAll();
    for (final k in all.keys) {
      if (k.startsWith(_prefix)) await _store.delete(k);
    }
  }

  /// Wipes everything except the proof key and the certificate pin
  /// (device revoked: a fresh identity is needed, the password is not).
  Future<void> wipeDeviceState() async {
    await deleteIdentity();
    await deleteRefreshToken();
    await _store.delete(_k('epoch_keys'));
  }
}
