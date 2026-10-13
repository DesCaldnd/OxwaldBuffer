import 'package:buffer_app/platform/platform_services.dart';
import 'package:buffer_app/ui/routes.dart';
import 'package:buffer_app/ui/screens/files/file_details.dart';
import 'package:buffer_app/ui/screens/files/files_screen.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fakes.dart';
import '../../support/golden.dart';
import '../../support/sample_files.dart';
import '../home/helpers.dart';

Widget _files() => inShell(Routes.files, const FilesScreen());

Future<void> _open(WidgetTester t, String name) async {
  await t.tap(find.text(name));
  await t.pumpAndSettle();
}

List<Override> _o(FakeBufferFiles f, {MemoryFileSystem? fs}) => fakeOverrides(
    client: FakeBufferClient(Samples.text(), sampleDevice, f), fileSystem: fs);

void main() {
  group('S19 goldens', () {
    goldenMatrix('s19_file_details', _files,
        scaffold: false,
        overrides: () => _o(sampleFiles(all: false)),
        setup: (t) => _open(t, 'report-q3.pdf'));
    goldenMatrix('s19_file_downloaded', _files,
        scaffold: false,
        overrides: () => _o(sampleFiles(all: false)),
        setup: (t) => _open(t, 'beach.jpg'));
    goldenMatrix('s19_file_no_key', _files,
        scaffold: false,
        overrides: () => _o(sampleFiles()),
        setup: (t) async {
          await t.scrollUntilVisible(find.text('Зашифрованный файл'), 200,
              scrollable: find.byType(Scrollable).last);
          await _open(t, 'Зашифрованный файл');
        });
    goldenMatrix('s19_delete_confirm', _files,
        scaffold: false,
        overrides: () => _o(sampleFiles(all: false)),
        sizes: const [GoldenSize.expanded],
        setup: (t) async {
          await _open(t, 'report-q3.pdf');
          await t.tap(find.text('Удалить у всех'));
          await t.pumpAndSettle();
        });
  });

  testWidgets('desktop dialog: «Скачать в…» uses the save dialog',
      (t) async {
    final f = sampleFiles(all: false);
    final fs = MemoryFileSystem()..saveLocation = '/Users/me/r.pdf';
    await pumpApp(t, _files(),
        size: GoldenSize.expanded.size,
        scaffold: false,
        overrides: _o(f, fs: fs));
    await _open(t, 'report-q3.pdf');
    expect(find.byType(FileDetails), findsOneWidget);
    expect(find.text('Сохранится в'), findsOneWidget);
    await t.tap(find.text('Скачать в…').last);
    await t.pumpAndSettle();
    expect(fs.calls, contains('chooseSaveLocation:report-q3.pdf'));
    expect(f.storage.files.keys, ['/Users/me/r.pdf']);
    // The dialog follows the item: now downloaded.
    expect(find.text('Скачан в'), findsOneWidget);
    await t.tap(find.text('Открыть').last);
    await t.pumpAndSettle();
    expect(fs.calls, contains('open:/Users/me/r.pdf'));
    await t.pump(const Duration(seconds: 6));
  });

  for (final size in [GoldenSize.expanded, GoldenSize.compact]) {
    testWidgets('a copy deleted outside the app: no «Скачан в», «Скачать» '
        '(${size.name})', (t) async {
      final f = sampleFiles(all: false);
      const path = '/Downloads/Remote Buffer/beach.jpg';
      final fs = MemoryFileSystem();
      await pumpApp(t, _files(),
          size: size.size, scaffold: false, overrides: _o(f, fs: fs));
      await t.pumpAndSettle();
      // Deleted while the feed was already showing it as downloaded.
      fs.missing.add(path);
      await _open(t, 'beach.jpg');
      expect(find.byType(FileDetails), findsOneWidget);
      expect(find.textContaining('Скачан в'), findsNothing);
      expect(find.text('Открыть'), findsNothing);
      await t.tap(find.text('Скачать').last);
      await t.pumpAndSettle();
      expect(f.storage.files.keys, [path], reason: 'same name again');
      // The dialog follows the item (the sheet closes on «Скачать»).
      if (size == GoldenSize.expanded) {
        expect(find.textContaining('Скачан в'), findsOneWidget);
      }
      await t.pump(const Duration(seconds: 6));
    });
  }

  testWidgets('«Открыть» of an executable asks first', (t) async {
    final f = FakeBufferFiles(clock: () => sampleNow)
      ..addRemote('setup.exe', [1]);
    final fs = MemoryFileSystem()..saveLocation = '/Users/me/setup.exe';
    await pumpApp(t, _files(),
        size: GoldenSize.expanded.size,
        scaffold: false,
        overrides: _o(f, fs: fs));
    await _open(t, 'setup.exe');
    await t.tap(find.text('Скачать в…').last);
    await t.pumpAndSettle();
    await t.tap(find.text('Открыть').last);
    await t.pumpAndSettle();
    expect(find.text('Открыть этот файл?'), findsOneWidget);
    expect(fs.calls, isNot(contains('open:/Users/me/setup.exe')));
    await t.tap(find.text('Отмена').last);
    await t.pumpAndSettle();
    expect(fs.calls, isNot(contains('open:/Users/me/setup.exe')));
    await t.tap(find.text('Открыть').last);
    await t.pumpAndSettle();
    await t.tap(find.text('Всё равно открыть'));
    await t.pumpAndSettle();
    expect(fs.calls, contains('open:/Users/me/setup.exe'));
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('no key: download disabled, delete available', (t) async {
    final f = FakeBufferFiles(clock: () => sampleNow)
      ..addRemote('x', [1], status: FileItemStatus.noKey);
    await pumpApp(t, _files(),
        size: GoldenSize.compact.size, scaffold: false, overrides: _o(f));
    await _open(t, 'Зашифрованный файл');
    expect(find.textContaining('Нет ключа для этого файла.'), findsOneWidget);
    await t.tap(find.text('Скачать'));
    await t.pumpAndSettle();
    expect(f.calls, isEmpty);
    expect(find.text('Удалить у всех'), findsOneWidget);
  });
}
