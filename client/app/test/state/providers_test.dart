import 'package:buffer_app/platform/platform_services.dart';
import 'package:buffer_app/state/providers.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';

void main() {
  late FakeBufferClient client;
  late ProviderContainer c;

  setUp(() {
    client = FakeBufferClient();
    c = ProviderContainer(overrides: fakeOverrides(client: client));
  });
  tearDown(() => c.dispose());

  test('selectors expose client state', () async {
    expect(c.read(namespacesProvider).map((n) => n.label),
        ['Семья', 'Работа', 'Личное']);
    expect(c.read(activeNamespaceProvider)!.label, 'Семья');
    expect(c.read(currentClipProvider)!.id, 'c1');
    expect(c.read(devicesProvider).first.isSelf, isTrue);
    expect(c.read(devicesProvider).last.info.online, isFalse);
    expect(c.read(uiStatusProvider), UiStatus.online);
    expect(c.read(actionsEnabledProvider), isTrue);
  });

  test('state updates propagate', () async {
    c.listen(clientStateProvider, (_, _) {});
    client.emit(Samples.offline());
    await Future<void>.delayed(Duration.zero);
    expect(c.read(uiStatusProvider), UiStatus.offline);
    client.emit(Samples.waitingKey());
    await Future<void>.delayed(Duration.zero);
    expect(c.read(uiStatusProvider), UiStatus.waitingKey);
    expect(c.read(actionsEnabledProvider), isFalse);
    client.emit(Samples.sessionExpired());
    await Future<void>.delayed(Duration.zero);
    expect(c.read(sessionProblemProvider), SessionEndReason.passwordChanged);
  });

  test('push reads the clipboard and reports the namespace', () async {
    final r = await c.read(clipActionsProvider.notifier).push();
    expect(r.ok, isTrue);
    expect(r.message, ActionMessage.pushed);
    expect(r.args['ns'], 'Семья');
    expect(c.read(clipActionsProvider).push, ActionPhase.success);
    expect(c.read(localClipboardProvider).sent, isTrue);
  });

  test('push of an empty clipboard fails with localEmpty', () async {
    final p = c.read(platformServicesProvider).clipboard as MemoryClipboard;
    p.content = null;
    final r = await c.read(clipActionsProvider.notifier).push();
    expect(r.message, ActionMessage.localEmpty);
    expect(client.calls, isNot(contains('push')));
  });

  test('push maps ClipTooLargeException', () async {
    client.failures['push'] = ClipTooLargeException(30, 20);
    final r = await c.read(clipActionsProvider.notifier).push();
    expect(r.ok, isFalse);
    expect(r.message, ActionMessage.tooLarge);
    expect(c.read(clipActionsProvider).push, ActionPhase.idle);
  });

  test('pull writes the current clip to the clipboard', () async {
    final r = await c.read(clipActionsProvider.notifier).pull();
    expect(r.message, ActionMessage.pulled);
    final p = c.read(platformServicesProvider).clipboard as MemoryClipboard;
    expect(p.content!.text, startsWith('Привет!'));
  });

  test('namespace, device and settings actions', () async {
    await c.read(namespaceActionsProvider).switchTo('ns-work');
    expect(client.state.active!.label, 'Работа');
    await c.read(namespaceActionsProvider).update('ns-work', label: 'Команда');
    expect(client.state.active!.label, 'Команда');
    await c.read(deviceActionsProvider).revoke('d-iphone');
    expect(client.calls, contains('revokeDevice:d-iphone'));
    await c.read(settingsProvider.notifier).setAutoSend(false);
    expect(c.read(settingsProvider).autoSend, isFalse);
    await c.read(settingsProvider.notifier).pauseFor(const Duration(minutes: 15));
    expect(c.read(uiStatusProvider), UiStatus.paused);
  });

  test('settings json round trip', () {
    final s = const AppSettings().copyWith(
        autoReceive: false,
        hotkeys: {
          ...AppSettings.defaultHotkeys,
          HotkeyAction.push: const HotkeyBinding(key: 'X', control: true),
        });
    final back = AppSettings.fromJson(s.toJson());
    expect(back.autoReceive, isFalse);
    expect(back.hotkeys[HotkeyAction.push]!.key, 'X');
  });
}
