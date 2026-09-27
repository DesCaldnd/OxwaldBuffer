import 'dart:convert';

import 'package:buffer_app/l10n/gen/app_localizations.dart';
import 'package:buffer_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

/// Golden viewport sizes (DESIGN.md §7).
enum GoldenSize {
  compact(Size(390, 844)),
  medium(Size(800, 800)),
  expanded(Size(1280, 800));

  const GoldenSize(this.size);
  final Size size;
}

var _fontsLoaded = false;

/// Loads every font of FontManifest.json (Inter, JetBrains Mono, Lucide,
/// MaterialIcons) so goldens show real glyphs instead of Ahem boxes.
/// Called once from test/flutter_test_config.dart.
Future<void> loadAppFonts() async {
  if (_fontsLoaded) return;
  _fontsLoaded = true;
  final manifest = jsonDecode(await rootBundle.loadString('FontManifest.json'))
      as List<dynamic>;
  for (final f in manifest.cast<Map<String, dynamic>>()) {
    final loader = FontLoader(f['family'] as String);
    for (final a in (f['fonts'] as List).cast<Map<String, dynamic>>()) {
      loader.addFont(rootBundle.load(a['asset'] as String));
    }
    await loader.load();
  }
}

/// MaterialApp with the Buffer theme, ru locale, no animations, and a
/// ProviderScope with [overrides] (default: [fakeOverrides]).
Widget testApp(
  Widget child, {
  List<Override>? overrides,
  Brightness brightness = Brightness.light,
  Locale locale = const Locale('ru'),
  bool scaffold = true,
}) =>
    ProviderScope(
      overrides: overrides ?? fakeOverrides(),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildTheme(brightness),
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, w) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: w!),
        home: scaffold ? Scaffold(body: child) : child,
      ),
    );

/// Sets the physical size of the test view (DPR 1) and resets it on
/// teardown.
void setViewSize(WidgetTester t, Size size) {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

/// Pumps [child] in [testApp] at [size].
Future<void> pumpApp(
  WidgetTester t,
  Widget child, {
  Size size = const Size(390, 844),
  List<Override>? overrides,
  Brightness brightness = Brightness.light,
  bool scaffold = true,
}) async {
  setViewSize(t, size);
  await t.pumpWidget(testApp(child,
      overrides: overrides, brightness: brightness, scaffold: scaffold));
  await t.pump();
}

/// Declares one golden test per size × theme:
/// `goldens/<name>_<size>_<light|dark>.png` (DESIGN.md §5 naming, e.g.
/// `s05_home_text` → `s05_home_text_expanded_light.png`).
///
/// [builder] returns the widget under test; [overrides] builds fresh
/// provider overrides per test (default [fakeOverrides]); [setup] runs
/// after the first pump (open a dialog, tap…).
void goldenMatrix(
  String name,
  Widget Function() builder, {
  List<Override> Function()? overrides,
  List<GoldenSize> sizes = const [GoldenSize.compact, GoldenSize.expanded],
  List<Brightness> themes = const [Brightness.light, Brightness.dark],
  bool scaffold = true,
  Future<void> Function(WidgetTester t)? setup,
}) {
  for (final s in sizes) {
    for (final b in themes) {
      final file = '${name}_${s.name}_${b.name}';
      testWidgets('golden $file', (t) async {
        await pumpApp(t, builder(),
            size: s.size,
            overrides: overrides?.call(),
            brightness: b,
            scaffold: scaffold);
        if (setup != null) await setup(t);
        await t.pump(const Duration(milliseconds: 50));
        await expectLater(
            find.byType(MaterialApp), matchesGoldenFile('goldens/$file.png'));
      }, tags: ['golden']);
    }
  }
}

/// Golden of a component gallery at a fixed [size] in both themes:
/// `goldens/<name>_<light|dark>.png`.
void componentGolden(String name, Widget Function() builder,
    {Size size = const Size(480, 400), List<Override> Function()? overrides}) {
  for (final b in Brightness.values) {
    testWidgets('golden ${name}_${b.name}', (t) async {
      await pumpApp(
          t,
          Padding(
              padding: const EdgeInsets.all(16),
              child: SingleChildScrollView(child: builder())),
          size: size,
          overrides: overrides?.call(),
          brightness: b);
      await t.pump(const Duration(milliseconds: 50));
      await expectLater(find.byType(MaterialApp),
          matchesGoldenFile('goldens/${name}_${b.name}.png'));
    }, tags: ['golden']);
  }
}
