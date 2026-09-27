/// Storage abstractions; the app provides platform implementations
/// (flutter_secure_storage, shared_preferences / drift).
library;

/// String key/value store.
abstract interface class KeyValueStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
  Future<Map<String, String>> readAll();
}

/// Secure storage (Keychain / DPAPI / Keystore / libsecret).
abstract interface class SecureStore implements KeyValueStore {}

/// Plain (non-secret) persistent storage.
abstract interface class KvStore implements KeyValueStore {}

class _MemoryStore implements KeyValueStore {
  final Map<String, String> data = {};
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async => data[key] = value;
  @override
  Future<void> delete(String key) async => data.remove(key);
  @override
  Future<Map<String, String>> readAll() async => Map.of(data);
}

class InMemorySecureStore extends _MemoryStore implements SecureStore {}

class InMemoryKvStore extends _MemoryStore implements KvStore {}
