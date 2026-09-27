import 'package:buffer_app/l10n/gen/app_localizations.dart';
import 'package:buffer_app/ui/routes.dart';
import 'package:buffer_app/ui/screens/welcome/welcome_screen.dart';
import 'package:buffer_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../../support/fakes.dart';
import '../../support/golden.dart';

void main() {
  goldenMatrix('s01_welcome', () => WelcomeScreen(onHowToServer: () {}),
      overrides: () => fakeOverrides(state: Samples.welcome));

  testWidgets('compact: short texts, platforms bullet', (t) async {
    await pumpApp(t, const WelcomeScreen());
    expect(find.text('Общий буфер обмена'), findsOneWidget);
    expect(find.text('Сквозное шифрование AES-256'), findsOneWidget);
    expect(find.text('Телефон, Mac, Windows, Linux'), findsOneWidget);
    expect(find.text('Добавить неймспейс'), findsOneWidget);
    expect(find.text('Как поднять свой сервер'), findsNothing);
  });

  testWidgets('expanded: long texts, macOS hotkeys, link', (t) async {
    var tapped = false;
    await pumpApp(t, WelcomeScreen(onHowToServer: () => tapped = true),
        size: const Size(1280, 800));
    expect(find.text('Сквозное шифрование AES-256, сервер не видит данные'),
        findsOneWidget);
    expect(find.text('Работает с обычными ⌘C / ⌘V'), findsOneWidget);
    await t.tap(find.text('Как поднять свой сервер →'));
    expect(tapped, isTrue);
  });

  testWidgets('«Добавить неймспейс» opens /add', (t) async {
    setViewSize(t, const Size(390, 844));
    final router = GoRouter(initialLocation: Routes.welcome, routes: [
      GoRoute(path: Routes.welcome, builder: (_, _) => const WelcomeScreen()),
      GoRoute(
          path: Routes.add,
          builder: (_, _) => const Scaffold(body: Text('ADD PAGE'))),
    ]);
    await t.pumpWidget(ProviderScope(
      overrides: fakeOverrides(state: Samples.welcome),
      child: MaterialApp.router(
        theme: buildTheme(Brightness.light),
        locale: const Locale('ru'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: router,
      ),
    ));
    await t.tap(find.byKey(const ValueKey('welcome-add')));
    await t.pumpAndSettle();
    expect(find.text('ADD PAGE'), findsOneWidget);
  });
}
