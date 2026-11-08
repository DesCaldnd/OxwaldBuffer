// «Удалить неймспейс с устройства» with the app's real stores — the
// Keychain, shared_preferences and the SQLite cache. app_e2e_test.dart
// injects in-memory stores, so this is the only coverage of
// BufferClient.removeNamespace as the installed app runs it: logout with
// revokeDevice, NamespaceRepository.remove, the cache wipe and reopening the
// next namespace.
//
// Two phases, because the interesting case is a namespace whose server is
// gone — the state cannot be produced while the test server is running:
//
//   # 1. logs in against the real server and leaves the namespace behind
//   tool/run_integration.sh integration_test/remove_namespace_test.dart \
//     --dart-define=BUFFER_IT_PHASE=add
//   # 2. the server is down again: remove it
//   flutter test integration_test/remove_namespace_test.dart -d macos \
//     --dart-define=BUFFER_IT_PHASE=remove
//
// Without BUFFER_IT_PHASE both phases run in one go against the live server.
//
// This writes into the real app's data (same bundle id): it adds the «family»
// test namespace under the label below and removes it again.
import 'package:buffer_app/platform/stores.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

const linkFamily = String.fromEnvironment('BUFFER_IT_LINK_FAMILY');
const pwFamily = String.fromEnvironment('BUFFER_IT_PASSWORD_FAMILY');
const phase = String.fromEnvironment('BUFFER_IT_PHASE');

/// Marks the namespace this test owns, so phase 2 finds it and no real one
/// is touched.
const itLabel = 'it-remove-namespace';

void step(String s) => debugPrint('STEP $s');

Future<BufferClient> openClient() async {
  // The test server uses cheap Argon2 params, below the app's floor.
  final client = BufferClient(
    minArgon2Params:
        const Argon2idParams(memoryKib: 8, iterations: 1, parallelism: 1),
    kv: await PrefsKvStore.open(),
    secure: FlutterSecureStore(),
    cache: await openLocalCache(),
    device: DeviceDescriptor(
        displayName: 'remove IT',
        platform: Platform.PLATFORM_MACOS,
        clientVersion: 'it'),
  );
  await client.init();
  return client;
}

Iterable<NamespaceConfig> owned(BufferClient c) =>
    c.state.namespaces.namespaces.where((n) => n.label == itLabel);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final runAdd = phase.isEmpty || phase == 'add';
  final runRemove = phase.isEmpty || phase == 'remove';

  test('logs in and leaves the namespace behind', () async {
    final client = await openClient();
    addTearDown(client.dispose);

    step('checkLink');
    final check = await client.checkLink(ConnectLink.parse(linkFamily));
    step('addNamespace');
    final cfg = await client.addNamespace(
        check: check,
        password: pwFamily,
        label: itLabel,
        onPhase: (p) => step('login phase $p'));
    step('added ${cfg.id}');
    expect(owned(client).map((n) => n.id), contains(cfg.id));
  },
      timeout: const Timeout(Duration(minutes: 3)),
      skip: !runAdd
          ? 'phase=$phase'
          : linkFamily.isEmpty
              ? 'run via tool/run_integration.sh'
              : false);

  test('removeNamespace takes the namespace out of the list', () async {
    final client = await openClient();
    addTearDown(client.dispose);

    final cfg = owned(client).firstOrNull;
    expect(cfg, isNotNull, reason: 'run phase=add first');
    step('removeNamespace ${cfg!.id} (${cfg.address.host}:${cfg.address.port})');
    // Leave nothing behind in the real app even if removeNamespace throws.
    addTearDown(() async {
      if (owned(client).any((n) => n.id == cfg.id)) {
        step('cleanup: repo.remove');
        await client.repo.remove(cfg.id);
      }
    });

    await client.removeNamespace(cfg.id);
    step('removed');

    expect(owned(client).map((n) => n.id), isNot(contains(cfg.id)));
  },
      timeout: const Timeout(Duration(minutes: 3)),
      skip: runRemove ? false : 'phase=$phase');
}
