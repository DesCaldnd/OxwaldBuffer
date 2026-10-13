import 'dart:io';
import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart';

import 'local_cache.dart';

/// One schema step: brings the database from version `index` to
/// `index + 1` (run inside a transaction).
typedef CacheMigration = void Function(Database db);

/// [LocalCache] in a SQLite database (`package:sqlite3`; the native library
/// is bundled by its build hook on every platform).
///
/// Rows are opaque encrypted blobs (see `NamespaceCache`); the schema is
/// versioned with `PRAGMA user_version` and upgraded by [migrations]. A
/// database from a newer app version (unknown schema) or a corrupt file is
/// dropped and recreated — it is only a cache, the server has the data.
///
/// Calls are synchronous FFI on the calling isolate; rows are small (a
/// clip payload is capped by `NamespaceCache.maxPayloadBytes`).
class SqliteLocalCache implements LocalCache {
  SqliteLocalCache._(this._db, this.path);

  /// Opens (creating if needed) the database file at [path].
  factory SqliteLocalCache.open(String path,
      {List<CacheMigration> migrations = SqliteLocalCache.migrations}) {
    Database db;
    try {
      db = _prepare(sqlite3.open(path), migrations);
    } on SqliteException {
      // Corrupt / not a database: start over.
      _deleteFiles(path);
      db = _prepare(sqlite3.open(path), migrations);
    }
    return SqliteLocalCache._(db, path);
  }

  /// A private in-memory database (tests).
  factory SqliteLocalCache.inMemory(
          {List<CacheMigration> migrations = SqliteLocalCache.migrations}) =>
      SqliteLocalCache._(_prepare(sqlite3.openInMemory(), migrations), null);

  /// Wraps an already open database (tests: inspect raw rows, migrations).
  factory SqliteLocalCache.forDatabase(Database db,
          {List<CacheMigration> migrations = SqliteLocalCache.migrations}) =>
      SqliteLocalCache._(_prepare(db, migrations), null);

  final Database _db;

  /// File of the database (null for in-memory).
  final String? path;
  bool _closed = false;

  /// The underlying database (tests).
  Database get database => _db;

  static const _tables = {
    CacheTable.clips: 'clips',
    CacheTable.devices: 'devices',
    CacheTable.files: 'files',
    CacheTable.meta: 'meta',
  };

  /// Schema history; `migrations.length` is the current version.
  static const List<CacheMigration> migrations = [_v1];

  static int get schemaVersion => migrations.length;

  static void _v1(Database db) {
    for (final t in _tables.values) {
      db.execute('CREATE TABLE $t ('
          'ns TEXT NOT NULL, '
          'id TEXT NOT NULL, '
          'data BLOB NOT NULL, '
          'updated_at INTEGER NOT NULL, '
          'PRIMARY KEY (ns, id)) WITHOUT ROWID');
    }
  }

  static Database _prepare(Database db, List<CacheMigration> migrations) {
    try {
      // Deleted content is overwritten (it is ciphertext anyway).
      db.execute('PRAGMA secure_delete = ON');
      db.select('PRAGMA journal_mode = WAL');
      db.execute('PRAGMA synchronous = NORMAL');
      db.execute('PRAGMA busy_timeout = 2000');
      var v = db.userVersion;
      if (v > migrations.length) {
        // Written by a newer app (downgrade): unknown schema, drop it.
        _dropAll(db);
        v = 0;
      }
      for (; v < migrations.length; v++) {
        db.execute('BEGIN IMMEDIATE');
        try {
          migrations[v](db);
          db.userVersion = v + 1;
          db.execute('COMMIT');
        } catch (_) {
          db.execute('ROLLBACK');
          rethrow;
        }
      }
      return db;
    } catch (_) {
      db.close();
      rethrow;
    }
  }

  static void _dropAll(Database db) {
    final names = db.select(
        "SELECT name FROM sqlite_master WHERE type = 'table' "
        "AND name NOT LIKE 'sqlite_%'");
    for (final r in names) {
      db.execute('DROP TABLE IF EXISTS "${r['name']}"');
    }
    db.userVersion = 0;
  }

  static void _deleteFiles(String path) {
    for (final p in [path, '$path-wal', '$path-shm', '$path-journal']) {
      try {
        File(p).deleteSync();
      } on FileSystemException {
        // Missing.
      }
    }
  }

  void _check() {
    if (_closed) throw StateError('cache closed');
  }

  @override
  Future<Map<String, Uint8List>> read(
      String namespaceId, CacheTable table) async {
    _check();
    final rows = _db.select(
        'SELECT id, data FROM ${_tables[table]} WHERE ns = ?', [namespaceId]);
    return {
      for (final r in rows) r['id'] as String: r['data'] as Uint8List,
    };
  }

  @override
  Future<void> write(
    String namespaceId,
    CacheTable table, {
    Map<String, Uint8List> put = const {},
    Iterable<String> delete = const [],
    bool replace = false,
  }) async {
    _check();
    final t = _tables[table];
    final now = DateTime.now().millisecondsSinceEpoch;
    _db.execute('BEGIN IMMEDIATE');
    try {
      if (replace) {
        _db.execute('DELETE FROM $t WHERE ns = ?', [namespaceId]);
      }
      if (delete.isNotEmpty) {
        final del = _db.prepare('DELETE FROM $t WHERE ns = ? AND id = ?');
        try {
          for (final id in delete) {
            del.execute([namespaceId, id]);
          }
        } finally {
          del.close();
        }
      }
      if (put.isNotEmpty) {
        final ins = _db.prepare('INSERT OR REPLACE INTO $t '
            '(ns, id, data, updated_at) VALUES (?, ?, ?, ?)');
        try {
          for (final e in put.entries) {
            ins.execute([namespaceId, e.key, e.value, now]);
          }
        } finally {
          ins.close();
        }
      }
      _db.execute('COMMIT');
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }

  @override
  Future<void> wipe(String namespaceId) async {
    _check();
    _db.execute('BEGIN IMMEDIATE');
    try {
      for (final t in _tables.values) {
        _db.execute('DELETE FROM $t WHERE ns = ?', [namespaceId]);
      }
      _db.execute('COMMIT');
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _db.close();
  }
}
