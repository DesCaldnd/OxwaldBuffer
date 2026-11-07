// The real SecureStore of the app (FlutterSecureStore → Keychain / DPAPI /
// Keystore / libsecret) against the real platform store. app_e2e_test.dart
// injects InMemorySecureStore, so nothing else covers this path.
//
//   flutter test integration_test/keychain_test.dart -d macos
//
// Needs no server. On macOS this is the regression test for
// `errSecParam (-50)`: the legacy keychain refuses `readAll` (see
// README.md), so `NamespaceSecrets.wipe` must not depend on it.
import 'dart:typed_data';

import 'package:buffer_app/platform/stores.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final store = FlutterSecureStore();
  // Own namespace ids: a failed run must not touch real secrets.
  final nsA = 'it-keychain-${DateTime.now().microsecondsSinceEpoch}';
  final nsB = '$nsA-other';

  tearDown(() async {
    await NamespaceSecrets(store, nsA).wipe();
    await NamespaceSecrets(store, nsB).wipe();
  });

  test('single-item write / read / delete', () async {
    final s = NamespaceSecrets(store, nsA);
    await s.writeProofKey(List.filled(32, 3));
    expect(await s.readProofKey(), List.filled(32, 3));
    await s.writeProofKey(List.filled(32, 4));
    expect(await s.readProofKey(), List.filled(32, 4), reason: 'overwritten');
    await s.wipe();
    expect(await s.readProofKey(), isNull);
  });

  test('wipe removes the namespace and keeps the others', () async {
    final a = NamespaceSecrets(store, nsA);
    final b = NamespaceSecrets(store, nsB);
    await b.writeProofKey(List.filled(32, 9));
    await a.writeProofKey(List.filled(32, 1));
    await a.writeIdentity(DeviceIdentity(
        deviceId: 'd',
        privateKey: Uint8List(32),
        publicKey: Uint8List(32)));
    await a.writeRefreshToken(StoredRefreshToken('t', DateTime.utc(2030)));
    await a.writeLoginParams(StoredLoginParams(
        salt: Uint8List.fromList([7, 8]),
        memoryKib: 19456,
        iterations: 2,
        parallelism: 1));
    await a.writeCacheKey(List.filled(32, 2));

    await a.wipe();

    expect(await a.readProofKey(), isNull);
    expect(await a.readIdentity(), isNull);
    expect(await a.readRefreshToken(), isNull);
    expect(await a.readLoginParams(), isNull);
    expect(await b.readProofKey(), List.filled(32, 9), reason: 'untouched');
  });
}
