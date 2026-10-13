import 'dart:typed_data';

import 'package:buffer_app/platform/platform_services.dart';
import 'package:buffer_app/ui/routes.dart';
import 'package:buffer_app/ui/screens/files/file_details.dart';
import 'package:buffer_app/ui/screens/files/files_screen.dart';
import 'package:buffer_app/ui/shell/bottom_nav.dart';
import 'package:buffer_app/ui/widgets/widgets.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fakes.dart';
import '../../support/golden.dart';
import '../../support/sample_files.dart';
import '../home/helpers.dart';

Widget _files() => inShell(Routes.files, const FilesScreen());

FakeBufferClient _client(FakeBufferFiles files) =>
    FakeBufferClient(Samples.text(), sampleDevice, files);

void main() {
  group('S16 goldens', () {
    goldenMatrix('s16_files', _files,
        scaffold: false,
        overrides: () => fakeOverrides(client: _client(sampleFiles())));
    goldenMatrix('s16_files_quota_low', _files,
        scaffold: false,
        overrides: () => fakeOverrides(
            client: _client(sampleFiles(usedBytes: 1960 * mb))));
    goldenMatrix('s16_files_empty', _files,
        scaffold: false,
        overrides: () => fakeOverrides(
            client: _client(FakeBufferFiles(clock: () => sampleNow))));
  });

  group('S16 feed', () {
    testWidgets('shows day groups, states and the quota', (t) async {
      await pumpApp(t, _files(),
          size: const Size(1280, 1400),
          scaffold: false,
          overrides: fakeOverrides(client: _client(sampleFiles())));
      expect(find.text('Файлы · Семья'), findsOneWidget);
      expect(find.text('СЕГОДНЯ'), findsOneWidget);
      expect(find.text('ВЧЕРА'), findsOneWidget);
      expect(find.text('ПН, 21 СЕНТЯБРЯ'), findsOneWidget);
      expect(find.byType(FileTile), findsNWidgets(9));
      expect(find.text('Зашифрованный файл'), findsOneWidget);
      expect(find.textContaining('Срок хранения истёк'), findsOneWidget);
      expect(find.textContaining('удалится через 3 ч'), findsOneWidget);
      expect(find.textContaining('Отправка 62 %'), findsOneWidget);
      expect(find.textContaining('Прервано на 22 МБ из 64 МБ'), findsOneWidget);
      expect(find.text('Не удалось отправить'), findsNothing); // rich text
      expect(find.textContaining('1,2 ГБ'), findsWidgets);
    });

    testWidgets('«Скачать» downloads to the default folder', (t) async {
      final files = sampleFiles(all: false);
      await pumpApp(t, _files(),
          size: GoldenSize.expanded.size,
          scaffold: false,
          overrides: fakeOverrides(client: _client(files)));
      await t.tap(find.text('Скачать'));
      await t.pumpAndSettle();
      expect(files.calls, ['download']);
      expect(files.storage.files.keys, ['/Downloads/Remote Buffer/report-q3.pdf']);
      await t.pump(const Duration(seconds: 6));
    });

    testWidgets('a download deleted outside the app offers «Скачать» again',
        (t) async {
      final files = sampleFiles(all: false);
      const path = '/Downloads/Remote Buffer/beach.jpg';
      final fs = MemoryFileSystem()..missing.add(path);
      await pumpApp(t, _files(),
          size: GoldenSize.expanded.size,
          scaffold: false,
          overrides: fakeOverrides(client: _client(files), fileSystem: fs));
      await t.pumpAndSettle();
      final beach = find.ancestor(
          of: find.text('beach.jpg'), matching: find.byType(FileTile));
      Finder inBeach(String text) =>
          find.descendant(of: beach, matching: find.text(text));
      expect(inBeach('Открыть'), findsNothing);
      expect(inBeach('Скачать'), findsOneWidget);
      await t.tap(inBeach('Скачать'));
      await t.pumpAndSettle();
      expect(files.calls, contains('download'));
      expect(files.storage.files.keys, [path], reason: 'same name again');
      fs.missing.remove(path);
      expect(inBeach('Открыть'), findsOneWidget);
      await t.pump(const Duration(seconds: 6));
    });

    testWidgets('«Отправить файл» uploads the picked files', (t) async {
      final files = FakeBufferFiles(clock: () => sampleNow);
      final fs = MemoryFileSystem()
        ..files['/a/x.pdf'] = Uint8List(10)
        ..picks = [
          const PickedFile(path: '/a/x.pdf', name: 'x.pdf', size: 10)
        ];
      await pumpApp(t, _files(),
          size: GoldenSize.compact.size,
          scaffold: false,
          overrides: fakeOverrides(client: _client(files), fileSystem: fs));
      expect(find.text('Файлов пока нет'), findsOneWidget);
      await t.tap(find.text('Отправить файл'));
      await t.pumpAndSettle();
      // Sent → the source is released (deletes temporary picker copies).
      expect(fs.calls, ['pickFiles', 'release:/a/x.pdf']);
      expect(files.calls, ['upload']);
      expect(find.text('x.pdf'), findsOneWidget);
      await t.pump(const Duration(seconds: 6));
    });

    testWidgets('opening S16 clears the new-files badge', (t) async {
      final files = sampleFiles(all: false);
      final client = _client(files);
      await pumpApp(t, inShell(Routes.home, const SizedBox()),
          size: GoldenSize.compact.size,
          scaffold: false,
          overrides: fakeOverrides(client: client));
      await t.pump();
      expect(find.byType(CountBadge), findsOneWidget);
      await pumpApp(t, _files(),
          size: GoldenSize.compact.size,
          scaffold: false,
          overrides: fakeOverrides(client: client));
      await t.pump();
      await t.pump();
      expect(find.byType(CountBadge), findsNothing);
    });

    testWidgets('delete asks for confirmation', (t) async {
      final files = sampleFiles(all: false);
      await pumpApp(t, _files(),
          size: GoldenSize.compact.size,
          scaffold: false,
          overrides: fakeOverrides(client: _client(files)));
      await t.tap(find.text('report-q3.pdf'));
      await t.pumpAndSettle();
      expect(find.byType(FileDetails), findsOneWidget);
      await t.tap(find.text('Удалить у всех'));
      await t.pumpAndSettle();
      expect(find.text('Удалить «report-q3.pdf» у всех?'), findsOneWidget);
      await t.tap(find.text('Удалить у всех').last);
      await t.pumpAndSettle();
      expect(files.calls, ['delete']);
      expect(find.text('report-q3.pdf'), findsNothing);
      await t.pump(const Duration(seconds: 6));
    });
  });

  testWidgets('«Файлы» tab is hidden for servers without files', (t) async {
    final files = FakeBufferFiles(
        initial: const FilesState(supported: false), clock: () => sampleNow);
    await pumpApp(t, inShell(Routes.home, const SizedBox()),
        size: GoldenSize.compact.size,
        scaffold: false,
        overrides: fakeOverrides(client: _client(files)));
    expect(find.text('Файлы'), findsNothing);
    expect(find.text('История'), findsOneWidget);
  });
}
