import 'dart:io';

import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Keychain / DPAPI / Keystore / libsecret via flutter_secure_storage.
class FlutterSecureStore implements SecureStore {
  FlutterSecureStore()
      : _s = const FlutterSecureStorage(
          mOptions: MacOsOptions(useDataProtectionKeyChain: false),
        );
  final FlutterSecureStorage _s;

  @override
  Future<String?> read(String key) => _s.read(key: key);
  @override
  Future<void> write(String key, String value) => _s.write(key: key, value: value);
  @override
  Future<void> delete(String key) => _s.delete(key: key);
  @override
  Future<Map<String, String>> readAll() => _s.readAll();
}

/// Namespace list + app settings in shared_preferences.
class PrefsKvStore implements KvStore {
  PrefsKvStore(this._p);
  final SharedPreferences _p;

  static Future<PrefsKvStore> open() async =>
      PrefsKvStore(await SharedPreferences.getInstance());

  @override
  Future<String?> read(String key) async => _p.getString(key);
  @override
  Future<void> write(String key, String value) => _p.setString(key, value);
  @override
  Future<void> delete(String key) => _p.remove(key);
  @override
  Future<Map<String, String>> readAll() async => {
        for (final k in _p.getKeys())
          if (_p.get(k) is String) k: _p.getString(k)!,
      };
}

/// File name of the offline cache in the application support directory.
const localCacheFileName = 'cache.sqlite3';

/// Offline cache (history, devices, files feed; rows encrypted per
/// namespace, see `NamespaceCache`) in SQLite under the application support
/// directory (inside the sandbox container on macOS). Falls back to memory
/// if the database cannot be opened: the app then works as before, loading
/// everything from the server.
Future<LocalCache> openLocalCache(
    {Future<Directory> Function() directory = getApplicationSupportDirectory}) async {
  try {
    final dir = await directory();
    await dir.create(recursive: true);
    return SqliteLocalCache.open('${dir.path}/$localCacheFileName');
  } on Object catch (e) {
    debugPrint('local cache unavailable: $e');
    return InMemoryLocalCache();
  }
}
