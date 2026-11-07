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

/// Password salt + Argon2id params pinned at the last successful login.
class StoredLoginParams {
  StoredLoginParams({
    required this.salt,
    required this.memoryKib,
    required this.iterations,
    required this.parallelism,
  });
  final Uint8List salt;
  final int memoryKib;
  final int iterations;
  final int parallelism;
}

/// Typed access to the secrets of one namespace in [SecureStore]
/// (spec §11): proof_key, device key pair, device_id, K_ns per epoch,
/// refresh token, pinned login params. Never the password/master/auth_secret.
/// (The certificate pin lives in `NamespaceConfig.pinnedCertSha256`.)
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

  /// Ed25519 signing seed of this device (contract v1.2, spec §15.1): 32
  /// random bytes generated at the first v1.2 login, kept for the lifetime
  /// of the `device_id` (deleted with the identity).
  Future<Uint8List?> readSigningSeed() => _bytes('signing_seed');
  Future<void> writeSigningSeed(List<int> v) => _putBytes('signing_seed', v);

  /// `contract_revision` of the server at the last login / probe (0 =
  /// pre-v1.2 or unknown).
  Future<int> readContractRevision() async =>
      int.tryParse(await _store.read(_k('contract_revision')) ?? '') ?? 0;
  Future<void> writeContractRevision(int v) =>
      _store.write(_k('contract_revision'), '$v');

  /// Sticky: this namespace's server has reported `contract_revision >= 2`
  /// at least once. A later lower revision is a suspicious downgrade
  /// (signature trailers keep being requested, spec §15.4). Survives
  /// [wipeDeviceState].
  Future<bool> readV12Seen() async => await _store.read(_k('v12_seen')) == '1';
  Future<void> writeV12Seen() => _store.write(_k('v12_seen'), '1');

  /// Devices seen with a signing key whose proof verified (spec §15.4),
  /// with the time they were first seen (unix ms). Their unsigned content
  /// created after that is not trusted automatically. Survives
  /// [wipeDeviceState].
  Future<Map<String, int>> readSigners() async {
    final raw = await _store.read(_k('signers'));
    if (raw == null) return {};
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      return {
        for (final e in m.entries)
          if (e.value is int) e.key: e.value as int
      };
    } on Object {
      return {};
    }
  }

  Future<void> writeSigners(Map<String, int> v) =>
      _store.write(_k('signers'), jsonEncode(v));

  /// Serialized `NamespaceOptions` (contract v1.2) from the last Login /
  /// Welcome / NamespaceSettingsChanged.
  Future<Uint8List?> readOptions() => _bytes('options');
  Future<void> writeOptions(List<int> v) => _putBytes('options', v);

  /// Highest `min_live_epoch` seen (contract v1.2; never decreases).
  Future<int> readMinLiveEpoch() async =>
      int.tryParse(await _store.read(_k('min_live_epoch')) ?? '') ?? 0;
  Future<void> writeMinLiveEpoch(int v) =>
      _store.write(_k('min_live_epoch'), '$v');

  /// Salt and Argon2id params of the last successful login (pinned: a
  /// later change needs the user's consent, see `AuthManager.login`).
  Future<StoredLoginParams?> readLoginParams() async {
    final v = await _store.read(_k('login_params'));
    if (v == null) return null;
    try {
      final m = jsonDecode(v) as Map<String, dynamic>;
      return StoredLoginParams(
        salt: base64.decode(m['salt'] as String),
        memoryKib: m['m'] as int,
        iterations: m['t'] as int,
        parallelism: m['p'] as int,
      );
    } on Object {
      return null;
    }
  }

  Future<void> writeLoginParams(StoredLoginParams p) => _store.write(
      _k('login_params'),
      jsonEncode({
        'salt': base64.encode(p.salt),
        'm': p.memoryKib,
        't': p.iterations,
        'p': p.parallelism,
      }));

  /// AES-256 key of the local offline cache of this namespace (history,
  /// devices, files feed; see `NamespaceCache`). Random, device-local;
  /// deleting it makes cached rows unreadable.
  Future<Uint8List?> readCacheKey() => _bytes('cache_key');
  Future<void> writeCacheKey(List<int> v) => _putBytes('cache_key', v);
  Future<void> deleteCacheKey() => _store.delete(_k('cache_key'));

  /// Every field this class stores, for [wipe]. A field dropped from the
  /// class stays here so that a wipe still removes what older versions
  /// wrote.
  static const _fields = [
    'proof_key',
    'device_id',
    'device_priv',
    'device_pub',
    'refresh',
    'epoch_keys',
    'limits',
    'signing_seed',
    'contract_revision',
    'v12_seen',
    'signers',
    'options',
    'min_live_epoch',
    'login_params',
    'cache_key',
  ];

  /// Removes every secret of this namespace.
  ///
  /// Deletes [_fields] one by one instead of enumerating the store: on
  /// macOS `readAll` asks the Keychain for the attributes *and* the data of
  /// several items at once, which the legacy keychain (selected in the app
  /// via `MacOsOptions(useDataProtectionKeyChain: false)`) rejects with
  /// `errSecParam (-50)`. That failure used to leave the namespace
  /// undeletable and, since `BufferClient` wipes on a failed login, hid the
  /// server's real reason for refusing it.
  Future<void> wipe() async {
    for (final f in _fields) {
      await _store.delete(_k(f));
    }
    // Best effort on top: a store that can enumerate itself also loses keys
    // this version does not know about. Must not fail the wipe (see above).
    try {
      final all = await _store.readAll();
      for (final k in all.keys) {
        if (k.startsWith(_prefix)) await _store.delete(k);
      }
    } on Object {
      // The known fields are already gone.
    }
  }

  /// Wipes everything except the proof key and the login params
  /// (device revoked: a fresh identity is needed, the password is not).
  Future<void> wipeDeviceState() async {
    await deleteIdentity();
    await deleteRefreshToken();
    await _store.delete(_k('epoch_keys'));
    // The signing key belongs to the (revoked) identity (spec §15.1).
    await _store.delete(_k('signing_seed'));
    await _store.delete(_k('min_live_epoch'));
    // Cached history/devices/files of the revoked identity.
    await deleteCacheKey();
  }
}
