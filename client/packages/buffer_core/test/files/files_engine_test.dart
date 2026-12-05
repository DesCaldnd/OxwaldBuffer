import 'dart:async';
import 'dart:typed_data';

import 'package:buffer_core/api.dart';
import 'package:buffer_core/src/api/transport_meter.dart';
import 'package:buffer_core/src/crypto/file_crypto.dart';
import 'package:buffer_core/src/files/file_io.dart';
import 'package:buffer_core/src/files/files_engine.dart';
import 'package:buffer_core/src/files/models.dart';
import 'package:buffer_core/src/sync/models.dart';
import 'package:fixnum/fixnum.dart';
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

  Future<FileItem> upload(TestDevice d, String name, int size,
          {String mime = 'text/plain'}) =>
      d.files.upload(MemoryFileSource(name, data(size),
          mime: mime, mtimeMs: 1767225600123, pieceSize: 7));

  group('listing', () {
    test('upload from A, B lists decrypted names, quota and limits', () async {
      final up = await upload(a, 'Отчёт.pdf', 100, mime: 'application/pdf');
      expect(up.status, FileItemStatus.available);
      expect(up.fromSelf, isTrue);
      expect(up.transfer!.phase, TransferPhase.completed);
      expect(up.transfer!.progress, 1.0);
      expect(ns().files.single.header.chunkCount, 7);

      await b.files.resync();
      final s = b.files.state;
      expect(s.supported, isTrue);
      expect(s.maxFileBytes, 1 << 20);
      expect(s.fileTtl, const Duration(days: 7));
      expect(s.quota, const FilesQuota(usedBytes: 100, quotaBytes: 4 << 20));
      expect(s.quota.freeBytes, (4 << 20) - 100);
      final item = s.items.single;
      expect(item.id, up.id);
      expect(item.name, 'Отчёт.pdf');
      expect(item.mime, 'application/pdf');
      expect(item.meta!.mtimeMs, 1767225600123);
      expect(item.status, FileItemStatus.available);
      expect(item.canDownload, isTrue);
      expect(item.fromSelf, isFalse);
      expect(item.senderName, 'A');
      expect(item.senderDeviceId, a.auth.deviceId);
      expect(item.daysLeft(DateTime.now()), 7);
      expect(b.files.liveEpochs, {1});
      expect(b.files.suggestedName(item.id), 'Отчёт.pdf');
      expect(b.files.suggestedName('nope'), isNull);
    });

    test('pagination loads every page, newest first', () async {
      final ids = <String>[];
      for (var i = 0; i < 5; i++) {
        ids.add((await upload(a, 'f$i.txt', 3)).id);
      }
      final paged = FilesEngine(
          auth: b.auth,
          keys: b.keys,
          client: FileServiceClient(b.channel, interceptors: [b.auth.interceptor]),
          pageSize: 2);
      await paged.refresh();
      expect(paged.state.items.map((i) => i.id), ids.reversed);
      expect(server.calls.where((c) => c == 'ListFiles'), hasLength(3));
      await paged.dispose();
    });

    test('pre-v1.1 server: hidden via limits, or UNIMPLEMENTED', () async {
      b.auth.limits = ServerLimits(maxFileBytes: Int64.ZERO);
      final e1 = b.newFilesEngine();
      await e1.resync();
      expect(e1.state.supported, isFalse);
      await expectLater(e1.upload(MemoryFileSource('a', [1])),
          throwsA(isA<FilesUnsupportedException>()));
      await expectLater(
          e1.download('x'), throwsA(isA<FilesUnsupportedException>()));
      await e1.dispose();

      await server.stop();
      server = FakeBufferServer()..filesEnabled = false;
      await server.addNamespace('family', 'pw');
      await server.start();
      final c = TestDevice(server, name: 'C');
      await c.loginAndKeys();
      c.auth.limits = null;
      await c.files.resync();
      expect(c.files.state.supported, isFalse);
      await expectLater(c.files.refresh(),
          throwsA(isA<FilesUnsupportedException>()));
      await c.close();
    });

    test('corrupted meta, expired and missing-key entries', () async {
      await upload(a, 'exp.txt', 5);
      ns().files.first.expiresAt =
          ts(DateTime.now().subtract(const Duration(minutes: 1)));
      final expired = ns().files.first;
      await upload(a, 'ok.txt', 5);
      final good = ns().files.first;
      final bad = good.deepCopy()
        ..header.fileId = '01923f70-5555-7666-8777-000000000001'
        ..header.encryptedMeta = List.filled(40, 1);
      final noKey = good.deepCopy()
        ..header.fileId = '01923f70-5555-7666-8777-000000000003'
        ..header.epoch = 9;
      final badHeader = good.deepCopy()
        ..header.fileId = '01923f70-5555-7666-8777-000000000004'
        ..header.chunkCount = 99;
      ns().files.addAll([bad, noKey, badHeader]);
      await b.files.resync();
      FileItem st(String id) => b.files.state.byId(id)!;
      expect(st(good.header.fileId).status, FileItemStatus.available);
      expect(st(bad.header.fileId).status, FileItemStatus.corrupted);
      expect(st(bad.header.fileId).name, isNull);
      expect(st(badHeader.header.fileId).status, FileItemStatus.corrupted);
      expect(st(expired.header.fileId).status, FileItemStatus.expired);
      expect(st(expired.header.fileId).daysLeft(DateTime.now()), 0);
      expect(st(noKey.header.fileId).status, FileItemStatus.noKey);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(server.calls, contains('RequestKey'));
      expect(ns().log.where((e) => e.hasKeyRequested()).last.keyRequested.epoch, 9);

      await expectLater(b.files.download(bad.header.fileId),
          throwsA(isA<FileCorruptedException>()));
      await expectLater(b.files.download(expired.header.fileId),
          throwsA(isA<FileGoneException>()));
      await expectLater(b.files.download(noKey.header.fileId),
          throwsA(isA<FileKeyMissingException>()));
    });

    test('noKey entry becomes available once the old-epoch key arrives',
        () async {
      await upload(a, 'old.txt', 5);
      await a.keys.rotate(EpochReason.EPOCH_REASON_MANUAL);
      final c = TestDevice(server, name: 'C');
      await c.loginAndKeys();
      a.keys.liveEpochs = () => const {};
      await a.keys.sweep(); // serves only epoch 2
      await c.keys.syncEnvelopes();
      await c.files.resync();
      final id = ns().files.single.header.fileId;
      expect(c.files.state.byId(id)!.status, FileItemStatus.noKey);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final kr = ns().log.lastWhere((e) => e.hasKeyRequested()).keyRequested;
      expect(kr.epoch, 1);
      expect(await a.keys.onKeyRequested(kr), greaterThan(0));
      final ready = c.files.states
          .firstWhere((s) => s.byId(id)?.status == FileItemStatus.available);
      await c.keys.syncEnvelopes();
      expect((await ready.timeout(const Duration(seconds: 5))).byId(id)!.name,
          'old.txt');
      await c.close();
    });
  });

  group('upload', () {
    test('reports progress per chunk and streams the source', () async {
      final seen = <FileTransfer>[];
      final sub = a.files.states.listen((s) {
        final t = s.items.isEmpty ? null : s.items.first.transfer;
        if (t != null) seen.add(t);
      });
      await upload(a, 'p.bin', 40); // 3 chunks of 16
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();
      expect(seen.first.phase, TransferPhase.queued);
      expect(seen.map((t) => t.bytesDone), containsAllInOrder([0, 16, 32, 40]));
      expect(seen.last.phase, TransferPhase.completed);
      expect(a.files.state.quota.usedBytes, 40);
    });

    test('size and quota pre-checks send nothing', () async {
      await a.files.resync();
      await expectLater(upload(a, 'big', (1 << 20) + 1),
          throwsA(isA<FileTooLargeException>()
              .having((e) => e.maxBytes, 'max', 1 << 20)));
      ns().files.add(ns().files.isEmpty
          ? (await upload(a, 'x', 1)).info
          : ns().files.first);
      ns().limits.filesQuotaBytes = Int64(10);
      await a.files.resync();
      await expectLater(upload(a, 'q', 10),
          throwsA(isA<FilesQuotaExceededException>()
              .having((e) => e.quotaBytes, 'quota', 10)));
      expect(server.calls.where((c) => c == 'Upload'), hasLength(1));
    });

    test('server FILE_TOO_LARGE / FILES_QUOTA_EXCEEDED map to typed failures; '
        'retryUpload', () async {
      ns().limits.maxFileBytes = Int64(8);
      final events = <FileEvent>[];
      a.files.events.listen(events.add);
      await expectLater(upload(a, 'x.bin', 9),
          throwsA(isA<FileTooLargeException>().having((e) => e.maxBytes, 'max', 8)));
      final failed = a.files.state.items.single;
      expect(failed.status, FileItemStatus.uploadFailed);
      expect(failed.transfer!.phase, TransferPhase.failed);
      expect(failed.transfer!.failure, isA<FileTooLargeException>());
      await Future<void>.delayed(Duration.zero);
      expect(events.whereType<FileTransferFailedEvent>(), hasLength(1));

      ns().limits.maxFileBytes = Int64(1 << 20);
      ns().limits.filesQuotaBytes = Int64(5);
      await expectLater(a.files.retryUpload(failed.id),
          throwsA(isA<FilesQuotaExceededException>()
              .having((e) => e.quotaBytes, 'q', 5)
              .having((e) => e.usedBytes, 'u', 0)));
      ns().limits.filesQuotaBytes = Int64(100);
      final retryId = a.files.state.items.single.id;
      final ok = await a.files.retryUpload(retryId);
      expect(ok.status, FileItemStatus.available);
      expect(a.files.state.items.single.id, ok.id);
      expect(ns().files.single.header.fileId, ok.id);
      await expectLater(a.files.retryUpload('none'), throwsA(isA<StateError>()));
    });

    test('concurrency limit 2, cancel of running and queued uploads',
        () async {
      final gate = Completer<void>();
      final stuck = Completer<void>();
      String? blocked;
      addTearDown(() {
        if (!stuck.isCompleted) stuck.completeError(GrpcError.cancelled());
      });
      ns().uploadChunkGate = (id) {
        blocked ??= id;
        return id == blocked ? stuck.future : gate.future;
      };
      final f1 = upload(a, 'one', 20);
      final f2 = upload(a, 'two', 20);
      final f3 = upload(a, 'three', 20);
      final f4 = upload(a, 'four', 20);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(server.calls.where((c) => c == 'Upload'), hasLength(2));
      final phases = {
        for (final i in a.files.state.items) i.name: i.transfer!.phase
      };
      expect(phases['three'], TransferPhase.queued);
      expect(phases['one'], TransferPhase.running);
      final id1 = a.files.state.items.firstWhere((i) => i.name == 'one').id;
      final id4 = a.files.state.items.firstWhere((i) => i.name == 'four').id;
      final e4 = expectLater(f4, throwsA(isA<FileTransferCancelledException>()));
      await a.files.cancel(id4); // queued: never reaches the server
      await e4;
      final e1 = expectLater(f1, throwsA(isA<FileTransferCancelledException>()));
      await a.files.cancel(id1); // running
      await e1;
      expect(a.files.state.byId(id1), isNull);
      expect(a.files.state.byId(id4), isNull);
      gate.complete();
      await Future.wait([f2, f3]);
      expect(ns().files.map((f) => f.header.fileId).toSet(),
          {for (final i in a.files.state.items) i.id});
      expect(ns().files, hasLength(2));
      expect(server.calls.where((c) => c == 'Upload'), hasLength(3));
    });

    test('source that changes size aborts with FileIoException', () async {
      final src = _LyingSource();
      await expectLater(
          a.files.upload(src), throwsA(isA<FileIoException>()));
      expect(ns().files, isEmpty);
      expect(a.files.state.items.single.status, FileItemStatus.uploadFailed);
      await a.files.delete(a.files.state.items.single.id);
      expect(a.files.state.items, isEmpty);
    });

    test('STALE_EPOCH: refresh key and retry with the new epoch', () async {
      await b.keys.rotate(EpochReason.EPOCH_REASON_MANUAL);
      expect(a.keys.currentEpoch, 1);
      final item = await upload(a, 'after-rotation', 3);
      expect(item.epoch, 2);
    });

    test('missing current key → FileKeyMissingException', () async {
      final c = TestDevice(server, name: 'C');
      await c.loginAndKeys();
      await expectLater(c.files.upload(MemoryFileSource('a', [1])),
          throwsA(isA<FileKeyMissingException>()));
      await c.close();
    });

    test('empty file uploads and downloads', () async {
      final up = await upload(a, 'empty', 0);
      await b.files.resync();
      final path = await b.files.download(up.id);
      expect(path, '/dl/empty');
      expect(b.fileStorage.files[path], isEmpty);
    });
  });

  group('upload/download retries', () {
    test('transient upload failure restarts with a new file id', () async {
      server.failNext['Upload'] = [GrpcError.unavailable('flaky')];
      final item = await upload(a, 'r.txt', 20);
      expect(ns().files.single.header.fileId, item.id);
      expect(a.files.state.items.single.id, item.id);
      expect(server.calls.where((c) => c == 'Upload'), hasLength(2));
    });

    test('offline upload waits for the connection; cancel while waiting',
        () async {
      final conn = StreamController<ConnectionStatus>();
      final e = FilesEngine(
          auth: a.auth,
          keys: a.keys,
          client: FileServiceClient(a.channel, interceptors: [a.auth.interceptor]),
          chunkSize: 16,
          connection: conn.stream);
      conn.add(ConnectionStatus.offline);
      await Future<void>.delayed(Duration.zero);
      Future<void> waiting() => e.states.firstWhere((s) =>
          s.items.length == 1 &&
          s.items.single.transfer?.phase == TransferPhase.waitingForNetwork);
      server.failNext['Upload'] = [GrpcError.unavailable('down')];
      final f2 = e.upload(MemoryFileSource('w2', data(5)));
      final c2 = expectLater(f2, throwsA(isA<FileTransferCancelledException>()));
      await waiting();
      await e.cancel(e.state.items.single.id);
      await c2;
      expect(e.state.items, isEmpty);
      server.failNext['Upload'] = [GrpcError.unavailable('down')];
      final f1 = e.upload(MemoryFileSource('w1', data(5)));
      await waiting();
      conn.add(ConnectionStatus.online);
      final done = await f1;
      expect(done.name, 'w1');
      expect(ns().files.single.header.fileId, done.id);
      await e.dispose();
      await conn.close();
    });

    test('expired access token: refresh and retry (upload, list, download)',
        () async {
      final item = await upload(a, 't.txt', 20);
      server.expireAccessTokens();
      await b.files.resync();
      server.expireAccessTokens();
      expect(b.fileStorage.files[await b.files.download(item.id)], data(20));
      server.expireAccessTokens();
      expect((await upload(a, 't2.txt', 3)).status, FileItemStatus.available);
    });

    test('non-transient server error fails the upload', () async {
      server.failNext['Upload'] = [
        apiError(StatusCode.invalidArgument,
            ErrorReason.ERROR_REASON_INVALID_FILE_HEADER, {'field': 'x'})
      ];
      await expectLater(upload(a, 'h', 3), throwsA(isA<FileServerException>()));
      server.failNext['Upload'] = [GrpcError.unimplemented('old')];
      await expectLater(
          upload(a, 'h', 3), throwsA(isA<FilesUnsupportedException>()));
    });

    test('dispose interrupts waiting transfers', () async {
      final conn = StreamController<ConnectionStatus>();
      final e = FilesEngine(
          auth: a.auth,
          keys: a.keys,
          client: FileServiceClient(a.channel, interceptors: [a.auth.interceptor]),
          chunkSize: 16,
          connection: conn.stream);
      conn.add(ConnectionStatus.offline);
      await Future<void>.delayed(Duration.zero);
      server.failNext['Upload'] = [GrpcError.unavailable('down')];
      final f = e.upload(MemoryFileSource('w', data(5)));
      final check = expectLater(f, throwsA(isA<FileTransferCancelledException>()));
      await e.states.firstWhere((s) =>
          s.items.isNotEmpty &&
          s.items.single.transfer?.phase == TransferPhase.waitingForNetwork);
      await e.dispose();
      await check;
      await conn.close();
    });
  });

  test('senderMeta normalizes names and mime', () {
    FileMeta m(String name, [String mime = 'text/plain']) =>
        FilesEngine.senderMeta(MemoryFileSource(name, const [], mime: mime, mtimeMs: -5));
    expect(m('/tmp/dir/a.txt').name, 'a.txt');
    expect(m('C:\\x\\b.txt').name, 'b.txt');
    expect(m('').name, 'file');
    expect(m('a\uD800').name, 'a\uFFFD');
    expect(m('a', 'тип').mime, 'application/octet-stream');
    expect(m('a').mtimeMs, 0);
    final long = m('${'я' * 600}.txt').name;
    expect(long.endsWith('.txt'), isTrue);
    expect(encodeFileMeta(FileMeta(name: long, mime: '')).length, lessThan(1100));
  });

  group('large files', () {
    test('STORAGE_FULL (by reason name) fails once, typed, no retries',
        () async {
      server.failNext['Upload'] = [
        apiErrorNamed(
            StatusCode.resourceExhausted, 'ERROR_REASON_STORAGE_FULL'),
      ];
      await expectLater(
          upload(a, 's.bin', 3), throwsA(isA<FileStorageFullException>()));
      expect(server.calls.where((c) => c == 'Upload'), hasLength(1));
      expect(a.files.state.items.single.transfer!.failure,
          isA<FileStorageFullException>());
    });

    test('4 GiB header math; oversize source rejected before reading',
        () async {
      const size = 4 << 30;
      final h = newFileHeader(
          fileId: '0190a0a0-0000-7000-8000-000000000000',
          epoch: 1,
          senderDeviceId: 'd',
          plaintextSize: size,
          chunkSize: defaultFileChunkSize,
          createdAt: DateTime.utc(2026));
      expect(h.chunkCount, 4096);
      validateFileHeader(h);
      expect(resumeChunk(h, 4095 * defaultFileChunkSize + 7), 4095);
      final big = _HugeSource(size + 1);
      await expectLater(a.files.upload(big),
          throwsA(isA<FileTooLargeException>()
              .having((e) => e.size, 'size', size + 1)));
      expect(big.opened, isFalse, reason: 'rejected before reading');
    });

    test('paced upload through the real channel meter completes', () async {
      final meter = a.channel.meter!..defaultLimit = 0;
      final e = a.newFilesEngine(meter: meter);
      final item =
          await e.upload(MemoryFileSource('p.bin', data(200), pieceSize: 3));
      expect(ns().files.single.header.fileId, item.id);
      expect(ns().files.single.header.chunkCount, 13);
      await e.dispose();
    });

    test('upload whose socket accepts nothing stalls out and is retried',
        () async {
      // A meter no socket reports to: the second chunk waits forever.
      final dead = TransportMeter(defaultLimit: 0);
      final e = a.newFilesEngine(
          meter: dead, idleTimeout: const Duration(milliseconds: 40));
      await expectLater(e.upload(MemoryFileSource('s.bin', data(100))),
          throwsA(isA<FileTransferInterruptedException>()));
      expect(server.calls.where((c) => c == 'Upload').length,
          greaterThan(1), reason: 'stall = transient, retried');
      expect(ns().files, isEmpty);
      await e.dispose();
    });

    test('a server that accepts the upload but never replies frees its slot',
        () async {
      final stalled = Completer<void>();
      final started = Completer<void>();
      ns().uploadChunkGate = (_) {
        started.complete();
        return stalled.future;
      };
      final e = FilesEngine(
        auth: a.auth,
        keys: a.keys,
        client: FileServiceClient(a.channel, interceptors: [a.auth.interceptor]),
        chunkSize: 16,
        uploadConcurrency: 1,
        maxOnlineRetries: 0,
        idleTimeout: const Duration(milliseconds: 150),
      );
      addTearDown(() async {
        stalled.complete();
        await e.dispose();
      });

      final first = e.upload(MemoryFileSource('stalled.bin', data(40)));
      final failed = expectLater(first,
          throwsA(isA<FileTransferInterruptedException>()));
      await started.future.timeout(const Duration(seconds: 2));
      ns().uploadChunkGate = null;

      final second = e.upload(MemoryFileSource('next.bin', data(4)));
      await failed.timeout(const Duration(seconds: 2));
      expect((await second.timeout(const Duration(seconds: 2))).name, 'next.bin');
    });

    test('download that receives nothing for idleTimeout is retried, then '
        'fails as interrupted; no overall deadline otherwise', () async {
      final item = await upload(a, 'd.bin', 40);
      final e = b.newFilesEngine(idleTimeout: const Duration(milliseconds: 60));
      await e.resync();
      server.latency = const Duration(milliseconds: 150);
      await expectLater(
          e.download(item.id), throwsA(isA<FileTransferInterruptedException>()));
      expect(server.calls.where((c) => c == 'Download').length, greaterThan(1));
      server.latency = Duration.zero;
      final path = await e.download(item.id);
      expect(b.fileStorage.files[path], data(40));
      await e.dispose();
    });
  });
}

class _LyingSource implements FileSource {
  @override
  String get name => 'liar.bin';
  @override
  String get mime => '';
  @override
  int get mtimeMs => 0;
  @override
  int get size => 30;
  @override
  Stream<List<int>> openRead() => Stream.value(Uint8List(20));
}


/// Claims a huge size without any data; records whether it was read.
class _HugeSource implements FileSource {
  _HugeSource(this.size);
  bool opened = false;
  @override
  final int size;
  @override
  String get name => 'huge.iso';
  @override
  String get mime => '';
  @override
  int get mtimeMs => 0;
  @override
  Stream<List<int>> openRead() {
    opened = true;
    return const Stream.empty();
  }
}
