import 'package:buffer_app/ui/screens/devices/devices_screen.dart';
import 'package:buffer_app/ui/widgets/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fakes.dart';
import '../../support/golden.dart';

Future<FakeBufferClient> _pump(WidgetTester t,
    {GoldenSize size = GoldenSize.expanded, bool unverified = false}) async {
  final client = FakeBufferClient(Samples.home(unverified: unverified));
  await pumpApp(t, const DevicesScreen(),
      size: size.size, overrides: fakeOverrides(client: client));
  return client;
}

/// Lets the toast timer (2.5 s) finish.
Future<void> _flushToast(WidgetTester t) async {
  await t.pump(const Duration(seconds: 3));
}

Future<void> _openMenuOf(WidgetTester t, String name) async {
  final more = find.descendant(
      of: find.ancestor(
          of: find.text(name), matching: find.byType(DeviceTile)),
      matching: find.byTooltip('Ещё'));
  await t.tap(more);
  await t.pumpAndSettle();
}

void main() {
  group('S10 devices', () {
    testWidgets('expanded: header, encryption card, ordered list',
        (t) async {
      await _pump(t);
      expect(find.text('Устройства · Семья'), findsOneWidget);
      expect(find.text('Сквозное шифрование AES-256-GCM'), findsOneWidget);
      expect(find.textContaining('Эпоха ключа: 3'), findsOneWidget);
      expect(find.text('Сменить ключ'), findsOneWidget);
      expect(find.text('4 УСТРОЙСТВА · 3 В СЕТИ'), findsOneWidget);
      expect(find.text('Это устройство'), findsOneWidget);
      expect(find.text('был 3 ч назад'), findsOneWidget);
      final names = t
          .widgetList<DeviceTile>(find.byType(DeviceTile))
          .map((d) => d.device.info.displayName)
          .toList();
      expect(names, [
        'MacBook Pro Ивана',
        'Pixel 8',
        'ThinkPad (Windows)',
        'iPhone Ивана',
      ]);
      // No «…» for this device.
      expect(find.byTooltip('Ещё'), findsNWidgets(3));
      expect(find.byType(AppBanner), findsNothing);
    });

    testWidgets('compact: short encryption card', (t) async {
      await _pump(t, size: GoldenSize.compact);
      expect(find.text('Устройства'), findsOneWidget);
      expect(find.text('E2E AES-256-GCM'), findsOneWidget);
      expect(find.textContaining('Эпоха 3 ·'), findsOneWidget);
    });

    testWidgets('unverified proof: danger banner and badge', (t) async {
      await _pump(t, unverified: true);
      expect(
          find.byType(AppBanner), findsOneWidget);
      expect(find.text('Не подтверждено паролем'), findsOneWidget);
      expect(find.text('5 УСТРОЙСТВ · 4 В СЕТИ'), findsOneWidget);
    });

    testWidgets('rotate key: confirm → rotateKey → toast', (t) async {
      final client = await _pump(t);
      await t.tap(find.text('Сменить ключ'));
      await t.pumpAndSettle();
      expect(find.text('Сменить ключ шифрования?'), findsOneWidget);
      await t.tap(find.widgetWithText(AppButton, 'Сменить ключ').last);
      await t.pumpAndSettle();
      expect(client.calls, contains('rotateKey'));
      expect(find.text('Ключ шифрования заменён'), findsOneWidget);
      expect(find.textContaining('Эпоха ключа: 4'), findsOneWidget);
      await _flushToast(t);
    });

    testWidgets('rotate key: cancel does nothing', (t) async {
      final client = await _pump(t);
      await t.tap(find.text('Сменить ключ'));
      await t.pumpAndSettle();
      await t.tap(find.text('Отмена'));
      await t.pumpAndSettle();
      expect(client.calls, isNot(contains('rotateKey')));
    });

    testWidgets('expanded menu: revoke with S10a confirm', (t) async {
      final client = await _pump(t);
      await _openMenuOf(t, 'iPhone Ивана');
      expect(find.text('Переименовать'), findsOneWidget);
      expect(find.text('Сверить отпечаток'), findsOneWidget);
      await t.tap(find.text('Отозвать доступ'));
      await t.pumpAndSettle();
      expect(find.text('Отозвать «iPhone Ивана»?'), findsOneWidget);
      expect(find.textContaining('потеряет доступ к «Семья»'), findsOneWidget);
      await t.tap(find.widgetWithText(AppButton, 'Отозвать'));
      await t.pumpAndSettle();
      expect(client.calls, contains('revokeDevice:d-iphone'));
      expect(find.text('Доступ отозван'), findsOneWidget);
      expect(find.text('iPhone Ивана'), findsNothing);
      await _flushToast(t);
    });

    testWidgets('revoke failure → error toast with «Повторить»', (t) async {
      final client = await _pump(t);
      client.failures['revokeDevice'] = Exception('boom');
      await _openMenuOf(t, 'Pixel 8');
      await t.tap(find.text('Отозвать доступ'));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(AppButton, 'Отозвать'));
      await t.pumpAndSettle();
      expect(find.text('Что-то пошло не так'), findsOneWidget);
      await t.tap(find.text('Повторить'));
      await t.pumpAndSettle();
      expect(client.calls.where((c) => c == 'revokeDevice:d-pixel').length, 2);
      expect(find.text('Доступ отозван'), findsOneWidget);
      await _flushToast(t);
    });

    testWidgets('compact sheet: rename', (t) async {
      final client = await _pump(t, size: GoldenSize.compact);
      await _openMenuOf(t, 'Pixel 8');
      expect(find.byType(SheetAction), findsNWidgets(3));
      expect(find.text('R3VC · 8LQE · 2WJY · T5HD'), findsNWidgets(2));
      await t.tap(find.text('Переименовать'));
      await t.pumpAndSettle();
      expect(find.text('Новое имя устройства'), findsOneWidget);
      await t.enterText(find.byType(TextField), 'Pixel 9');
      await t.pump();
      await t.tap(find.widgetWithText(AppButton, 'Сохранить'));
      await t.pumpAndSettle();
      expect(client.calls, contains('renameDevice:d-pixel'));
      expect(find.text('Pixel 9'), findsOneWidget);
      await _flushToast(t);
    });

    testWidgets('verify fingerprint dialog', (t) async {
      await _pump(t);
      await _openMenuOf(t, 'ThinkPad (Windows)');
      await t.tap(find.text('Сверить отпечаток'));
      await t.pumpAndSettle();
      expect(find.text('Отпечаток «ThinkPad (Windows)»'), findsOneWidget);
      expect(find.text('Отпечаток этого устройства'), findsOneWidget);
      await t.tap(find.text('Закрыть'));
      await t.pumpAndSettle();
      expect(find.text('Отпечаток «ThinkPad (Windows)»'), findsNothing);
    });
  });

  group('S10 goldens', () {
    goldenMatrix('s10_devices', () => const DevicesScreen(),
        overrides: () => fakeOverrides(state: Samples.home()));
    goldenMatrix('s10_devices_unverified', () => const DevicesScreen(),
        overrides: () => fakeOverrides(state: Samples.home(unverified: true)));
    goldenMatrix('s10a_revoke', () => const DevicesScreen(),
        overrides: () => fakeOverrides(state: Samples.home(unverified: true)),
        setup: (t) async {
      await _openMenuOf(t, 'iPhone Ивана');
      await t.tap(find.text('Отозвать доступ'));
      await t.pumpAndSettle();
    });
    goldenMatrix('s10_device_actions', () => const DevicesScreen(),
        sizes: const [GoldenSize.compact],
        overrides: () => fakeOverrides(state: Samples.home()),
        setup: (t) => _openMenuOf(t, 'iPhone Ивана'));
  });
}
