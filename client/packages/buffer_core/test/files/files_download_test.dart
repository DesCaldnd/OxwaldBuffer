import 'dart:async';
import 'dart:typed_data';

import 'package:buffer_core/api.dart';
import 'package:buffer_core/src/crypto/file_crypto.dart';
import 'package:buffer_core/src/crypto/uuid.dart';
import 'package:buffer_core/src/files/download_journal.dart';
import 'package:buffer_core/src/files/file_io.dart';
import 'package:buffer_core/src/files/files_engine.dart';
import 'package:buffer_core/src/files/models.dart';
import 'package:buffer_core/src/sync/models.dart';
import 'package:grpc/grpc.dart';
import 'package:test/test.dart';

import '../support/fake/fake_server.dart';
import '../support/harness.dart';

Uint8List data(int n, [int seed = 1]) =>
    Uint8List.fromList(List.generate(n, (i) => (i * 31 + seed) & 0xff));

void main() {
  late FakeBufferServer server;
  late TestDevice a;
  late TestDevice b;
  FakeNamespace ns() => server.namespaces['family']!;

  setUp(() async {
    server = FakeBufferServer();
    await server.addNamespace('family', 'pw');
    await server.start();
    a = TestDevice(server, name: 'A');
    b = TestDevice(server, name: 'B');
    await a.loginAndKeys();
    await b.loginAndKeys();
    await a.keys.sweep();
    await b.keys.syncEnvelopes();
  });
  tearDown(() async {
    await a.close();
    await b.close();
    await server.stop();
  });

  Future<String> share(String name, Uint8List bytes) async {
    final item = await a.files.upload(
        MemoryFileSource(name, bytes, mtimeMs: 1767225600123, pieceSize: 5));
    await b.files.resync();
    return item.id;
  }

  Map<String, Uint8List> saved() => b.fileStorage.files;

  test('download verifies, renames, sets mtime, resolves collisions', () async {
    final bytes = data(100);
    final id = await share('report.pdf', bytes);
    final events = <FileEvent>[];
    b.files.events.listen(events.add);
    final progress = <int>[];
    final sub = b.files.states.listen((s) {
      final t = s.byId(id)?.transfer;
      if (t != null && t.direction == TransferDirection.download) {
        progress.add(t.bytesDone);
      }
    });
    final p1 = await b.files.download(id);
    expect(p1, '/dl/report.pdf');
    expect(saved()[p1], bytes);
    expect(b.fileStorage.modified[p1]!.millisecondsSinceEpoch, 1767225600123);
    expect(saved().keys.where((k) => k.endsWith('.bufferpart')), isEmpty);
    expect(b.fileJournal.records, isEmpty);
    await Future<void>.delayed(Duration.zero);
    expect(progress, containsAllInOrder([16, 32, 48, 64, 80, 96, 100]));
    expect(b.files.state.byId(id)!.transfer!.phase, TransferPhase.completed);
    expect(b.files.state.byId(id)!.transfer!.savedPath, p1);
    expect(events.whereType<FileDownloadedEvent>().single.path, p1);

    expect(await b.files.download(id), '/dl/report (1).pdf');
    expect(await b.files.download(id, directory: '/other'), '/other/report.pdf');
    // Save dialog path: used as is, overwrites.
    saved()['/x/chosen.bin'] = Uint8List(1);
    expect(await b.files.download(id, exactPath: '/x/chosen.bin'), '/x/chosen.bin');
    expect(saved()['/x/chosen.bin'], bytes);
    await sub.cancel();
  });

  /// A malicious sender: puts [name] into the meta without sanitizing.
  Future<String> inject(String name, Uint8List bytes) async {
    final key = a.keys.currentKey!;
    final h = newFileHeader(
        fileId: uuidV7(),
        epoch: a.keys.currentEpoch,
        senderDeviceId: a.auth.deviceId!,
        plaintextSize: bytes.length,
        chunkSize: 16);
    await encryptFileMeta(key, 'family', h, FileMeta(name: name, mime: ''));
    final chunks = await FileEncryptor(namespace: 'family', key: key, header: h)
        .encryptStream(Stream.value(bytes))
        .toList();
    final now = DateTime.now();
    ns().files.insert(
        0,
        FileInfo(
            header: h,
            receivedAt: ts(now),
            expiresAt: ts(now.add(const Duration(days: 7))),
            senderDisplayName: 'A'));
    ns().fileChunks[h.fileId] = chunks;
    await b.files.resync();
    return h.fileId;
  }

  test('untrusted names are sanitized', () async {
    final id = await inject('../../etc/passwd', data(3));
    expect(b.files.suggestedName(id), '.._.._etc_passwd');
    expect(await b.files.download(id), '/dl/.._.._etc_passwd');
  });

  test('forgetDownload clears a completed download; re-download reuses the name',
      () async {
    final bytes = data(50);
    final id = await share('report.pdf', bytes);
    final other = await share('other.txt', data(5));
    final p1 = await b.files.download(id);
    expect(p1, '/dl/report.pdf');

    // Deleted in the file manager.
    saved().remove(p1);
    b.files.forgetDownload(id);
    b.files.forgetDownload(other); // never downloaded: no-op
    expect(b.files.state.byId(id)!.transfer, isNull);
    expect(b.files.state.byId(other)!.transfer, isNull);
    await b.files.resync();
    expect(b.files.state.byId(id)!.transfer, isNull, reason: 'not restored');

    expect(await b.files.download(id), '/dl/report.pdf');
    expect(saved()[p1], bytes);
    final t = b.files.state.byId(id)!.transfer!;
    expect(t.phase, TransferPhase.completed);
    expect(t.savedPath, p1);
  });

  test('forgetDownload leaves a running download alone', () async {
    final id = await share('a.txt', data(40));
    final f = b.files.download(id);
    b.files.forgetDownload(id);
    expect(b.files.state.byId(id)!.transfer?.isActive, isTrue);
    expect(await f, '/dl/a.txt');
  });

  test('parallel downloads of the same file share one future', () async {
    final id = await share('a.txt', data(40));
    final f1 = b.files.download(id);
    final f2 = b.files.download(id);
    expect(await f1, await f2);
    expect(ns().downloadFrom, [0]);
  });

  test('no directory configured → ArgumentError', () async {
    final id = await share('a.txt', data(4));
    b.files.defaultDirectory = null;
    expect(b.files.state.defaultDirectory, isNull);
    await expectLater(b.files.download(id), throwsA(isA<ArgumentError>()));
    final fresh = FilesEngine(
        auth: b.auth,
        keys: b.keys,
        client: FileServiceClient(b.channel, interceptors: [b.auth.interceptor]),
        storage: b.fileStorage);
    await fresh.resync();
    await expectLater(fresh.download(id), throwsA(isA<ArgumentError>()));
    await fresh.dispose();
  });

  test('transport error mid-stream resumes from the verified prefix', () async {
    final bytes = data(100); // 7 chunks
    final id = await share('r.bin', bytes);
    ns().downloadCutAfter = 3;
    final path = await b.files.download(id);
    expect(saved()[path], bytes);
    expect(ns().downloadFrom, [0, 3]);
  });

  test('offline: waits for reconnect, then resumes', () async {
    final bytes = data(100);
    final id = await share('w.bin', bytes);
    final conn = StreamController<ConnectionStatus>();
    final e = FilesEngine(
        auth: b.auth,
        keys: b.keys,
        client: FileServiceClient(b.channel, interceptors: [b.auth.interceptor]),
        storage: b.fileStorage,
        journal: b.fileJournal,
        chunkSize: 16,
        delay: (_) async {},
        defaultDirectory: '/dl',
        connection: conn.stream,
        initialConnection: ConnectionStatus.online);
    await e.resync();
    conn.add(ConnectionStatus.reconnecting);
    await Future<void>.delayed(Duration.zero);
    ns().downloadCutAfter = 2;
    final f = e.download(id);
    await e.states
        .firstWhere((s) =>
            s.byId(id)?.transfer?.phase == TransferPhase.waitingForNetwork)
        .timeout(const Duration(seconds: 5));
    expect(e.state.byId(id)!.transfer!.bytesDone, 32);
    expect(b.fileJournal.records, contains(id));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(ns().downloadFrom, [0]);
    conn.add(ConnectionStatus.online);
    expect(saved()[await f], bytes);
    expect(ns().downloadFrom, [0, 2]);
    await e.dispose();
    await conn.close();
  });

  test('resume after app restart via the journal; stale records dropped',
      () async {
    final bytes = data(100);
    final id = await share('restart.bin', bytes);
    final conn = StreamController<ConnectionStatus>.broadcast();
    FilesEngine engine() => FilesEngine(
        auth: b.auth,
        keys: b.keys,
        client: FileServiceClient(b.channel, interceptors: [b.auth.interceptor]),
        storage: b.fileStorage,
        journal: b.fileJournal,
        chunkSize: 16,
        delay: (_) async {},
        defaultDirectory: '/dl',
        connection: conn.stream,
        initialConnection: ConnectionStatus.online);
    final e1 = engine();
    await e1.resync();
    conn.add(ConnectionStatus.offline);
    await Future<void>.delayed(Duration.zero);
    ns().downloadCutAfter = 4;
    final f = e1.download(id);
    await e1.states.firstWhere(
        (s) => s.byId(id)?.transfer?.phase == TransferPhase.waitingForNetwork);
    await e1.dispose(); // app killed: temp + journal stay
    await expectLater(f, throwsA(isA<FileTransferInterruptedException>()));
    expect(saved()['/dl/restart.bin$partSuffix'], hasLength(64));
    // A stale record of a file that no longer exists.
    b.fileJournal.records['01923f70-5555-7666-8777-00000000dead'] =
        DownloadRecord(
            fileId: '01923f70-5555-7666-8777-00000000dead',
            header: b.fileJournal.records[id]!.header,
            tempPath: '/dl/stale.bufferpart',
            targetPath: '/dl/stale',
            exactPath: false,
            name: 'stale');
    saved()['/dl/stale.bufferpart'] = Uint8List(3);

    final e2 = engine();
    final done = e2.events
        .firstWhere((ev) => ev is FileDownloadedEvent)
        .timeout(const Duration(seconds: 5));
    await e2.resync();
    final ev = await done as FileDownloadedEvent;
    expect(ev.path, '/dl/restart.bin');
    expect(saved()['/dl/restart.bin'], bytes);
    expect(ns().downloadFrom, [0, 4]);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(saved().containsKey('/dl/stale.bufferpart'), isFalse);
    expect(b.fileJournal.records, isEmpty);
    await e2.dispose();
    await conn.close();
  });

  test('changed FileInfo on resume → restart from chunk 0', () async {
    final bytes = data(100);
    final id = await share('h.bin', bytes);
    ns().downloadCutAfter = 3;
    final conn = StreamController<ConnectionStatus>();
    final e = FilesEngine(
        auth: b.auth,
        keys: b.keys,
        client: FileServiceClient(b.channel, interceptors: [b.auth.interceptor]),
        storage: b.fileStorage,
        journal: b.fileJournal,
        chunkSize: 16,
        delay: (_) async {},
        defaultDirectory: '/dl',
        connection: conn.stream);
    await e.resync();
    conn.add(ConnectionStatus.offline);
    await Future<void>.delayed(Duration.zero);
    final f = e.download(id);
    await e.states.firstWhere(
        (s) => s.byId(id)?.transfer?.phase == TransferPhase.waitingForNetwork);
    // Pretend the first attempt saw a different header (e.g. re-upload
    // under the same id): meta nonce differs.
    final rec = b.fileJournal.records[id]!;
    rec.header.metaNonce = List.filled(12, 7);
    conn.add(ConnectionStatus.online);
    expect(saved()[await f], bytes);
    expect(ns().downloadFrom, [0, 0]);
    await e.dispose();
    await conn.close();
  });

  test('tampered chunk: corrupted, temp and journal deleted', () async {
    final id = await share('t.bin', data(100));
    ns().tamperChunk = 2;
    final events = <FileEvent>[];
    b.files.events.listen(events.add);
    await expectLater(
        b.files.download(id), throwsA(isA<FileCorruptedException>()));
    expect(saved(), isEmpty);
    expect(b.fileJournal.records, isEmpty);
    expect(b.files.state.byId(id)!.status, FileItemStatus.corrupted);
    expect(b.files.state.byId(id)!.transfer!.failure,
        isA<FileCorruptedException>());
    await Future<void>.delayed(Duration.zero);
    expect(events.whereType<FileTransferFailedEvent>(), hasLength(1));
  });

  test('deleted / unknown file → FileGoneException', () async {
    final id = await share('gone.bin', data(10));
    ns().files.clear();
    await expectLater(b.files.download(id), throwsA(isA<FileGoneException>()));
    expect(b.fileJournal.records, isEmpty);
  });

  test('explicit cancel of a waiting download deletes the partial file',
      () async {
    final id = await share('c.bin', data(100));
    final conn = StreamController<ConnectionStatus>();
    final e = FilesEngine(
        auth: b.auth,
        keys: b.keys,
        client: FileServiceClient(b.channel, interceptors: [b.auth.interceptor]),
        storage: b.fileStorage,
        journal: b.fileJournal,
        chunkSize: 16,
        defaultDirectory: '/dl',
        connection: conn.stream);
    await e.resync();
    conn.add(ConnectionStatus.offline);
    await Future<void>.delayed(Duration.zero);
    ns().downloadCutAfter = 2;
    final f = e.download(id);
    final check = expectLater(f, throwsA(isA<FileTransferCancelledException>()));
    await e.states.firstWhere(
        (s) => s.byId(id)?.transfer?.phase == TransferPhase.waitingForNetwork);
    expect(saved(), isNotEmpty);
    await e.cancel(id);
    await check;
    expect(saved(), isEmpty);
    expect(b.fileJournal.records, isEmpty);
    expect(e.state.byId(id)!.transfer, isNull);
    await e.dispose();
    await conn.close();
  });

  test('FileDeleted while waiting fails the download with FileGone', () async {
    final id = await share('d.bin', data(100));
    final conn = StreamController<ConnectionStatus>();
    final e = FilesEngine(
        auth: b.auth,
        keys: b.keys,
        client: FileServiceClient(b.channel, interceptors: [b.auth.interceptor]),
        storage: b.fileStorage,
        journal: b.fileJournal,
        chunkSize: 16,
        defaultDirectory: '/dl',
        connection: conn.stream);
    await e.resync();
    conn.add(ConnectionStatus.offline);
    await Future<void>.delayed(Duration.zero);
    ns().downloadCutAfter = 2;
    final f = e.download(id);
    final check = expectLater(f, throwsA(isA<FileGoneException>()));
    await e.states.firstWhere(
        (s) => s.byId(id)?.transfer?.phase == TransferPhase.waitingForNetwork);
    e.onFileDeleted(FileDeleted(
        fileId: id, reason: FileDeletedReason.FILE_DELETED_REASON_TTL));
    await check;
    expect(saved(), isEmpty);
    expect(b.fileJournal.records, isEmpty);
    await e.dispose();
    await conn.close();
  });

  test('repeated transient failures while online give up', () async {
    final id = await share('x.bin', data(10));
    final e = FilesEngine(
        auth: b.auth,
        keys: b.keys,
        client: FileServiceClient(b.channel, interceptors: [b.auth.interceptor]),
        storage: b.fileStorage,
        journal: b.fileJournal,
        chunkSize: 16,
        delay: (_) async {},
        maxOnlineRetries: 2,
        defaultDirectory: '/dl');
    await e.resync();
    server.failNext['Download'] = [
      for (var i = 0; i < 3; i++) GrpcError.unavailable('x'),
    ];
    await expectLater(
        e.download(id), throwsA(isA<FileTransferInterruptedException>()));
    expect(server.calls.where((c) => c == 'Download'), hasLength(3));
    await e.dispose();
  });

  test('cancel without job drops a journal record', () async {
    final id = await share('j.bin', data(10));
    await b.files.cancel(id); // nothing running: no-op
    expect(b.fileJournal.records, isEmpty);
  });

  test('FileInfo of the stream differs from the journal → restart', () async {
    final bytes = data(100);
    final id = await share('m.bin', bytes);
    final header = ns().files.first.header.deepCopy()
      ..metaNonce = List.filled(12, 9);
    b.fileJournal.records[id] = DownloadRecord(
        fileId: id,
        header: header,
        tempPath: '/dl/m.bin$partSuffix',
        targetPath: '/dl/m.bin',
        exactPath: false,
        name: 'm.bin',
        chunkHashes: [Uint8List(32), Uint8List(32)]);
    saved()['/dl/m.bin$partSuffix'] = Uint8List(40);
    ns().downloadCutAfter = 0;
    final e = FilesEngine(
        auth: b.auth,
        keys: b.keys,
        client: FileServiceClient(b.channel, interceptors: [b.auth.interceptor]),
        storage: b.fileStorage,
        journal: b.fileJournal,
        chunkSize: 16,
        defaultDirectory: '/dl');
    expect(saved()[await e.download(id)], bytes);
    expect(ns().downloadFrom, [2, 0]);
    await e.dispose();
  });
}
