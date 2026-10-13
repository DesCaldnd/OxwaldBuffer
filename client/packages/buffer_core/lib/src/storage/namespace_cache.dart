import 'dart:convert';
import 'dart:typed_data';

import '../crypto/primitives.dart';
import 'local_cache.dart';
import 'namespace_secrets.dart';

/// Encrypting view of a [LocalCache] for one namespace.
///
/// Every row is sealed with AES-256-GCM (the app's `aeadBackend`) under a
/// random per-namespace cache key kept in the secure store
/// ([NamespaceSecrets.readCacheKey]); the AAD binds the namespace id, the
/// table and the row id, so rows cannot be swapped between clips or
/// namespaces. Nothing readable — clip content, sender names, file
/// metadata — reaches the database file. Wiping the secrets (namespace
/// removed, device revoked) makes leftover rows unreadable; [wipe] also
/// deletes them.
///
/// Blob layout: `0x01 ‖ nonce (12) ‖ ciphertext ‖ tag (16)`.
class NamespaceCache {
  NamespaceCache({required this.store, required this.secrets});

  final LocalCache store;
  final NamespaceSecrets secrets;
  Uint8List? _key;

  String get namespaceId => secrets.namespaceId;

  static const _version = 1;
  static const _nonceBytes = 12;

  Uint8List _aad(CacheTable t, String id) => Uint8List.fromList(
      utf8.encode('buffer.local-cache.v1\u0000$namespaceId\u0000'
          '${t.name}\u0000$id'));

  Future<Uint8List> _ensureKey() async {
    final have = _key ??= await secrets.readCacheKey();
    if (have != null) return have;
    // Rows sealed with a lost key are unreadable: start clean.
    await store.wipe(namespaceId);
    final k = randomBytes(32);
    await secrets.writeCacheKey(k);
    return _key = k;
  }

  Future<Uint8List> _seal(
      Uint8List key, CacheTable t, String id, Uint8List plaintext) async {
    final nonce = randomBytes(_nonceBytes);
    final ct = await aesGcmSeal(key, nonce, plaintext, aad: _aad(t, id));
    return Uint8List(1 + _nonceBytes + ct.length)
      ..[0] = _version
      ..setAll(1, nonce)
      ..setAll(1 + _nonceBytes, ct);
  }

  Future<Uint8List> _open(
      Uint8List key, CacheTable t, String id, Uint8List blob) async {
    if (blob.length < 1 + _nonceBytes + 16 || blob[0] != _version) {
      throw const FormatException('bad cache blob');
    }
    return aesGcmOpen(
        key,
        Uint8List.sublistView(blob, 1, 1 + _nonceBytes),
        Uint8List.sublistView(blob, 1 + _nonceBytes),
        aad: _aad(t, id));
  }

  /// Decrypted rows of [table] (id → plaintext). Rows that fail to open
  /// (other key, tampered, unknown format) are dropped; without a key the
  /// namespace's rows are deleted and nothing is returned.
  Future<Map<String, Uint8List>> read(CacheTable table) async {
    final rows = await store.read(namespaceId, table);
    if (rows.isEmpty) return {};
    final key = _key ??= await secrets.readCacheKey();
    if (key == null) {
      await store.wipe(namespaceId);
      return {};
    }
    final out = <String, Uint8List>{};
    final bad = <String>[];
    for (final e in rows.entries) {
      try {
        out[e.key] = await _open(key, table, e.key, e.value);
      } on Object {
        bad.add(e.key);
      }
    }
    if (bad.isNotEmpty) await store.write(namespaceId, table, delete: bad);
    return out;
  }

  /// Encrypts [put] rows and applies the change (see [LocalCache.write]).
  Future<void> write(
    CacheTable table, {
    Map<String, Uint8List> put = const {},
    Iterable<String> delete = const [],
    bool replace = false,
  }) async {
    final sealed = <String, Uint8List>{};
    if (put.isNotEmpty) {
      final key = await _ensureKey();
      for (final e in put.entries) {
        sealed[e.key] = await _seal(key, table, e.key, e.value);
      }
    }
    if (sealed.isEmpty && delete.isEmpty && !replace) return;
    await store.write(namespaceId, table,
        put: sealed, delete: delete, replace: replace);
  }

  /// Deletes every cached row of the namespace and its cache key.
  Future<void> wipe() async {
    _key = null;
    await store.wipe(namespaceId);
    await secrets.deleteCacheKey();
  }
}
