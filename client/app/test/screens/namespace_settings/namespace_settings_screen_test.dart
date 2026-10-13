import 'package:buffer_app/ui/screens/namespace_settings/namespace_settings_screen.dart';
import 'package:buffer_app/ui/widgets/widgets.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fakes.dart';
import '../../support/golden.dart';

Future<FakeBufferClient> _pump(WidgetTester t,
    {String id = 'ns-family', GoldenSize size = GoldenSize.expanded}) async {
  final client = FakeBufferClient(Samples.home());
  await pumpApp(t, NamespaceSettingsScreen(namespaceId: id),
      size: size.size, overrides: fakeOverrides(client: client));
  return client;
}

Future<void> _flushToast(WidgetTester t) => t.pump(const Duration(seconds: 3));

NamespaceConfig _ns(FakeBufferClient c, String id) =>
    c.state.namespaces.namespaces.firstWhere((n) => n.id == id);

void main() {
  test('shortCert groups the first 8 bytes', () {
    expect(shortCert(sampleCertHex), 'A1F3 9C0E 77B2 D41A …');
  });

  group('S11 namespace settings', () {
    testWidgets('expanded: all rows', (t) async {
      await _pump(t);
      expect(find.text('Настройки «Семья»'), findsOneWidget);
      expect(find.text('family @ clip.home.lan:7443'), findsOneWidget);
      expect(find.text('Название'), findsOneWidget);
      expect(find.text('Семья'), findsOneWidget);
      expect(find.byType(ColorDots), findsOneWidget);
      expect(find.text('clip.home.lan:7443'), findsOneWidget);
      expect(find.text('family'), findsOneWidget);
      expect(find.text('A1F3 9C0E 77B2 D41A …'), findsOneWidget);
      expect(find.text('Закреплён'), findsOneWidget);
      expect(find.text('MacBook Pro Ивана'), findsOneWidget);
      expect(find.text('Выйти'), findsOneWidget);
      expect(find.text('Удалить неймспейс с устройства'), findsOneWidget);
    });

    testWidgets('no pinned cert → «Проверен системой»; needs login → no logout',
        (t) async {
      await _pump(t, id: 'ns-personal');
      expect(find.text('Проверен системой'), findsOneWidget);
      expect(find.text('Выйти'), findsNothing);
    });

    testWidgets('pin migrated to CA mode by the client → «Проверен системой»',
        (t) async {
      final c = await _pump(t);
      expect(find.text('Закреплён'), findsOneWidget);
      // What BufferClient publishes after a CA migration: the pin is gone,
      // no certificate change is reported.
      c.update((s) => s.copyWith(
          certificateChanged: false,
          namespaces: NamespaceListState([
            for (final n in s.namespaces.namespaces)
              n.id == 'ns-family' ? n.copyWith(clearPin: true) : n
          ], s.namespaces.activeId)));
      await t.pump();
      await t.pump();
      expect(find.text('Закреплён'), findsNothing);
      expect(find.text('Проверен системой'), findsOneWidget);
      expect(find.text('A1F3 9C0E 77B2 D41A …'), findsNothing);
    });

    testWidgets('unknown id → not found', (t) async {
      await _pump(t, id: 'nope', size: GoldenSize.compact);
      expect(find.text('Неймспейс не найден'), findsOneWidget);
    });

    testWidgets('rename label', (t) async {
      final c = await _pump(t);
      await t.tap(find.text('Название'));
      await t.pumpAndSettle();
      expect(find.text('Название неймспейса'), findsOneWidget);
      await t.enterText(find.byType(TextField), 'Дом');
      await t.pump();
      await t.tap(find.widgetWithText(AppButton, 'Сохранить'));
      await t.pumpAndSettle();
      expect(c.calls, contains('updateNamespace:ns-family'));
      expect(_ns(c, 'ns-family').label, 'Дом');
      expect(find.text('Настройки «Дом»'), findsOneWidget);
      await _flushToast(t);
    });

    testWidgets('save disabled when unchanged', (t) async {
      final c = await _pump(t);
      await t.tap(find.text('Название'));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(AppButton, 'Сохранить'));
      await t.pumpAndSettle();
      expect(c.calls, isEmpty);
      expect(find.text('Название неймспейса'), findsOneWidget);
    });

    testWidgets('change color', (t) async {
      final c = await _pump(t);
      await t.tap(find.bySemanticsLabel('teal'));
      await t.pumpAndSettle();
      expect(_ns(c, 'ns-family').color, NamespaceColor.teal);
    });

    testWidgets('rename this device', (t) async {
      final c = await _pump(t, size: GoldenSize.compact);
      await t.tap(find.text('Это устройство'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'Мой Mac');
      await t.pump();
      await t.tap(find.widgetWithText(AppButton, 'Сохранить'));
      await t.pumpAndSettle();
      expect(_ns(c, 'ns-family').deviceName, 'Мой Mac');
      await _flushToast(t);
    });

    testWidgets('logout', (t) async {
      final c = await _pump(t);
      await t.tap(find.text('Выйти'));
      await t.pumpAndSettle();
      expect(c.calls, ['logout']);
      expect(find.text('Вы вышли из неймспейса'), findsOneWidget);
      expect(find.text('Выйти'), findsNothing);
      await _flushToast(t);
    });

    testWidgets('logout of a non-active namespace switches first', (t) async {
      final c = await _pump(t, id: 'ns-work');
      await t.tap(find.text('Выйти'));
      await t.pumpAndSettle();
      expect(c.calls, ['switchTo:ns-work', 'logout']);
      await _flushToast(t);
    });

    testWidgets('remove with danger confirm', (t) async {
      final c = await _pump(t, id: 'ns-work');
      await t.tap(find.text('Удалить неймспейс с устройства'));
      await t.pumpAndSettle();
      expect(find.text('Удалить «Работа» с этого устройства?'), findsOneWidget);
      await t.tap(find.widgetWithText(AppButton, 'Удалить'));
      await t.pumpAndSettle();
      expect(c.calls, ['removeNamespace:ns-work']);
      expect(find.text('Неймспейс удалён с устройства'), findsOneWidget);
      await _flushToast(t);
    });

    testWidgets('remove cancelled', (t) async {
      final c = await _pump(t);
      await t.tap(find.text('Удалить неймспейс с устройства'));
      await t.pumpAndSettle();
      await t.tap(find.text('Отмена'));
      await t.pumpAndSettle();
      expect(c.calls, isEmpty);
    });
  });

  group('S11 goldens', () {
    goldenMatrix('s11_namespace_settings',
        () => const NamespaceSettingsScreen(namespaceId: 'ns-family'),
        overrides: () => fakeOverrides(state: Samples.home()));
    goldenMatrix('s11_remove_confirm',
        () => const NamespaceSettingsScreen(namespaceId: 'ns-family'),
        overrides: () => fakeOverrides(state: Samples.home()),
        setup: (t) async {
      await t.tap(find.text('Удалить неймспейс с устройства'));
      await t.pumpAndSettle();
    });
  });
}
