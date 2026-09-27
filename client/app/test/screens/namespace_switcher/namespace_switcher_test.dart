import 'package:buffer_app/l10n/gen/app_localizations.dart';
import 'package:buffer_app/ui/routes.dart';
import 'package:buffer_app/ui/screens/namespace_switcher/namespace_switcher_sheet.dart';
import 'package:buffer_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../../support/fakes.dart';
import '../../support/golden.dart';
import '../add_namespace/helpers.dart';

Widget _host() => const OpenOnStart(open: NamespaceSwitcherSheet.show);

Future<void> _settle(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 500));
  await t.pump(const Duration(milliseconds: 500));
}

void main() {
  goldenMatrix('s06_switcher', _host,
      sizes: const [GoldenSize.compact, GoldenSize.medium, GoldenSize.expanded],
      overrides: () => fakeOverrides(state: Samples.text()),
      setup: _settle);

  testWidgets('compact sheet: tiles, check, needs-login, add, manage',
      (t) async {
    await pumpApp(t, _host(), overrides: fakeOverrides(state: Samples.text()));
    await _settle(t);
    expect(find.text('Неймспейсы'), findsOneWidget);
    expect(find.text('Семья'), findsOneWidget);
    expect(find.text('Работа'), findsOneWidget);
    expect(find.text('Личное'), findsOneWidget);
    expect(find.text('Требуется вход'), findsOneWidget);
    expect(find.text('team-dev · buffer.acme.io'), findsOneWidget);
    expect(find.text('Добавить неймспейс'), findsOneWidget);
    expect(find.text('Управлять неймспейсами'), findsOneWidget);
  });

  testWidgets('tap a namespace switches and closes', (t) async {
    final client = FakeBufferClient(Samples.text());
    await pumpApp(t, _host(), overrides: fakeOverrides(client: client));
    await _settle(t);
    await t.tap(find.byKey(const ValueKey('switch-ns-work')));
    await _settle(t);
    expect(client.calls, contains('switchTo:ns-work'));
    expect(find.byType(NamespaceSwitcherSheet), findsNothing);
  });

  testWidgets('tap the active namespace only closes', (t) async {
    final client = FakeBufferClient(Samples.text());
    await pumpApp(t, _host(), overrides: fakeOverrides(client: client));
    await _settle(t);
    await t.tap(find.byKey(const ValueKey('switch-ns-family')));
    await _settle(t);
    expect(client.calls, isEmpty);
    expect(find.byType(NamespaceSwitcherSheet), findsNothing);
  });

  testWidgets('medium popover: caption, name-only, «Добавить»', (t) async {
    await pumpApp(t, _host(),
        size: const Size(800, 800),
        overrides: fakeOverrides(state: Samples.text()));
    await _settle(t);
    expect(find.text('НЕЙМСПЕЙСЫ'), findsOneWidget);
    expect(find.text('team-dev'), findsOneWidget);
    expect(find.text('Добавить'), findsOneWidget);
    expect(find.text('Управлять неймспейсами'), findsNothing);
  });

  testWidgets('«Добавить неймспейс» pushes /add', (t) async {
    setViewSize(t, const Size(390, 844));
    final router = GoRouter(routes: [
      GoRoute(path: Routes.home, builder: (_, _) => Scaffold(body: _host())),
      GoRoute(
          path: Routes.add,
          builder: (_, _) => const Scaffold(body: Text('ADD PAGE'))),
    ]);
    await t.pumpWidget(ProviderScope(
      overrides: fakeOverrides(state: Samples.text()),
      child: MaterialApp.router(
        theme: buildTheme(Brightness.light),
        locale: const Locale('ru'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: router,
      ),
    ));
    await _settle(t);
    await t.tap(find.text('Добавить неймспейс'));
    await _settle(t);
    expect(find.text('ADD PAGE'), findsOneWidget);
  });
}
