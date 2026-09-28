// End-to-end: the real app UI + real system clipboard against the real
// buffer-server (README §10.3 item 3). Start it with the wrapper, which
// launches the server and passes the connect links via --dart-define:
//
//   client/app/tool/run_integration.sh            (or: make it-app)
//
// Without the defines (plain `flutter test integration_test`) the test is
// skipped.
import 'dart:async';

import 'package:buffer_app/platform/desktop_services.dart';
import 'package:buffer_app/state/providers.dart';
import 'package:buffer_app/ui/buffer_app.dart';
import 'package:buffer_app/ui/widgets/action_button.dart';
import 'package:buffer_app/ui/widgets/namespace_avatar.dart';
import 'package:buffer_app/ui/widgets/namespace_tile.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

const linkFamily = String.fromEnvironment('BUFFER_IT_LINK_FAMILY');
const pwFamily = String.fromEnvironment('BUFFER_IT_PASSWORD_FAMILY');
const linkWork = String.fromEnvironment('BUFFER_IT_LINK_WORK');
const pwWork = String.fromEnvironment('BUFFER_IT_PASSWORD_WORK');

/// Pumps frames (real time) until [finder] matches.
Future<void> pumpUntil(WidgetTester tester, Finder finder,
    {Duration timeout = const Duration(seconds: 30), String? what}) async {
  final deadline = DateTime.now().add(timeout);
  while (finder.evaluate().isEmpty) {
    if (DateTime.now().isAfter(deadline)) {
      throw TimeoutException('not found: ${what ?? finder.describeMatch(Plurality.zero)}');
    }
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Pumps for [d] of real time.
Future<void> settle(WidgetTester tester, [Duration d = const Duration(milliseconds: 600)]) async {
  final end = DateTime.now().add(d);
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// The test server (tool/run_integration.sh) uses cheap Argon2 params
/// (m=64 KiB, t=1) below the production floor, so the floor is lowered for
/// these test clients only; the app itself keeps the default.
BufferClient newClient(String name) => BufferClient(
      minArgon2Params:
          const Argon2idParams(memoryKib: 8, iterations: 1, parallelism: 1),
      kv: InMemoryKvStore(),
      secure: InMemorySecureStore(),
      device: DeviceDescriptor(
          displayName: name, platform: Platform.PLATFORM_LINUX, clientVersion: 'it'),
    );

Future<ClientState> waitState(BufferClient c, bool Function(ClientState) pred,
    {Duration timeout = const Duration(seconds: 30)}) async {
  if (pred(c.state)) return c.state;
  return c.states.firstWhere(pred).timeout(timeout);
}

/// Taps the namespace [label] in whichever switcher the layout shows
/// (sidebar on expanded, S06 sheet from the avatar on medium/compact).
Future<void> switchNamespace(WidgetTester tester, NamespaceConfig ns) async {
  final tile = find.widgetWithText(NamespaceTile, ns.label);
  final sheetItem = find.byKey(ValueKey('switch-${ns.id}'));
  if (tile.evaluate().isEmpty && sheetItem.evaluate().isEmpty) {
    await tester.tap(find.byType(NamespaceAvatar).first);
    await pumpUntil(tester, sheetItem, what: 'namespace switcher sheet');
  }
  await tester.tap(sheetItem.evaluate().isNotEmpty ? sheetItem : tile.first);
  await settle(tester);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final configured = linkFamily.isNotEmpty && linkWork.isNotEmpty;

  testWidgets('welcome → add namespace → push/pull via the system clipboard → switch namespace',
      (tester) async {
    final services = createPlatformServices();
    final client = newClient('Flutter IT');
    final peer = newClient('Dart peer');
    addTearDown(() async {
      await peer.dispose();
      await client.dispose();
    });
    await client.init();
    final container = ProviderContainer(overrides: [
      bufferClientProvider.overrideWithValue(client),
      platformServicesProvider.overrideWithValue(services),
      kvStoreProvider.overrideWithValue(InMemoryKvStore()),
      // Manual push/pull only: the desktop auto-send/receive is not started.
      initialSettingsProvider.overrideWithValue(const AppSettings(
          autoSend: false, autoReceive: false, launchAtLogin: false, language: AppLanguage.ru)),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const BufferApp()));

    // S01 → S02: connect link with the pinned fingerprint (no TOFU dialog).
    await pumpUntil(tester, find.byKey(const ValueKey('welcome-add')));
    await tester.tap(find.byKey(const ValueKey('welcome-add')));
    await pumpUntil(tester, find.byKey(const ValueKey('add-server')));
    await tester.enterText(find.byKey(const ValueKey('add-server')), linkFamily);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('add-submit')));

    // S04: password → home with the empty state.
    await pumpUntil(tester, find.byKey(const ValueKey('add-password')), what: 'password step');
    await tester.enterText(find.byKey(const ValueKey('add-password')), pwFamily);
    await tester.tap(find.byKey(const ValueKey('add-submit')));
    await pumpUntil(tester, find.text('Общий буфер пуст'), what: 'home empty state');
    expect(client.state.active!.name, 'family');
    await waitState(client, (s) => s.keys.status == KeyStatus.ready);

    // Peer device joins the namespace and gets the key from the app.
    final link = ConnectLink.parse(linkFamily);
    await peer.addNamespace(check: await peer.checkLink(link), password: pwFamily);
    await waitState(peer, (s) => s.keys.status == KeyStatus.ready && s.connection == ConnectionStatus.online);

    // «Вставить»: system clipboard → shared buffer → peer.
    final sent = 'from the Flutter app ${DateTime.now().microsecondsSinceEpoch}';
    await services.clipboard.write(ClipPayload.text(sent));
    await settle(tester, const Duration(milliseconds: 300));
    await pumpUntil(tester, find.widgetWithText(ActionButton, 'Вставить'));
    await tester.tap(find.widgetWithText(ActionButton, 'Вставить'));
    final got = await waitState(
        peer, (s) => s.history.any((h) => h.payload?.text == sent)).timeout(const Duration(seconds: 30));
    expect(got.history.firstWhere((h) => h.payload?.text == sent).fromSelf, isFalse);
    await settle(tester);

    // Peer sends a clip → app shows it → «Скопировать» → system clipboard.
    final incoming = 'from the peer ${DateTime.now().microsecondsSinceEpoch}';
    await peer.push(ClipPayload.text(incoming));
    await pumpUntil(tester, find.textContaining(incoming), what: 'incoming clip on home');
    await services.clipboard.write(ClipPayload.text('something else'));
    await tester.tap(find.widgetWithText(ActionButton, 'Скопировать'));
    await settle(tester, const Duration(seconds: 1));
    final clip = await services.clipboard.read(preferImage: false);
    expect(clip?.text, incoming);

    // Second namespace (added through the facade), then switch back in the UI.
    final work = await client.addNamespace(
        check: await client.checkLink(ConnectLink.parse(linkWork)), password: pwWork);
    await pumpUntil(tester, find.text('Общий буфер пуст'), what: 'empty work namespace');
    expect(client.state.active!.id, work.id);
    final family = client.state.namespaces.namespaces.firstWhere((n) => n.name == 'family');
    await switchNamespace(tester, family);
    await pumpUntil(tester, find.textContaining(incoming), what: 'family clip after switching back');
    expect(client.state.active!.id, family.id);
  }, skip: !configured, timeout: const Timeout(Duration(minutes: 3)));
}
