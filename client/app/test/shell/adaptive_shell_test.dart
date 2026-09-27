import 'package:buffer_app/state/settings.dart';
import 'package:buffer_app/ui/app_router.dart';
import 'package:buffer_app/ui/buffer_app.dart';
import 'package:buffer_app/ui/routes.dart';
import 'package:buffer_app/ui/shell/bottom_nav.dart';
import 'package:buffer_app/ui/shell/nav_rail.dart';
import 'package:buffer_app/ui/shell/sidebar.dart';
import 'package:buffer_app/ui/screens/app_settings/app_settings_screen.dart';
import 'package:buffer_app/ui/screens/devices/devices_screen.dart';
import 'package:buffer_app/ui/screens/history/history_panel.dart';
import 'package:buffer_app/ui/screens/history/history_screen.dart';
import 'package:buffer_app/ui/screens/home/home_screen.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';
import '../support/golden.dart';

Widget _app(
        {ClientState? state,
        String location = Routes.home,
        FakeBufferClient? client,
        ThemeMode theme = ThemeMode.light}) =>
    ProviderScope(
      overrides: [
        ...fakeOverrides(
            state: state, client: client, settings: AppSettings(themeMode: theme)),
        initialLocationProvider.overrideWithValue(location),
      ],
      child: const BufferApp(),
    );

Future<void> _pump(WidgetTester t, Size size, Widget app) async {
  setViewSize(t, size);
  await t.pumpWidget(app);
  await t.pumpAndSettle();
}

void main() {
  testWidgets('compact: bottom nav switches tabs', (t) async {
    await _pump(t, GoldenSize.compact.size, _app());
    expect(find.byType(BottomNav), findsOneWidget);
    expect(find.byType(Sidebar), findsNothing);
    expect(find.byType(HomeScreen), findsOneWidget);
    await t.tap(find.text('История'));
    await t.pumpAndSettle();
    expect(find.byType(HistoryScreen), findsOneWidget);
    await t.tap(find.text('Устройства'));
    await t.pumpAndSettle();
    expect(find.byType(DevicesScreen), findsOneWidget);
  });

  testWidgets('medium: navigation rail', (t) async {
    await _pump(t, GoldenSize.medium.size, _app());
    expect(find.byType(NavRail), findsOneWidget);
    expect(find.byType(HistoryPanel), findsNothing);
  });

  testWidgets('expanded: sidebar + history panel on home only', (t) async {
    await _pump(t, GoldenSize.expanded.size, _app());
    expect(find.byType(Sidebar), findsOneWidget);
    expect(find.byType(HistoryPanel), findsOneWidget);
    expect(find.text('Семья'), findsWidgets);
    await t.tap(find.text('Настройки'));
    await t.pumpAndSettle();
    expect(find.byType(AppSettingsScreen), findsOneWidget);
    expect(find.byType(HistoryPanel), findsNothing);
  });

  testWidgets('sidebar tap switches namespace', (t) async {
    final client = FakeBufferClient();
    await _pump(t, GoldenSize.expanded.size, _app(client: client));
    await t.tap(find.text('Работа'));
    await t.pumpAndSettle();
    expect(client.calls, contains('switchTo:ns-work'));
  });

  testWidgets('no namespaces redirects to welcome', (t) async {
    await _pump(t, GoldenSize.compact.size, _app(state: Samples.welcome));
    expect(find.text('Общий буфер обмена'), findsOneWidget);
  });

  testWidgets('session problem opens S13', (t) async {
    await _pump(t, GoldenSize.expanded.size, _app(state: Samples.sessionExpired()));
    expect(find.text('Требуется повторный вход'), findsOneWidget);
  });

  for (final size in GoldenSize.values) {
    for (final theme in [ThemeMode.light, ThemeMode.dark]) {
      final name = 'shell_home_${size.name}_${theme.name}';
      testWidgets('golden $name', (t) async {
        await _pump(t, size.size, _app(theme: theme));
        await expectLater(find.byType(BufferApp), matchesGoldenFile('goldens/$name.png'));
      }, tags: ['golden']);
    }
  }
}
