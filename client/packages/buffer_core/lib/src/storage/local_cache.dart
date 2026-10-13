import 'dart:typed_data';

/// Tables of the local cache. Every row belongs to one namespace (local
/// namespace id) and holds an opaque blob — already encrypted by
/// `NamespaceCache`; the store never sees plaintext.
enum CacheTable {
  /// History clips (metadata + decrypted payload when small enough).
  clips,

  /// Device list (`DeviceInfo`).
  devices,

  /// Files feed (`FileInfo`; names are re-decrypted with K_ns on load).
  files,

  /// Per-namespace singletons (epoch info, files quota).
  meta,
}

/// Persistent store of the offline cache (history, devices, files feed),
/// so the app shows everything at once and offline instead of reloading
/// it from the server on every start.
///
/// Implementations: [InMemoryLocalCache] (tests, default) and
/// `SqliteLocalCache` (apps).
abstract interface class LocalCache {
  /// Every row of [table] for [namespaceId]: id → blob.
  Future<Map<String, Uint8List>> read(String namespaceId, CacheTable table);

  /// Atomically applies a change to [table] of [namespaceId]: with
  /// [replace] every existing row is dropped first; then [delete] ids are
  /// removed and [put] rows inserted/replaced.
  Future<void> write(
    String namespaceId,
    CacheTable table, {
    Map<String, Uint8List> put = const {},
    Iterable<String> delete = const [],
    bool replace = false,
  });

  /// Drops every row of [namespaceId] (all tables).
  Future<void> wipe(String namespaceId);

  Future<void> close();
}

/// [LocalCache] in memory (nothing survives the process).
class InMemoryLocalCache implements LocalCache {
  /// namespace → table → id → blob (exposed for tests).
  final rows = <String, Map<CacheTable, Map<String, Uint8List>>>{};

  @override
  Future<Map<String, Uint8List>> read(
          String namespaceId, CacheTable table) async =>
      Map.of(rows[namespaceId]?[table] ?? const {});

  @override
  Future<void> write(
    String namespaceId,
    CacheTable table, {
    Map<String, Uint8List> put = const {},
    Iterable<String> delete = const [],
    bool replace = false,
  }) async {
    final t = (rows[namespaceId] ??= {})[table] ??= {};
    if (replace) t.clear();
    for (final id in delete) {
      t.remove(id);
    }
    t.addAll(put);
  }

  @override
  Future<void> wipe(String namespaceId) async => rows.remove(namespaceId);

  @override
  Future<void> close() async {}
}
