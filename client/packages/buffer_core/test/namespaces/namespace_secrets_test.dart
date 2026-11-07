import 'dart:typed_data';

import 'package:buffer_core/src/storage/namespace_secrets.dart';
import 'package:buffer_core/src/storage/stores.dart';
import 'package:test/test.dart';

void main() {
  late InMemorySecureStore store;
  late NamespaceSecrets s;
  setUp(() {
    store = InMemorySecureStore();
    s = NamespaceSecrets(store, 'a');
  });

  test('empty store returns nulls', () async {
    expect(await s.readProofKey(), isNull);
    expect(await s.readIdentity(), isNull);
    expect(await s.readRefreshToken(), isNull);
    expect(await s.readEpochKeys(), isEmpty);
    expect(await s.readLoginParams(), isNull);
  });

  test('round trips and wipe only touches own prefix', () async {
    final other = NamespaceSecrets(store, 'b');
    await other.writeProofKey([9]);
    await s.writeProofKey([1, 2]);
    await s.writeIdentity(DeviceIdentity(
        deviceId: 'd', privateKey: Uint8List(32), publicKey: Uint8List(32)));
    await s.writeRefreshToken(
        StoredRefreshToken('t', DateTime.utc(2030)));
    await s.writeEpochKeys({1: List.filled(32, 1), 2: List.filled(32, 2)});
    await s.writeLoginParams(StoredLoginParams(
        salt: Uint8List.fromList([7, 8]),
        memoryKib: 19456,
        iterations: 2,
        parallelism: 1));
    expect(await s.readProofKey(), [1, 2]);
    expect((await s.readIdentity())!.deviceId, 'd');
    final rt = await s.readRefreshToken();
    expect(rt!.token, 't');
    expect(rt.expiresAt, DateTime.utc(2030));
    expect((await s.readEpochKeys())[2], List.filled(32, 2));
    final lp = (await s.readLoginParams())!;
    expect(lp.salt, [7, 8]);
    expect([lp.memoryKib, lp.iterations, lp.parallelism], [19456, 2, 1]);

    await s.wipeDeviceState();
    expect(await s.readIdentity(), isNull);
    expect(await s.readRefreshToken(), isNull);
    expect(await s.readEpochKeys(), isEmpty);
    expect(await s.readProofKey(), [1, 2]);
    expect(await s.readLoginParams(), isNotNull);

    await s.writeRefreshToken(StoredRefreshToken('x', null));
    expect((await s.readRefreshToken())!.expiresAt, isNull);
    await s.wipe();
    expect(await s.readProofKey(), isNull);
    expect(await other.readProofKey(), [9]);
    await store.delete('none');
  });

  // The macOS legacy keychain rejects the plugin's readAll (attributes and
  // data of several items in one SecItemCopyMatching) with errSecParam
  // (-50); a wipe built on it left the namespace undeletable and masked
  // login errors. See client/app/README.md.
  group('store that cannot enumerate itself', () {
    late _NoReadAllStore noReadAll;
    setUp(() {
      noReadAll = _NoReadAllStore();
      s = NamespaceSecrets(noReadAll, 'a');
    });

    test('wipe removes every field without readAll', () async {
      final other = NamespaceSecrets(noReadAll, 'b');
      await other.writeProofKey([9]);
      await _writeEveryField(s);
      expect(noReadAll.data.keys.where((k) => k.startsWith('buffer.ns.a.')),
          isNotEmpty);

      await s.wipe();

      // Guards NamespaceSecrets._fields: a new field that _writeEveryField
      // stores but _fields does not list is left behind here.
      expect(noReadAll.data.keys.where((k) => k.startsWith('buffer.ns.a.')),
          isEmpty,
          reason: 'add the new field to NamespaceSecrets._fields');
      expect(noReadAll.data, contains('buffer.ns.b.proof_key'));
    });

    test('wipeDeviceState keeps the password material', () async {
      await _writeEveryField(s);
      await s.wipeDeviceState();
      expect(await s.readIdentity(), isNull);
      expect(await s.readRefreshToken(), isNull);
      expect(await s.readProofKey(), isNotNull);
      expect(await s.readLoginParams(), isNotNull);
    });
  });
}

/// Writes one value through every writer of [NamespaceSecrets].
Future<void> _writeEveryField(NamespaceSecrets s) async {
  await s.writeProofKey([1, 2]);
  await s.writeIdentity(DeviceIdentity(
      deviceId: 'd', privateKey: Uint8List(32), publicKey: Uint8List(32)));
  await s.writeRefreshToken(StoredRefreshToken('t', DateTime.utc(2030)));
  await s.writeEpochKeys({1: List.filled(32, 1)});
  await s.writeLimits([3]);
  await s.writeSigningSeed(List.filled(32, 4));
  await s.writeContractRevision(2);
  await s.writeV12Seen();
  await s.writeSigners({'d2': 5});
  await s.writeOptions([6]);
  await s.writeMinLiveEpoch(7);
  await s.writeLoginParams(StoredLoginParams(
      salt: Uint8List.fromList([7, 8]),
      memoryKib: 19456,
      iterations: 2,
      parallelism: 1));
  await s.writeCacheKey(List.filled(32, 8));
}

/// Mimics the macOS legacy keychain: single-item access works, enumerating
/// the store fails.
class _NoReadAllStore implements SecureStore {
  final Map<String, String> data = {};

  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async => data[key] = value;
  @override
  Future<void> delete(String key) async => data.remove(key);
  @override
  Future<Map<String, String>> readAll() async =>
      throw StateError('unexpected security result code -50');
}
