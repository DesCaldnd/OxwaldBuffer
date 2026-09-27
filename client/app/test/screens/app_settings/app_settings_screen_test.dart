import 'package:buffer_app/platform/platform_services.dart';
import 'package:buffer_app/state/providers.dart';
import 'package:buffer_app/ui/app_router.dart';
import 'package:buffer_app/ui/buffer_app.dart';
import 'package:buffer_app/ui/routes.dart';
import 'package:buffer_app/ui/screens/app_settings/app_settings_screen.dart';
import 'package:buffer_app/ui/screens/app_settings/hotkey_recorder.dart';
import 'package:buffer_app/ui/screens/namespace_settings/namespace_settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fakes.dart';
import '../../support/golden.dart';

AppSettings _settings(WidgetTester t) {
  final el = t.element(find.byType(AppSettingsScreen));
  return ProviderScope.containerOf(el).read(settingsProvider);
}

Future<void> _pump(WidgetTester t,
        {GoldenSize size = GoldenSize.expanded,
        bool desktop = true,
        AppSettings settings = const AppSettings()}) =>
    pumpApp(t, const AppSettingsScreen(),
        size: size.size,
        overrides: fakeOverrides(
            state: Samples.home(),
            settings: settings,
            platform: PlatformServices.noop(desktop: desktop)));

Future<void> _tapRow(WidgetTester t, String text) async {
  await t.ensureVisible(find.text(text));
  await t.tap(find.text(text));
  await t.pumpAndSettle();
}

void main() {
  test('bindingFromKey needs a modifier and a letter/digit', () {
    expect(
        bindingFromKey(LogicalKeyboardKey.keyK,
            shift: true, meta: true, control: false, alt: false),
        const HotkeyBinding(key: 'K', shift: true, meta: true));
    expect(
        bindingFromKey(LogicalKeyboardKey.keyK,
            shift: true, meta: false, control: false, alt: false),
        isNull);
    expect(
        bindingFromKey(LogicalKeyboardKey.f1,
            shift: false, meta: true, control: false, alt: false),
        isNull);
    expect(
        bindingFromKey(LogicalKeyboardKey.digit5,
            shift: false, meta: false, control: true, alt: true),
        const HotkeyBinding(key: '5', control: true, alt: true));
  });

  group('S12 desktop', () {
    testWidgets('all groups', (t) async {
      await _pump(t);
      for (final s in [
        'СИНХРОНИЗАЦИЯ',
        'ГОРЯЧИЕ КЛАВИШИ',
        'СИСТЕМА',
        'ВНЕШНИЙ ВИД',
        'ХРАНИЛИЩЕ',
      ]) {
        expect(find.text(s), findsOneWidget, reason: s);
      }
      expect(find.text('Применяются ко всем неймспейсам'), findsOneWidget);
      expect(find.text('⇧⌘C'), findsOneWidget);
      expect(find.text('⇧⌘V'), findsOneWidget);
      expect(find.text('⇧⌘B'), findsOneWidget);
      expect(find.text('Remote Buffer 1.0.0'), findsOneWidget);
      expect(find.text('Протокол v1 · лицензии'), findsOneWidget);
      expect(find.text('НЕЙМСПЕЙСЫ'), findsNothing);
    });

    testWidgets('switches update settings', (t) async {
      await _pump(t);
      expect(_settings(t).autoSend, isTrue);
      await _tapRow(t, 'Автоотправка при копировании');
      expect(_settings(t).autoSend, isFalse);
      await _tapRow(t, 'Автоприём в системный буфер');
      expect(_settings(t).autoReceive, isFalse);
      await _tapRow(t, 'Не отправлять из менеджеров паролей');
      expect(_settings(t).skipPasswordManagers, isFalse);
      await _tapRow(t, 'Запускать при входе');
      expect(_settings(t).launchAtLogin, isFalse);
      await _tapRow(t, 'Уведомления о новых клипах');
      expect(_settings(t).notifications, isTrue);
      await _tapRow(t, 'Звук');
      expect(_settings(t).sound, isTrue);
      await _tapRow(t, 'Сворачивать в трей при закрытии');
      expect(_settings(t).minimizeToTray, isFalse);
    });

    testWidgets('segmented: prefer, theme, language', (t) async {
      await _pump(t);
      await _tapRow(t, 'Текст');
      expect(_settings(t).preferImage, isFalse);
      await _tapRow(t, 'Тёмная');
      expect(_settings(t).themeMode, ThemeMode.dark);
      await _tapRow(t, 'English');
      expect(_settings(t).language, AppLanguage.en);
    });

    testWidgets('pause → toast with «Возобновить» → resume', (t) async {
      await _pump(t);
      await _tapRow(t, '15 м');
      expect(_settings(t).pausedUntil, sampleNow.add(const Duration(minutes: 15)));
      expect(find.text('Синхронизация на паузе до 14:49'), findsOneWidget);
      expect(find.text('Пауза до 14:49'), findsOneWidget);
      await t.tap(find.text('Возобновить').last);
      await t.pumpAndSettle();
      expect(_settings(t).pausedUntil, isNull);
      await t.pump(const Duration(seconds: 3));
    });

    testWidgets('paused: resume button', (t) async {
      await _pump(t,
          settings: AppSettings(
              pausedUntil: sampleNow.add(const Duration(minutes: 5))));
      expect(find.text('Пауза до 14:39'), findsOneWidget);
      await _tapRow(t, 'Возобновить');
      expect(_settings(t).pausedUntil, isNull);
      expect(find.text('5 м'), findsOneWidget);
    });

    testWidgets('hotkey recording captures a combo', (t) async {
      await _pump(t);
      await _tapRow(t, '⇧⌘V');
      expect(find.text('Нажмите сочетание…'), findsOneWidget);
      await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyY);
      await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await t.pumpAndSettle();
      expect(_settings(t).hotkeys[HotkeyAction.pull],
          const HotkeyBinding(key: 'Y', shift: true, meta: true));
      expect(find.text('⇧⌘Y'), findsOneWidget);
      expect(find.text('Нажмите сочетание…'), findsNothing);
    });

    testWidgets('hotkey recording: Esc cancels, bare keys ignored', (t) async {
      await _pump(t);
      await _tapRow(t, '⇧⌘B');
      await t.sendKeyEvent(LogicalKeyboardKey.keyQ);
      await t.pump();
      expect(find.text('Нажмите сочетание…'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(find.text('Нажмите сочетание…'), findsNothing);
      expect(_settings(t).hotkeys, AppSettings.defaultHotkeys);
    });

    testWidgets('Windows labels', (t) async {
      await pumpApp(t, const AppSettingsScreen(),
          size: GoldenSize.expanded.size,
          overrides: fakeOverrides(
              platform: PlatformServices.noop(mac: false)));
      expect(find.text('Ctrl+Shift+C'), findsOneWidget);
      expect(find.textContaining('(Ctrl+C)'), findsOneWidget);
    });

    testWidgets('medium: single column', (t) async {
      await _pump(t, size: GoldenSize.medium);
      expect(find.text('ГОРЯЧИЕ КЛАВИШИ'), findsOneWidget);
      final sync = t.getTopLeft(find.text('СИНХРОНИЗАЦИЯ'));
      final sys = t.getTopLeft(find.text('СИСТЕМА'));
      expect(sys.dx, sync.dx);
    });
  });

  group('S12 mobile', () {
    testWidgets('compact: namespaces + general only', (t) async {
      await _pump(t, size: GoldenSize.compact);
      expect(find.text('НЕЙМСПЕЙСЫ'), findsOneWidget);
      expect(find.text('ОБЩИЕ'), findsOneWidget);
      expect(find.text('СИНХРОНИЗАЦИЯ'), findsNothing);
      expect(find.text('ГОРЯЧИЕ КЛАВИШИ'), findsNothing);
      expect(find.text('Семья'), findsOneWidget);
      expect(find.text('team-dev · buffer.acme.io'), findsOneWidget);
      expect(find.text('Добавить неймспейс'), findsOneWidget);
      expect(find.text('Уведомление с кнопкой «Скопировать»'), findsOneWidget);
      await _tapRow(t, 'Уведомление с кнопкой «Скопировать»');
      expect(_settings(t).notifications, isTrue);
    });

    testWidgets('tablet (not desktop): mobile groups', (t) async {
      await _pump(t, size: GoldenSize.medium, desktop: false);
      expect(find.text('НЕЙМСПЕЙСЫ'), findsOneWidget);
      expect(find.text('СИНХРОНИЗАЦИЯ'), findsNothing);
    });

    testWidgets('compact: namespace row opens S11', (t) async {
      setViewSize(t, GoldenSize.compact.size);
      await t.pumpWidget(ProviderScope(
        overrides: [
          ...fakeOverrides(state: Samples.home()),
          initialLocationProvider.overrideWithValue(Routes.settings),
        ],
        child: const BufferApp(),
      ));
      await t.pumpAndSettle();
      await t.tap(find.text('Работа'));
      await t.pumpAndSettle();
      expect(find.byType(NamespaceSettingsScreen), findsOneWidget);
      expect(find.text('team-dev'), findsOneWidget);
    });
  });

  group('S12 goldens', () {
    goldenMatrix('s12_app_settings', () => const AppSettingsScreen(),
        overrides: () => fakeOverrides(state: Samples.home()));
    goldenMatrix('s12_hotkey_recording',
        () => const AppSettingsScreen(recording: HotkeyAction.pull),
        sizes: const [GoldenSize.expanded],
        overrides: () => fakeOverrides(state: Samples.home()));
  });
}
