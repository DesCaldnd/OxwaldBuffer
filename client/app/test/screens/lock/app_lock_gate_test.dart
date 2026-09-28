import 'package:buffer_app/platform/platform_services.dart';
import 'package:buffer_app/state/providers.dart';
import 'package:buffer_app/ui/app_router.dart';
import 'package:buffer_app/ui/buffer_app.dart';
import 'package:buffer_app/ui/routes.dart';
import 'package:buffer_app/ui/screens/lock/app_lock_gate.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fakes.dart';
import '../../support/golden.dart';

void main() {
  late FakeDeviceAuth auth;
  late DateTime now;

  setUp(() {
    auth = FakeDeviceAuth();
    now = sampleNow;
  });

  Future<void> pump(WidgetTester t,
      {AppSettings settings = const AppSettings(
          themeMode: ThemeMode.light, biometricLock: true),
      bool desktop = false}) async {
    setViewSize(t, const Size(390, 844));
    await t.pumpWidget(ProviderScope(
      overrides: [
        ...fakeOverrides(
            settings: settings,
            deviceAuth: auth,
            desktop: desktop,
            clock: () => now),
        initialLocationProvider.overrideWithValue(Routes.home),
      ],
      child: const BufferApp(),
    ));
    if (auth.hold) {
      // The unlock button spins while the prompt is held open.
      await t.pump();
      await t.pump();
    } else {
      await t.pumpAndSettle();
    }
  }

  // Sample clip text of the home card.
  final clipText = find.textContaining('Привет! Вот адрес', skipOffstage: false);
  Finder visible(Finder f) => find.descendant(
      of: find.byType(MaterialApp), matching: f, skipOffstage: true);

  Future<void> hideAndShow(WidgetTester t, Duration away) async {
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    now = now.add(away);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pumpAndSettle();
  }

  testWidgets('lock off: no lock screen, no prompt', (t) async {
    await pump(t, settings: const AppSettings(themeMode: ThemeMode.light));
    expect(find.byType(LockScreen), findsNothing);
    expect(visible(clipText), findsOneWidget);
    expect(auth.calls, 0);
  });

  testWidgets('cold start: prompts automatically and unlocks', (t) async {
    auth.hold = true;
    await pump(t);
    expect(find.byType(LockScreen), findsOneWidget);
    expect(find.text('Приложение заблокировано'), findsOneWidget);
    // Clip contents are not shown while locked.
    expect(visible(clipText), findsNothing);
    expect(auth.reasons, ['Разблокируйте, чтобы увидеть буфер']);
    auth.release(true);
    await t.pumpAndSettle();
    expect(find.byType(LockScreen), findsNothing);
    expect(visible(clipText), findsOneWidget);
  });

  testWidgets('cancelled prompt: error text, button retries', (t) async {
    auth.results.add(false);
    await pump(t);
    expect(find.text('Не удалось подтвердить личность'), findsOneWidget);
    // No automatic re-prompt after a cancel.
    expect(auth.calls, 1);
    await t.tap(find.text('Разблокировать'));
    await t.pumpAndSettle();
    expect(auth.calls, 2);
    expect(find.byType(LockScreen), findsNothing);
  });

  testWidgets('returning after the delay locks and prompts again',
      (t) async {
    await pump(t);
    expect(auth.calls, 1);
    await hideAndShow(t, const Duration(seconds: 30));
    expect(find.byType(LockScreen), findsNothing);
    expect(auth.calls, 1);
    await hideAndShow(t, const Duration(minutes: 2));
    expect(auth.calls, 2);
    expect(find.byType(LockScreen), findsNothing);
  });

  testWidgets('background sync state keeps flowing while locked',
      (t) async {
    auth.hold = true;
    await pump(t);
    final c = ProviderScope.containerOf(t.element(find.byType(LockScreen)));
    expect(c.read(currentClipProvider)!.id, 'c1');
    auth.release(false);
    await t.pumpAndSettle();
    expect(find.byType(LockScreen), findsOneWidget);
  });

  testWidgets('desktop hidden at start: prompt waits for the window',
      (t) async {
    final window = _Window()..visible = false;
    setViewSize(t, const Size(1280, 800));
    await t.pumpWidget(ProviderScope(
      overrides: [
        ...fakeOverrides(
            settings: const AppSettings(
                themeMode: ThemeMode.light, biometricLock: true),
            deviceAuth: auth,
            platform: PlatformServices(
              clipboard: MemoryClipboard(),
              watcher: NoopClipboardWatcher(),
              hotkeys: NoopHotkeys(),
              tray: NoopTray(),
              window: window,
              notifications: NoopNotifications(),
              autostart: NoopAutostart(),
              files: NoopFileSaver(),
              isDesktop: true,
              isMac: true,
            )),
        initialLocationProvider.overrideWithValue(Routes.home),
      ],
      child: const BufferApp(),
    ));
    await t.pumpAndSettle();
    expect(find.byType(LockScreen), findsOneWidget);
    expect(auth.calls, 0);
    window.visible = true;
    await hideAndShow(t, Duration.zero);
    expect(auth.calls, 1);
    expect(find.byType(LockScreen), findsNothing);
  });

  testWidgets('en: lock screen texts', (t) async {
    auth.hold = true;
    await pump(t,
        settings: const AppSettings(
            themeMode: ThemeMode.light,
            biometricLock: true,
            language: AppLanguage.en));
    expect(find.text('App is locked'), findsOneWidget);
    expect(find.text('Unlock'), findsOneWidget);
    auth.release(true);
    await t.pumpAndSettle();
  });
}

class _Window extends NoopWindow {
  bool visible = true;
  @override
  Future<bool> isVisible() async => visible;
}
