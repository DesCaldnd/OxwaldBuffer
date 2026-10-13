import 'dart:async';
import 'dart:typed_data';

import 'package:buffer_core/buffer_core.dart';
import 'package:test/test.dart';

import '../support/fake/fake_server.dart';

const fixturePin =
    'c9716255d3eaae05f292966fcbf7d4e4a34474abe05418347c63bea94702d613';

Future<void> until(bool Function() c, {String what = 'condition'}) async {
  final sw = Stopwatch()..start();
  while (!c()) {
    if (sw.elapsed > const Duration(seconds: 5)) fail('timeout: $what');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  late FakeBufferServer server;
  final clients = <BufferClient>[];

  setUp(() async {
    server = FakeBufferServer();
    await server.addNamespace('family', 'pw');
    await server.addNamespace('work', 'pw2');
    await server.start(tls: true);
  });
  tearDown(() async {
    for (final c in clients) {
      await c.dispose();
    }
    clients.clear();
    await server.stop();
  });

  Future<BufferClient> client(String name, {MemoryFileStorage? fs}) async {
    final c = BufferClient(
      kv: InMemoryKvStore(),
      secure: InMemorySecureStore(),
      device: DeviceDescriptor(displayName: name, platform: Platform.PLATFORM_MACOS),
      fileStorage: fs ?? MemoryFileStorage(),
      minArgon2Params: testArgonFloor,
      delay: (_) async {},
    );
    clients.add(c);
    await c.init();
    return c;
  }

  Future<void> add(BufferClient c, String ns, String pw) async {
    final check = await c.checkServer(ServerAddress('127.0.0.1', server.port), ns,
        pinSha256Hex: fixturePin);
    await c.addNamespace(check: check, password: pw, label: ns);
  }

  test('BufferClient.files: upload on A, list + download on B', () async {
    final fsB = MemoryFileStorage();
    final a = await client('A');
    final b = await client('B', fs: fsB);
    expect(a.files.state.supported, isNull);
    a.files.defaultDirectory = '/early';
    expect(a.files.state.defaultDirectory, '/early');
    await add(a, 'family', 'pw');
    await add(b, 'family', 'pw');
    await until(() => b.state.keys.status == KeyStatus.ready, what: 'B key');
    await until(() => a.files.state.supported == true && b.files.state.supported == true,
        what: 'files listed');
    expect(a.files.state.defaultDirectory, '/early');
    b.files.defaultDirectory = '/Downloads';

    final bEvents = <FileEvent>[];
    b.files.events.listen(bEvents.add);
    final bytes = Uint8List.fromList(List.generate(3000, (i) => i & 0xff));
    final up = await a.files.upload(MemoryFileSource('photo.jpg', bytes, mime: 'image/jpeg'));
    await until(() => b.files.state.byId(up.id)?.status == FileItemStatus.available,
        what: 'B sees file');
    expect(b.files.suggestedName(up.id), 'photo.jpg');
    expect(b.files.state.quota.usedBytes, 3000);
    final path = await b.files.download(up.id);
    expect(path, '/Downloads/photo.jpg');
    expect(fsB.files[path], bytes);
    await until(() => bEvents.whereType<FileDownloadedEvent>().isNotEmpty);
    expect(bEvents.whereType<FileAddedEvent>(), isNotEmpty);
    // The saved copy was deleted outside the app: download it again.
    fsB.files.remove(path);
    b.files.forgetDownload(up.id);
    await until(() => b.files.state.byId(up.id)!.transfer == null,
        what: 'download forgotten');
    expect(await b.files.download(up.id), path);
    expect(fsB.files[path], bytes);

    await b.files.refresh();
    await b.files.delete(up.id);
    await until(() => a.files.state.items.isEmpty, what: 'A sees deletion');
    await expectLater(a.files.retryUpload('x'), throwsA(isA<StateError>()));
    await a.files.cancel('x');

    // Switching namespaces re-targets the facade.
    await add(a, 'work', 'pw2');
    await until(() => a.files.state.supported == true && a.files.state.items.isEmpty);
    await a.removeNamespace(a.state.active!.id);
    expect(a.files.suggestedName('x'), isNull);
    a.files.forgetDownload('x'); // no session: no-op
  });

  group('FakeBufferFiles', () {
    test('lists, uploads with progress, downloads with collisions', () async {
      final f = FakeBufferFiles(step: const Duration(milliseconds: 1));
      final remote = f.addRemote('../evil.txt', [1, 2, 3], notify: true);
      f.addRemote('locked', const [], status: FileItemStatus.noKey);
      f.addRemote('bad', const [], status: FileItemStatus.corrupted);
      expect(f.state.items, hasLength(3));
      expect(f.state.quota.usedBytes, 3);
      expect(f.suggestedName(remote.id), '.._evil.txt');

      final phases = <TransferPhase>[];
      f.states.listen((s) {
        final t = s.items.first.transfer;
        if (t != null) phases.add(t.phase);
      });
      final up = await f.upload(MemoryFileSource('a.bin', [1, 2, 3, 4]));
      expect(up.status, FileItemStatus.available);
      expect(f.state.quota.usedBytes, 7);
      await Future<void>.delayed(Duration.zero);
      expect(phases, containsAllInOrder([TransferPhase.queued, TransferPhase.running, TransferPhase.completed]));

      expect(await f.download(remote.id), '/Downloads/.._evil.txt');
      expect(await f.download(remote.id), '/Downloads/.._evil (1).txt');
      expect(await f.download(remote.id, exactPath: '/x/y'), '/x/y');
      expect(f.storage.files['/x/y'], [1, 2, 3]);
      f.storage.files.remove('/x/y');
      f.forgetDownload(remote.id);
      expect(f.state.byId(remote.id)!.transfer, isNull);
      expect(await f.download(remote.id), '/Downloads/.._evil (2).txt');
      f.storage.files.remove('/Downloads/.._evil.txt');
      f.forgetDownload(remote.id);
      expect(await f.download(remote.id), '/Downloads/.._evil.txt');
      final locked = f.state.items.firstWhere((i) => i.status == FileItemStatus.noKey);
      await expectLater(f.download(locked.id), throwsA(isA<FileKeyMissingException>()));
      final bad = f.state.items.firstWhere((i) => i.status == FileItemStatus.corrupted);
      await expectLater(f.download(bad.id), throwsA(isA<FileCorruptedException>()));
      await expectLater(f.download('nope'), throwsA(isA<FileGoneException>()));

      await f.delete(remote.id);
      expect(f.state.byId(remote.id), isNull);
      expect(f.calls,
          containsAll(['upload', 'download', 'delete', 'forgetDownload']));
      await f.dispose();
    });

    test('limits, failures, cancel and retry', () async {
      final f = FakeBufferFiles(
          step: const Duration(milliseconds: 5),
          initial: const FilesState(
              supported: true,
              maxFileBytes: 10,
              quota: FilesQuota(usedBytes: 5, quotaBytes: 12)));
      await expectLater(f.upload(MemoryFileSource('big', List.filled(11, 0))),
          throwsA(isA<FileTooLargeException>()));
      await expectLater(f.upload(MemoryFileSource('q', List.filled(8, 0))),
          throwsA(isA<FilesQuotaExceededException>()));
      f.failNext['upload'] = const FileIoException('disk');
      await expectLater(f.upload(MemoryFileSource('x', [1])),
          throwsA(isA<FileIoException>()));
      await expectLater(f.download('x'), throwsA(isA<FileGoneException>()));

      final pending = f.upload(MemoryFileSource('c', [1, 2]));
      final check = expectLater(pending, throwsA(isA<FileTransferCancelledException>()));
      await until(() => f.state.items.isNotEmpty);
      await f.cancel(f.state.items.first.id);
      await check;
      expect(f.state.items, isEmpty);

      final ok = await f.upload(MemoryFileSource('r', [1]));
      f.failUpload(ok.id, const FileTransferInterruptedException('net'),
          MemoryFileSource('r', [1]));
      expect(f.state.byId(ok.id)!.status, FileItemStatus.uploadFailed);
      final again = await f.retryUpload(ok.id);
      expect(again.status, FileItemStatus.available);
      await expectLater(f.retryUpload('none'), throwsA(isA<StateError>()));

      f.defaultDirectory = null;
      expect(f.state.defaultDirectory, isNull);
      await expectLater(f.download(again.id), throwsA(isA<ArgumentError>()));
      f.update((s) => s.copyWith(supported: false));
      await expectLater(f.upload(MemoryFileSource('u', [1])),
          throwsA(isA<FilesUnsupportedException>()));
      f.emitEvent(const FileDeletedEvent('x', FileDeletedReason.FILE_DELETED_REASON_TTL));
      f.removeRemote('missing');
      await f.refresh();
      await f.dispose();
    });
  });
}
