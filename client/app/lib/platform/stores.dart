import 'package:buffer_core/buffer_core.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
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
