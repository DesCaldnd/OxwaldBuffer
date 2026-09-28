import 'package:buffer_app/desktop/desktop_integration.dart';
import 'package:buffer_app/platform/platform_services.dart';
import 'package:buffer_app/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';
import 'desktop_fakes.dart';

void main() {
  late RecordingClient client;
  late DesktopFakes fx;
  late ProviderContainer c;

  ProviderContainer make({AppSettings settings = const AppSettings(), bool mac = true, bool desktop = true}) {
    fx = DesktopFakes(mac: mac, desktop: desktop);
    return ProviderContainer(overrides: [
      ...fakeOverrides(client: client, platform: fx.services, settings: settings),
      autostartDelayProvider.overrideWithValue(Duration.zero),
    ]);
  }

  setUp(() {
    client = RecordingClient();
    c = make();
  });
  tearDown(() => c.dispose());

  Future<DesktopIntegration> start() async {
    final d = c.read(desktopIntegrationProvider);
    await pump(10);
    return d;
  }

  test('registers default hotkeys, re-registers only on change', () async {
    await start();
    expect(fx.hotkeys.registrations, hasLength(1));
    expect(fx.hotkeys.registrations.single, AppSettings.defaultHotkeys);

    await c.read(settingsProvider.notifier).setAutoSend(false);
    await pump();
    expect(fx.hotkeys.registrations, hasLength(1), reason: 'hotkeys unchanged');

    const custom = HotkeyBinding(key: 'P', alt: true, meta: true);
    await c.read(settingsProvider.notifier).setHotkey(HotkeyAction.push, custom);
    await pump();
    expect(fx.hotkeys.registrations, hasLength(2));
    expect(fx.hotkeys.registrations.last[HotkeyAction.push], custom);
  });

  test('Windows/Linux register Ctrl+Shift bindings', () async {
    c.dispose();
    c = make(mac: false);
    await start();
    expect(fx.hotkeys.registrations.single[HotkeyAction.pull],
        const HotkeyBinding(key: 'V', shift: true, control: true));
  });

  test('hotkey handlers push, pull and show the window', () async {
    await start();
    final h = fx.hotkeys.handler!;
    fx.clipboard.text = 'to push';
    h(HotkeyAction.push);
    await pump(10);
    expect(client.calls, contains('push'));
    h(HotkeyAction.pull);
    await pump(10);
    expect(client.calls, contains('pull'));
    fx.window.visible = false;
    h(HotkeyAction.showWindow);
    await pump();
    expect(fx.window.shown, 1);
  });

  test('app lock: tray hides the preview until unlocked, push works',
      () async {
    c.dispose();
    c = make(settings: const AppSettings(biometricLock: true));
    c.listen(appLockProvider, (_, _) {});
    await start();
    expect(c.read(appLockProvider).locked, isTrue);
    expect(fx.tray.models.last.preview, 'Заблокировано');
    fx.clipboard.text = 'while locked';
    fx.hotkeys.handler!(HotkeyAction.push);
    await pump(10);
    expect(client.calls, contains('push'));
    await c.read(appLockProvider.notifier).unlock('r');
    await pump(10);
    expect(fx.tray.models.last.preview, isNot('Заблокировано'));
  });

  test('tray model follows state and settings', () async {
    await start();
    expect(fx.tray.models, isNotEmpty);
    expect(fx.tray.models.last.namespaceLabel, 'Семья');

    client.emit(Samples.home(activeId: 'ns-work'));
    await pump();
    expect(fx.tray.models.last.namespaceLabel, 'Работа');
    expect(fx.tray.models.last.activeNamespaceId, 'ns-work');

    await c.read(settingsProvider.notifier).setAutoReceive(false);
    await pump();
    expect(fx.tray.models.last.autoReceive, isFalse);
  });

  test('tray commands toggle settings, pause, switch ns, open, quit', () async {
    await start();
    fx.tray.ctl.add(const TrayToggleAutoSend());
    await pump();
    expect(c.read(settingsProvider).autoSend, isFalse);

    fx.tray.ctl.add(const TrayPause());
    await pump();
    expect(c.read(settingsProvider).pausedUntil,
        sampleNow.add(const Duration(minutes: 15)));
    expect(fx.tray.models.last.paused, isTrue);
    fx.tray.ctl.add(const TrayPause());
    await pump();
    expect(c.read(settingsProvider).pausedUntil, isNull);

    fx.tray.ctl.add(const TraySwitchNamespace('ns-work'));
    await pump();
    expect(client.calls, contains('switchTo:ns-work'));

    fx.window.visible = false;
    fx.tray.ctl.add(const TrayOpen());
    await pump();
    expect(fx.window.shown, 1);

    fx.tray.ctl.add(const TrayQuit());
    await pump();
    expect(fx.window.quitCalled, isTrue);
    expect(fx.hotkeys.unregistered, 1);
    expect(fx.watcher.started, isFalse);
  });

  test('expired pause is cleared on start', () async {
    c.dispose();
    c = make(settings: AppSettings(pausedUntil: sampleNow.subtract(const Duration(minutes: 1))));
    await start();
    expect(c.read(settingsProvider).pausedUntil, isNull);
  });

  test('close-to-tray and launch-at-login follow settings', () async {
    await start();
    expect(fx.window.toTray, isTrue);
    await pump();
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(fx.autostart.calls, [true]);

    await c.read(settingsProvider.notifier).setMinimizeToTray(false);
    await c.read(settingsProvider.notifier).setLaunchAtLogin(false);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(fx.window.toTray, isFalse);
    expect(fx.autostart.calls, [true, false]);
  });

  test('auto-send runs through the watcher', () async {
    await start();
    expect(fx.watcher.started, isTrue);
    fx.clipboard.text = 'copied';
    fx.watcher.ctl.add(null);
    await pump(10);
    expect(client.pushed.single.$1.text, 'copied');
  });

  test('inert on mobile', () async {
    c.dispose();
    c = make(desktop: false);
    await start();
    expect(fx.hotkeys.registrations, isEmpty);
    expect(fx.tray.models, isEmpty);
    expect(fx.watcher.started, isFalse);
  });
}
