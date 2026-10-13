import 'dart:convert';
import 'dart:typed_data';

import 'package:buffer_app/platform/platform_services.dart';
import 'package:buffer_app/state/providers.dart';
import 'package:buffer_app/ui/widgets/file_tile.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';

const _mb = 1 << 20;

PickedFile _f(String name, int size, {bool dir = false}) =>
    PickedFile(path: '/src/$name', name: name, size: size, isDirectory: dir);

void main() {
  group('planUploads', () {
    const s = FilesState(
        supported: true,
        maxFileBytes: 100 * _mb,
        quota: FilesQuota(usedBytes: 1900 * _mb, quotaBytes: 2000 * _mb));

    test('accepts files within size and quota', () {
      final p = planUploads([_f('a.pdf', 10 * _mb), _f('b.jpg', 20 * _mb)], s);
      expect(p.allowed, isTrue);
      expect(p.partial, isFalse);
      expect(p.accepted, hasLength(2));
      expect(p.totalBytes, 30 * _mb);
      expect(p.freeBytes, 100 * _mb);
    });

    test('rejects too large, folders and what exceeds the free quota', () {
      final p = planUploads([
        _f('big.mov', 101 * _mb),
        _f('dir', 0, dir: true),
        _f('a.zip', 60 * _mb),
        _f('b.zip', 60 * _mb),
      ], s);
      expect(p.partial, isTrue);
      expect([for (final i in p.items) i.issue], [
        UploadIssue.tooLarge,
        UploadIssue.folder,
        null,
        UploadIssue.quota,
      ]);
      expect(p.acceptedBytes, 60 * _mb);
    });

    test('a block rejects everything', () {
      final p = planUploads([_f('a', 1)], s, block: UploadBlock.waitingKey);
      expect(p.allowed, isFalse);
      expect(p.accepted, isEmpty);
    });

    test('unknown quota and limit accept anything', () {
      final p = planUploads(
          [_f('a', 5000 * _mb)], const FilesState(supported: true));
      expect(p.allowed, isTrue);
      expect(p.freeBytes, -1);
    });
  });

  group('FileActions', () {
    late FakeBufferClient client;
    late MemoryFileSystem fs;
    late ProviderContainer c;

    setUp(() {
      client = FakeBufferClient(Samples.text());
      fs = MemoryFileSystem();
      c = ProviderContainer(
          overrides: fakeOverrides(client: client, fileSystem: fs));
      addTearDown(c.dispose);
      c.read(filesStateProvider);
    });

    test('pickAndUpload uploads the picked files', () async {
      fs.files['/src/a.pdf'] = Uint8List(1000);
      fs.picks = [_f('a.pdf', 1000)];
      final r = await c.read(fileActionsProvider).pickAndUpload();
      expect(r?.ok, isTrue);
      expect(r?.message, ActionMessage.filesSending);
      expect(r?.args['n'], 1);
      await pumpEventQueue();
      expect(client.files.calls, ['upload']);
      final item = client.files.state.items.single;
      expect(item.name, 'a.pdf');
      expect(item.fromSelf, isTrue);
    });

    test('cancelled picker reports nothing', () async {
      expect(await c.read(fileActionsProvider).pickAndUpload(), isNull);
      expect(client.files.calls, isEmpty);
    });

    test('too large file is not uploaded', () async {
      final r = await c
          .read(fileActionsProvider)
          .uploadFiles([_f('huge.mov', 200 * _mb)]);
      expect(r.ok, isFalse);
      expect(r.message, ActionMessage.fileTooLarge);
      expect(r.args['max'], 100 * _mb);
      expect(client.files.calls, isEmpty);
    });

    test('download goes to the default folder', () async {
      final item = client.files.addRemote('r.pdf', [1, 2, 3]);
      final r = await c.read(fileActionsProvider).download(item);
      expect(r, isNull);
      expect(client.files.storage.files.keys, ['/Downloads/Remote Buffer/r.pdf']);
      expect(fs.calls, contains('ensureDirectory:/Downloads/Remote Buffer'));
    });

    test('download uses the folder from settings', () async {
      await c.read(settingsProvider.notifier).setDownloadDirectory('/x');
      final item = client.files.addRemote('r.pdf', [1]);
      await c.read(fileActionsProvider).download(item);
      expect(client.files.storage.files.keys, ['/x/r.pdf']);
    });

    test('«Скачать в…» on desktop asks for a path', () async {
      fs.saveLocation = '/Users/me/report.pdf';
      final item = client.files.addRemote('r.pdf', [1]);
      await c.read(fileActionsProvider).download(item, choose: true);
      expect(fs.calls, contains('chooseSaveLocation:r.pdf'));
      expect(client.files.storage.files.keys, ['/Users/me/report.pdf']);
    });

    test('«Всегда спрашивать» makes «Скачать» ask', () async {
      await c.read(settingsProvider.notifier).setAskWhereToSave(true);
      final item = client.files.addRemote('r.pdf', [1]);
      final r = await c.read(fileActionsProvider).download(item);
      expect(r, isNull); // cancelled dialog
      expect(fs.calls, contains('chooseSaveLocation:r.pdf'));
      expect(client.files.calls, isEmpty);
    });

    test('mobile «Скачать в…» downloads to scratch and exports', () async {
      final mfs = MemoryFileSystem(desktop: false);
      final c2 = ProviderContainer(
          overrides: fakeOverrides(
              client: client, fileSystem: mfs, desktop: false));
      addTearDown(c2.dispose);
      c2.read(downloadedFilesProvider);
      final item = client.files.addRemote('r.pdf', [1]);
      final r = await c2.read(fileActionsProvider).download(item, choose: true);
      expect(r?.message, ActionMessage.fileSaved);
      expect(mfs.calls, contains('export:/tmp/r.pdf:r.pdf'));
      expect(mfs.calls, contains('delete:/tmp/r.pdf'));
      await pumpEventQueue();
      // The deleted scratch copy does not count as downloaded.
      expect(c2.read(downloadedFilesProvider), isEmpty);
      expect(client.files.state.byId(item.id)!.transfer, isNull);
    });

    test('mobile «Скачать в…» deletes the scratch copy when export fails',
        () async {
      final mfs = MemoryFileSystem(desktop: false)
        ..exportError = StateError('SAF failed');
      final c2 = ProviderContainer(
          overrides: fakeOverrides(
              client: client, fileSystem: mfs, desktop: false));
      addTearDown(c2.dispose);
      final item = client.files.addRemote('r.pdf', [1]);
      final r = await c2.read(fileActionsProvider).download(item, choose: true);
      expect(r?.message, ActionMessage.fileIo);
      expect(mfs.calls, contains('delete:/tmp/r.pdf'));
    });

    test('download failures map to messages', () async {
      final item = client.files.addRemote('r.pdf', [1]);
      client.files.failNext['download'] = FileGoneException(item.id);
      final r = await c.read(fileActionsProvider).download(item);
      expect(r?.message, ActionMessage.fileGone);
    });

    test('open uses the saved path; delete removes for everyone', () async {
      final item = client.files.addRemote('r.pdf', [1]);
      await c.read(fileActionsProvider).download(item);
      final done = client.files.state.byId(item.id)!;
      await c.read(fileActionsProvider).open(done);
      expect(fs.calls, contains('open:/Downloads/Remote Buffer/r.pdf'));
      await c.read(fileActionsProvider).reveal(done);
      expect(fs.calls, contains('reveal:/Downloads/Remote Buffer/r.pdf'));
      final r = await c.read(fileActionsProvider).delete(item.id);
      expect(r.message, ActionMessage.fileDeleted);
      expect(client.files.state.items, isEmpty);
    });

    test('files that run code open only after confirmation', () async {
      final item = client.files.addRemote('setup.exe', [1]);
      await c.read(fileActionsProvider).download(item);
      final done = client.files.state.byId(item.id)!;
      const path = 'open:/Downloads/Remote Buffer/setup.exe';

      await c.read(fileActionsProvider).open(done);
      expect(fs.calls, isNot(contains(path)), reason: 'no confirm callback');

      final asked = <String>[];
      await c.read(fileActionsProvider).open(done, confirmRisky: (n) async {
        asked.add(n);
        return false;
      });
      expect(asked, ['setup.exe']);
      expect(fs.calls, isNot(contains(path)));

      await c
          .read(fileActionsProvider)
          .open(done, confirmRisky: (_) async => true);
      expect(fs.calls, contains(path));
    });

    test('downloaded files get the Mark of the Web', () async {
      c.read(downloadedFilesProvider);
      final item = client.files.addRemote('r.pdf', [1]);
      await c.read(fileActionsProvider).download(item);
      await pumpEventQueue();
      expect(fs.calls, contains('mark:/Downloads/Remote Buffer/r.pdf'));
    });

    test('downloaded paths are remembered', () async {
      c.read(downloadedFilesProvider);
      final item = client.files.addRemote('r.pdf', [1]);
      await c.read(fileActionsProvider).download(item);
      await pumpEventQueue();
      expect(c.read(downloadedFilesProvider),
          {item.id: '/Downloads/Remote Buffer/r.pdf'});
    });

    test('downloaded copies are offered for LAN serving (resolver)',
        () async {
      c.read(downloadedFilesProvider);
      final resolve = client.resolveLocalCopy;
      expect(resolve, isNotNull);
      final item = client.files.addRemote('r.pdf', [1]);
      expect(await resolve!(item.id), isNull);
      await c.read(fileActionsProvider).download(item);
      await pumpEventQueue();
      expect(await resolve(item.id), '/Downloads/Remote Buffer/r.pdf');
      c.dispose();
      expect(client.resolveLocalCopy, isNull);
    });

    test('a copy deleted outside the app is downloaded again on open',
        () async {
      c.read(downloadedFilesProvider);
      final actions = c.read(fileActionsProvider);
      final item = client.files.addRemote('r.pdf', [1, 2, 3]);
      await actions.download(item);
      await pumpEventQueue();
      const path = '/Downloads/Remote Buffer/r.pdf';
      final done = client.files.state.byId(item.id)!;
      expect(savedPathOf(done, c.read(downloadedFilesProvider)), path);

      // Deleted in the file manager.
      client.files.storage.files.remove(path);
      fs.missing.add(path);
      final r = await actions.open(done);
      expect(r, isNull, reason: 'no «could not open» toast');
      expect(fs.calls, isNot(contains('open:$path')));
      expect(client.files.calls.where((m) => m == 'download'), hasLength(2));
      expect(client.files.calls, contains('forgetDownload'));
      await pumpEventQueue();
      final again = client.files.state.byId(item.id)!;
      expect(again.transfer!.phase, TransferPhase.completed);
      expect(again.transfer!.savedPath, path, reason: 'original name reused');
      expect(client.files.storage.files[path], [1, 2, 3]);
      expect(c.read(downloadedFilesProvider), {item.id: path});

      fs.missing.remove(path);
      await actions.open(again);
      expect(fs.calls, contains('open:$path'));
    });

    test('reveal and share of a deleted copy download it again', () async {
      c.read(downloadedFilesProvider);
      final actions = c.read(fileActionsProvider);
      final item = client.files.addRemote('r.pdf', [1]);
      await actions.download(item);
      await pumpEventQueue();
      const path = '/Downloads/Remote Buffer/r.pdf';
      final done = client.files.state.byId(item.id)!;

      client.files.storage.files.remove(path);
      fs.missing.add(path);
      expect(await actions.reveal(done), isNull);
      expect(fs.calls, isNot(contains('reveal:$path')));
      expect(client.files.storage.files, contains(path));

      client.files.storage.files.remove(path);
      expect(await actions.share(done), isNull);
      expect(fs.calls, isNot(contains('share:$path')));
      expect(client.files.storage.files, contains(path));
      expect(client.files.calls.where((m) => m == 'download'), hasLength(3));
    });

    test('validate drops downloads whose copy is gone', () async {
      final kv = c.read(kvStoreProvider);
      await kv.write(
          DownloadedFilesNotifier.storageKey,
          jsonEncode({'old': '/Downloads/old.pdf', 'kept': '/Downloads/k.pdf'}));
      fs.missing.add('/Downloads/old.pdf');
      final item = client.files.addRemote('r.pdf', [1]);
      c.read(downloadedFilesProvider);
      await c.read(fileActionsProvider).download(item);
      await pumpEventQueue();
      expect(c.read(downloadedFilesProvider), {
        'kept': '/Downloads/k.pdf',
        item.id: '/Downloads/Remote Buffer/r.pdf',
      }, reason: 'stale entries dropped on load');
      expect(jsonDecode((await kv.read(DownloadedFilesNotifier.storageKey))!),
          isNot(contains('old')));

      fs.missing.add('/Downloads/Remote Buffer/r.pdf');
      var done = client.files.state.byId(item.id)!;
      expect(fileTileStateOf(done,
              savedPath: savedPathOf(done, c.read(downloadedFilesProvider))),
          FileTileState.downloaded);
      await c.read(downloadedFilesProvider.notifier).validate();
      done = client.files.state.byId(item.id)!;
      expect(done.transfer, isNull);
      expect(c.read(downloadedFilesProvider), {'kept': '/Downloads/k.pdf'});
      expect(savedPathOf(done, c.read(downloadedFilesProvider)), isNull);
      expect(fileTileStateOf(done), FileTileState.available);
    });

    test('a completed download without a saved path is not «downloaded»', () {
      final item = client.files.addRemote('r.pdf', [1]).copyWith(
          transfer: const FileTransfer(
              direction: TransferDirection.download,
              phase: TransferPhase.completed,
              bytesDone: 1,
              totalBytes: 1));
      expect(fileTileStateOf(item), FileTileState.available);
    });
  });

  group('new files badge', () {
    test('counts files of others until S16 marks them seen', () async {
      final client = FakeBufferClient(Samples.text());
      final c = ProviderContainer(overrides: fakeOverrides(client: client));
      addTearDown(c.dispose);
      c.listen(newFilesCountProvider, (_, _) {});
      client.files
        ..addRemote('a', [1], receivedAt: sampleNow)
        ..addRemote('b', [1],
            receivedAt: sampleNow.add(const Duration(minutes: 1)))
        ..addRemote('mine', [1], fromSelf: true);
      await pumpEventQueue();
      expect(c.read(newFilesCountProvider), 2);
      await c.read(filesSeenProvider.notifier).markSeen();
      expect(c.read(newFilesCountProvider), 0);
      client.files.addRemote('c', [1],
          receivedAt: sampleNow.add(const Duration(minutes: 5)));
      await pumpEventQueue();
      expect(c.read(newFilesCountProvider), 1);
    });
  });

  test('files settings persist', () async {
    final s = const AppSettings().copyWith(
        downloadDirectory: '/d', askWhereToSave: true, notifyFiles: false);
    final back = AppSettings.fromJson(s.toJson());
    expect(back.downloadDirectory, '/d');
    expect(back.askWhereToSave, isTrue);
    expect(back.notifyFiles, isFalse);
    expect(const AppSettings().notifyFiles, isTrue);
  });
}
