import 'dart:typed_data';

import 'package:buffer_app/desktop/hotkey_config.dart';
import 'package:buffer_app/desktop/loop_guard.dart';
import 'package:buffer_app/desktop/tray_model_builder.dart';
import 'package:buffer_app/l10n/gen/app_localizations.dart';
import 'package:buffer_app/platform/desktop_tray.dart';
import 'package:buffer_app/platform/platform_interfaces.dart';
import 'package:buffer_app/state/settings.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';

void main() {
  final ru = lookupAppLocalizations(const Locale('ru'));

  group('LoopGuard', () {
    test('hash memory and 300 ms window', () async {
      final g = LoopGuard();
      final a = await LoopGuard.hashOf(Uint8List.fromList([1]));
      final b = await LoopGuard.hashOf(Uint8List.fromList([2]));
      expect(g.isKnown(a), isFalse);
      g.markWritten(a, sampleNow);
      expect(g.isKnown(a), isTrue);
      expect(g.isKnown(b), isFalse);
      expect(g.inIgnoreWindow(sampleNow.add(const Duration(milliseconds: 299))),
          isTrue);
      expect(g.inIgnoreWindow(sampleNow.add(const Duration(milliseconds: 300))),
          isFalse);
      g.remember(b);
      expect(g.isKnown(a), isFalse);
      g.reset();
      expect(g.isKnown(b), isFalse);
      expect(g.inIgnoreWindow(sampleNow), isFalse);
    });
  });

  group('hotkeys', () {
    test('macOS keeps ⌘, Windows/Linux map ⌘ to Ctrl', () {
      const d = AppSettings.defaultHotkeys;
      expect(platformHotkeys(d, mac: true), d);
      final other = platformHotkeys(d, mac: false);
      expect(other[HotkeyAction.push],
          const HotkeyBinding(key: 'C', shift: true, control: true));
      expect(other[HotkeyAction.showWindow]!.label(mac: false), 'Ctrl+Shift+B');
      expect(d[HotkeyAction.pull]!.label(mac: true), '⇧⌘V');
      expect(sameHotkeys(d, platformHotkeys(d, mac: true)), isTrue);
      expect(sameHotkeys(d, other), isFalse);
    });
  });

  group('tray model (S14)', () {
    test('header, preview, namespaces, toggles, hotkey labels', () {
      final m = buildTrayModel(
          l: ru,
          client: Samples.text(),
          settings: const AppSettings(),
          now: sampleNow,
          mac: true);
      expect(m.namespaceLabel, 'Семья');
      expect(m.statusText, 'Подключено · E2E');
      expect(m.preview.runes.length, lessThanOrEqualTo(trayPreviewMax));
      expect(m.namespaces.map((e) => e.$2), ['Семья', 'Работа', 'Личное']);
      expect(m.activeNamespaceId, 'ns-family');
      expect(m.autoSend && m.autoReceive, isTrue);
      expect(m.paused || m.error, isFalse);
      expect(m.strings.pushHotkey, '⇧⌘C');
      expect(m.strings.pullHotkey, '⇧⌘V');
      expect(m.strings.openHotkey, '⇧⌘B');
      expect(m.strings.pause15, 'Пауза на 15 минут');
    });

    test('app lock hides the clip preview, actions stay', () {
      final m = buildTrayModel(
          l: ru,
          client: Samples.text(),
          settings: const AppSettings(biometricLock: true),
          now: sampleNow,
          mac: true,
          locked: true);
      expect(m.preview, 'Заблокировано');
      expect(m.namespaceLabel, 'Семья');
      expect(m.strings.push, isNotEmpty);
      expect(m.strings.pull, isNotEmpty);
    });

    test('Windows labels, empty buffer, pause and error states', () {
      final paused = buildTrayModel(
          l: ru,
          client: Samples.empty(),
          settings: AppSettings(
              pausedUntil: DateTime(2026, 9, 25, 14, 48), autoSend: false),
          now: sampleNow,
          mac: false);
      expect(paused.strings.pushHotkey, 'Ctrl+Shift+C');
      expect(paused.preview, 'Общий буфер пуст');
      expect(paused.paused, isTrue);
      expect(paused.autoSend, isFalse);
      expect(paused.statusText, 'Пауза до 14:48');

      final offline = buildTrayModel(
          l: ru,
          client: Samples.offline(),
          settings: const AppSettings(),
          now: sampleNow,
          mac: true);
      expect(offline.error, isTrue);
      expect(offline.statusText, 'Нет сети');

      final failing = buildTrayModel(
          l: ru,
          client: Samples.text(),
          settings: const AppSettings(),
          now: sampleNow,
          mac: true,
          syncError: true);
      expect(failing.error, isTrue);

      const noNs = ClientState(initialized: true);
      final welcome = buildTrayModel(
          l: ru,
          client: noNs,
          settings: const AppSettings(),
          now: sampleNow,
          mac: true);
      expect(welcome.namespaceLabel, 'Remote Buffer');
      expect(welcome.statusText, isEmpty);
      expect(welcome.namespaces, isEmpty);
    });

    test('image preview shows dimensions', () {
      final m = buildTrayModel(
          l: ru,
          client: Samples.image(),
          settings: const AppSettings(),
          now: sampleNow,
          mac: true);
      expect(m.preview, startsWith('Изображение'));
    });

    test('menu items and command keys', () {
      final model = buildTrayModel(
          l: ru,
          client: Samples.text(),
          settings: const AppSettings(),
          now: sampleNow,
          mac: true);
      final items = buildTrayMenu(model).items!;
      expect(items.first.label, 'Семья · Подключено · E2E');
      expect(items.first.disabled, isTrue);
      final byKey = {for (final i in items) i.key: i};
      expect(byKey['push']!.label, 'Вставить в общий   ⇧⌘C');
      expect(byKey['pull']!.label, 'Скопировать из общего   ⇧⌘V');
      expect(byKey['open']!.label, 'Открыть Remote Buffer   ⇧⌘B');
      expect(byKey['autosend']!.checked, isTrue);
      expect(byKey['pause']!.checked, isFalse);
      final ns = items.firstWhere((i) => i.type == 'submenu').submenu!.items!;
      expect(ns.map((i) => i.checked), [true, false, false]);
      expect(ns.map((i) => i.key), ['ns:ns-family', 'ns:ns-work', 'ns:ns-personal']);

      expect(trayCommandForKey('ns:ns-work'),
          isA<TraySwitchNamespace>().having((c) => c.id, 'id', 'ns-work'));
      expect(trayCommandForKey('push'), isA<TrayPush>());
      expect(trayCommandForKey('pause'), isA<TrayPause>());
      expect(trayCommandForKey('quit'), isA<TrayQuit>());
      expect(trayCommandForKey(''), isNull);
    });

    test('icon assets per OS and state', () {
      expect(trayIconAsset(paused: false, error: false, os: 'macos'),
          'assets/tray/tray@2x.png');
      expect(trayIconAsset(paused: true, error: true, os: 'macos'),
          'assets/tray/tray_paused.png');
      expect(trayIconAsset(paused: false, error: true, os: 'windows'),
          'assets/tray/tray_error.ico');
      expect(trayIconAsset(paused: false, error: false, os: 'linux'),
          'assets/tray/tray_light.png');
    });
  });
}
