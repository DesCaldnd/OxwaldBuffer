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
    expect(await s.readCertPin(), isNull);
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
    await s.writeCertPin('ab');
    expect(await s.readProofKey(), [1, 2]);
    expect((await s.readIdentity())!.deviceId, 'd');
    final rt = await s.readRefreshToken();
    expect(rt!.token, 't');
    expect(rt.expiresAt, DateTime.utc(2030));
    expect((await s.readEpochKeys())[2], List.filled(32, 2));
    expect(await s.readCertPin(), 'ab');

    await s.wipeDeviceState();
    expect(await s.readIdentity(), isNull);
    expect(await s.readRefreshToken(), isNull);
    expect(await s.readEpochKeys(), isEmpty);
    expect(await s.readProofKey(), [1, 2]);

    await s.writeRefreshToken(StoredRefreshToken('x', null));
    expect((await s.readRefreshToken())!.expiresAt, isNull);
    await s.wipe();
    expect(await s.readProofKey(), isNull);
    expect(await other.readProofKey(), [9]);
    await store.delete('none');
  });
}
