import 'dart:typed_data';

import 'package:buffer_app/l10n/gen/app_localizations.dart';
import 'package:buffer_app/platform/platform_services.dart';
import 'package:buffer_app/state/providers.dart';
import 'package:buffer_app/ui/routes.dart';
import 'package:buffer_app/ui/screens/files/file_drop_area.dart';
import 'package:buffer_app/ui/screens/files/files_screen.dart';
import 'package:buffer_app/ui/screens/files/share_intent_listener.dart';
import 'package:buffer_app/ui/screens/files/share_sheet.dart';
import 'package:buffer_app/ui/screens/home/home_screen.dart';
import 'package:buffer_app/ui/theme/theme.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fakes.dart';
import '../../support/golden.dart';
import '../../support/sample_files.dart';
import '../home/helpers.dart';

PickedFile _f(String name, int size, {bool dir = false}) =>
    PickedFile(path: '/d/$name', name: name, size: size, isDirectory: dir);

/// [FileDropOverlay] for [files] over [screen] (the plan is computed from
/// the live files state, like a real drop).
Widget _over(Widget screen, List<PickedFile>? files, {UploadBlock? block}) =>
    Stack(fit: StackFit.expand, children: [
      screen,
      Consumer(builder: (context, ref, _) {
        final plan = files == null
            ? null
            : planUploads(files, ref.watch(filesStateProvider), block: block);
        return FileDropOverlay(plan: plan, block: block);
      }),
    ]);

List<Override> _o(FakeBufferFiles f, {ClientState? state}) => fakeOverrides(
    client: FakeBufferClient(state ?? Samples.text(), sampleDevice, f));

void main() {
  group('S17 goldens', () {
    final files = [
      _f('report-q3.pdf', (4.2 * mb).round()),
      _f('IMG_2041.jpg', (9.2 * mb).round()),
      _f('photos.zip', (35.2 * mb).round()),
    ];
    const ex = [GoldenSize.expanded];
    goldenMatrix('s17_drop_allowed',
        () => _over(inShell(Routes.home, const HomeScreen()), files),
        sizes: ex,
        scaffold: false,
        overrides: () => _o(sampleFiles(all: false)));
    goldenMatrix(
        's17_drop_too_large',
        () => _over(inShell(Routes.files, const FilesScreen()),
            [_f('trip-4k.mov', (1.4 * gb).round())]),
        sizes: ex,
        scaffold: false,
        overrides: () => _o(sampleFiles(all: false)));
    goldenMatrix(
        's17_drop_partial',
        () => _over(inShell(Routes.files, const FilesScreen()), [
              ...files,
              _f('trip-4k.mov', (1.4 * gb).round()),
              _f('Проект', 0, dir: true),
            ]),
        sizes: ex,
        scaffold: false,
        overrides: () => _o(sampleFiles(all: false)));
    goldenMatrix('s17_drop_hover_waiting_key',
        () => _over(inShell(Routes.home, const HomeScreen()), null,
            block: UploadBlock.waitingKey),
        sizes: ex,
        scaffold: false,
        overrides: () => _o(sampleFiles(all: false)));
  });

  group('S18 goldens', () {
    final shared = [
      _f('IMG_2041.jpg', (9.2 * mb).round()),
      _f('IMG_2042.jpg', (5.6 * mb).round()),
      _f('scan.pdf', (0.9 * mb).round()),
    ];
    Future<void> open(WidgetTester t, List<PickedFile> files) async {
      ShareSheet.show(t.element(find.byType(HomeScreen)), files: files)
          .ignore();
      await t.pumpAndSettle();
    }

    const c = [GoldenSize.compact];
    Widget home() => inShell(Routes.home, const HomeScreen());
    goldenMatrix('s18_share', home,
        sizes: c,
        scaffold: false,
        overrides: () => _o(sampleFiles(all: false)),
        setup: (t) => open(t, shared));
    goldenMatrix('s18_share_too_large', home,
        sizes: c,
        scaffold: false,
        overrides: () => _o(sampleFiles(all: false)),
        setup: (t) => open(t, [
              ...shared.take(2),
              _f('VID_0915.mp4', (1.4 * gb).round())
            ]));
    goldenMatrix('s18_share_quota', home,
        sizes: c,
        scaffold: false,
        overrides: () => _o(sampleFiles(all: false, usedBytes: 2036 * mb)),
        setup: (t) => open(t, shared));
  });

  testWidgets('share sheet sends to the chosen namespace', (t) async {
    final files = FakeBufferFiles(clock: () => sampleNow);
    final client = FakeBufferClient(Samples.text(), sampleDevice, files);
    final fs = MemoryFileSystem()..files['/d/a.pdf'] = Uint8List(5);
    await pumpApp(t, inShell(Routes.home, const HomeScreen()),
        scaffold: false,
        overrides: fakeOverrides(client: client, fileSystem: fs));
    ShareSheet.show(t.element(find.byType(HomeScreen)),
        files: [_f('a.pdf', 5)]).ignore();
    await t.pumpAndSettle();
    await t.tap(find.text('Работа'));
    await t.pump();
    await t.tap(find.text('Отправить'));
    await t.pumpAndSettle();
    expect(client.calls, contains('switchTo:ns-work'));
    expect(files.calls, ['upload']);
    expect(find.byType(ShareSheet), findsNothing);
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('share intents open the sheet', (t) async {
    final intents = MemoryShareIntents();
    final fs = MemoryFileSystem()..files['/c/x.jpg'] = Uint8List(3);
    final nav = GlobalKey<NavigatorState>();
    setViewSize(t, GoldenSize.compact.size);
    await t.pumpWidget(ProviderScope(
      overrides: fakeOverrides(fileSystem: fs, shareIntents: intents),
      child: MaterialApp(
        navigatorKey: nav,
        theme: buildTheme(Brightness.light),
        locale: const Locale('ru'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ShareIntentListener(
            navigatorKey: nav, child: const Scaffold(body: SizedBox())),
      ),
    ));
    intents.push([const SharedPayload.file('/c/x.jpg', mime: 'image/jpeg')]);
    await t.pumpAndSettle();
    expect(find.byType(ShareSheet), findsOneWidget);
    expect(find.text('x.jpg'), findsOneWidget);
    expect(intents.resets, 1);
  });
}
