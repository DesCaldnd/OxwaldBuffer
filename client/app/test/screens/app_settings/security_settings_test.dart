import 'package:buffer_app/platform/platform_services.dart';
import 'package:buffer_app/state/providers.dart';
import 'package:buffer_app/ui/screens/app_settings/app_settings_screen.dart';
import 'package:buffer_app/ui/widgets/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fakes.dart';
import '../../support/golden.dart';

void main() {
  late FakeDeviceAuth auth;
  setUp(() => auth = FakeDeviceAuth());

  ProviderContainer container(WidgetTester t) =>
      ProviderScope.containerOf(t.element(find.byType(AppSettingsScreen)));

  Future<void> pump(WidgetTester t,
      {bool desktop = true,
      AppSettings settings = const AppSettings()}) async {
    await pumpApp(t, const AppSettingsScreen(),
        size: desktop ? const Size(1280, 800) : const Size(390, 844),
        overrides: fakeOverrides(
            settings: settings,
            deviceAuth: auth,
            platform: PlatformServices.noop(desktop: desktop)));
    await t.pumpAndSettle();
  }

  Finder lockSwitch() => find.descendant(
      of: find.ancestor(
          of: find.text('Блокировка биометрией'),
          matching: find.byType(SettingsRow)),
      matching: find.byType(AppSwitch));

  Future<void> tapLock(WidgetTester t) async {
    await t.ensureVisible(find.text('Блокировка биометрией'));
    await t.tap(find.text('Блокировка биометрией'));
    await t.pumpAndSettle();
  }

  for (final desktop in [true, false]) {
    group(desktop ? 'desktop' : 'mobile', () {
      testWidgets('off by default; enabling asks first, then shows delay',
          (t) async {
        await pump(t, desktop: desktop);
        expect(find.text('БЕЗОПАСНОСТЬ'), findsOneWidget);
        expect(find.text('Блокировать после ухода из приложения'),
            findsNothing);
        expect(t.widget<AppSwitch>(lockSwitch()).value, isFalse);
        await tapLock(t);
        expect(auth.reasons, ['Подтвердите, чтобы включить блокировку']);
        final c = container(t);
        expect(c.read(settingsProvider).biometricLock, isTrue);
        expect(c.read(appLockProvider).locked, isFalse);
        expect(find.text('Блокировать после ухода из приложения'),
            findsOneWidget);
        final fiveMin = find.descendant(
            of: find.byType(Segmented<LockDelay>),
            matching: find.text('5 мин'));
        await t.ensureVisible(fiveMin);
        await t.tap(fiveMin);
        await t.pumpAndSettle();
        expect(c.read(settingsProvider).lockDelay, LockDelay.fiveMinutes);
        // Turning it off needs no confirmation.
        await tapLock(t);
        expect(auth.calls, 1);
        expect(c.read(settingsProvider).biometricLock, isFalse);
      });
    });
  }

  testWidgets('failed confirmation keeps it off and shows a toast',
      (t) async {
    auth.results.add(false);
    await pump(t);
    await tapLock(t);
    expect(container(t).read(settingsProvider).biometricLock, isFalse);
    expect(find.text('Не удалось подтвердить личность'), findsOneWidget);
    await t.pump(const Duration(seconds: 3));
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('unavailable: disabled with an explanation', (t) async {
    auth.available = false;
    await pump(t);
    expect(
        find.text('Недоступно: на этом устройстве не настроены биометрия '
            'или пароль'),
        findsOneWidget);
    expect(t.widget<AppSwitch>(lockSwitch()).onChanged, isNull);
    await tapLock(t);
    expect(auth.calls, 0);
  });

  testWidgets('unavailable but already on: can still be turned off',
      (t) async {
    auth.available = false;
    await pump(t, settings: const AppSettings(biometricLock: true));
    expect(t.widget<AppSwitch>(lockSwitch()).onChanged, isNotNull);
    await tapLock(t);
    expect(container(t).read(settingsProvider).biometricLock, isFalse);
  });
}
