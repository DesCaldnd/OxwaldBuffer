import 'package:buffer_app/state/providers.dart';
import 'package:buffer_app/ui/app_router.dart';
import 'package:buffer_app/ui/buffer_app.dart';
import 'package:buffer_app/ui/routes.dart';
import 'package:buffer_app/ui/shell/adaptive_shell.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fakes.dart';
import '../../support/golden.dart';

/// Screen inside the real adaptive frame (bottom nav / sidebar + panel),
/// without a router — for goldens and non-navigating widget tests.
Widget inShell(String location, Widget child) =>
    AdaptiveShell(location: location, child: child);

/// Full app (router + shell) on [location], light theme.
Widget fullApp(FakeBufferClient client,
        {String location = Routes.home, AppSettings? settings}) =>
    ProviderScope(
      overrides: [
        ...fakeOverrides(
            client: client,
            settings: settings ?? const AppSettings(themeMode: ThemeMode.light)),
        initialLocationProvider.overrideWithValue(location),
      ],
      child: const BufferApp(),
    );

/// Pumps [fullApp] at [size].
Future<void> pumpFull(WidgetTester t, FakeBufferClient client,
    {Size size = const Size(390, 844),
    String location = Routes.home,
    AppSettings? settings}) async {
  setViewSize(t, size);
  await t.pumpWidget(fullApp(client, location: location, settings: settings));
  await t.pumpAndSettle();
}

/// Decodes every `Image` on screen so goldens show real pixels.
Future<void> decodeImages(WidgetTester t) async {
  await t.runAsync(() async {
    for (final e in find.byType(Image).evaluate()) {
      await precacheImage((e.widget as Image).image, e);
    }
  });
  await t.pump();
}

/// Lets toasts (2.5 s) and success flashes (1.2 s) expire.
Future<void> drainTimers(WidgetTester t) async {
  await t.pump(const Duration(seconds: 3));
  await t.pump(const Duration(seconds: 3));
}

/// Client state with the given history (current = first).
ClientState withHistory(List<HistoryItem> h) => Samples.home(history: h);
