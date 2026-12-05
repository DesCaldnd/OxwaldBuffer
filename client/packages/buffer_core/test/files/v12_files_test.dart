import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;
import 'dart:typed_data';

import 'package:buffer_core/api.dart';
import 'package:buffer_core/crypto.dart';
import 'package:buffer_core/src/files/download_journal.dart';
import 'package:buffer_core/src/files/file_io.dart';
import 'package:buffer_core/src/files/files_engine.dart';
import 'package:buffer_core/src/files/models.dart';
import 'package:buffer_core/src/storage/stores.dart';
import 'package:buffer_core/src/sync/models.dart';
import 'package:grpc/grpc.dart';
import 'package:test/test.dart';

import '../support/fake/fake_server.dart';
import '../support/harness.dart';

Uint8List data(int n, [int seed = 1]) =>
    Uint8List.fromList(List.generate(n, (i) => (i * 31 + seed) & 0xff));

Future<void> until(bool Function() cond, {String what = 'condition'}) async {
  final sw = Stopwatch()..start();
  while (!cond()) {
    if (sw.elapsed > const Duration(seconds: 5)) {
      fail('timeout waiting for $what');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

/// A source whose content can change between reads.
class MutableSource implements FileSource {
  MutableSource(this.bytes);
  Uint8List bytes;
  int reads = 0;
  @override
  String get name => 'm.bin';
  @override
  String get mime => 'application/octet-stream';
  @override
  int get mtimeMs => 0;
  @override
  int get size => bytes.length;
  @override
  Stream<List<int>> openRead() async* {
    reads++;
    for (var i = 0; i < bytes.length; i += 5) {
      yield bytes.sublist(i, i + 5 > bytes.length ? bytes.length : i + 5);
    }
  }
}

/// Serves [inner] but blocks forever after [after] bytes (a stuck read).
class BlockingSource implements FileSource {
  BlockingSource(this.inner, this.after);
  final FileSource inner;
  final int after;
  bool blocked = false;

  /// Completing it (with an error) ends the stuck read.
  final release = Completer<void>();
  @override
  String get name => inner.name;
  @override
  String get mime => inner.mime;
  @override
  int get mtimeMs => inner.mtimeMs;
  @override
  int get size => inner.size;
  @override
  Stream<List<int>> openRead() async* {
    final all = await inner.openRead().expand((b) => b).toList();
    yield all.sublist(0, after);
    blocked = true;
    await release.future;
  }
}

void main() {
  group('upload journal', () {
    Uint8List h(int i) => Uint8List.fromList(List.filled(32, i));
    UploadRecord rec(String id, {int chunks = 3}) => UploadRecord(
        fileId: id,
        header: FileHeader(fileId: id, chunkCount: chunks),
        name: 'n',
        mime: 'm',
        size: 10,
        mtimeMs: 5,
        sourceKey: '/p');

    for (final make in <String, UploadJournal Function(KeyValueStore)>{
      'memory': (_) => MemoryUploadJournal(),
      'kv': (kv) => KvUploadJournal(kv, 'ns1'),
    }.entries) {
      test('${make.key}: put, append, load, replace, remove', () async {
        final kv = InMemoryKvStore();
        final j = make.value(kv);
        await j.put(rec('a', chunks: 200));
        for (var i = 0; i < 130; i++) {
          await j.addChunkHash('a', i, h(i & 0xff));
        }
        await expectLater(j.addChunkHash('a', 5, h(1)), throwsStateError);
        await expectLater(j.addChunkHash('zz', 0, h(1)), throwsStateError);
        await expectLater(j.addChunkHash('a', 130, [1]), throwsArgumentError);
        var all = await j.load();
        expect(all['a']!.chunkHashes, hasLength(130));
        expect(all['a']!.chunkHashes[129], h(129));
        expect(all['a']!.sourceKey, '/p');
        expect(all['a']!.mtimeMs, 5);
        if (j is KvUploadJournal) {
          // A fresh instance reads the same state.
          all = await KvUploadJournal(kv, 'ns1').load();
          expect(all['a']!.chunkHashes, hasLength(130));
          expect(all['a']!.chunkHashes[64], h(64));
        }
        await j.put(rec('a', chunks: 200)
          ..chunkHashes.addAll([h(7), h(8)]));
        all = await j.load();
        expect(all['a']!.chunkHashes, [h(7), h(8)]);
        if (j is KvUploadJournal) {
          all = await KvUploadJournal(kv, 'ns1').load();
          expect(all['a']!.chunkHashes, [h(7), h(8)]);
        }
        await j.put(rec('b'));
        await j.remove('a');
        await j.remove('nope');
        expect((await j.load()).keys, ['b']);
        if (j is KvUploadJournal) {
          expect(kv.data.keys.where((k) => k.contains('.a.')), isEmpty);
        }
      });
    }

    test('kv: corrupt journal is dropped', () async {
      final kv = InMemoryKvStore();
      kv.data['buffer.files.ns1.uploads'] = '{not json';
      expect(await KvUploadJournal(kv, 'ns1').load(), isEmpty);
    });

    test('download record keeps chunk hashes', () {
      final r = DownloadRecord(
          fileId: 'f',
          header: FileHeader(fileId: 'f'),
          tempPath: 't',
          targetPath: 'x',
          exactPath: true,
          name: 'x',
          chunkHashes: [h(1), h(2)]);
      final back = DownloadRecord.fromJson(
          jsonDecode(jsonEncode(r.toJson())) as Map<String, dynamic>);
      expect(back.chunkHashes, [h(1), h(2)]);
      expect(DownloadRecord.fromJson(
              jsonDecode(jsonEncode(r.withHashes([]).toJson()))
                  as Map<String, dynamic>)
          .chunkHashes, isEmpty);
    });
  });

  group('FileEncryptor fromChunk', () {
    test('re-encrypts identical chunks from an offset', () async {
      final key = Uint8List(32)..[0] = 1;
      final h = newFileHeader(
          fileId: 'f',
          epoch: 1,
          senderDeviceId: 'd',
          plaintextSize: 50,
          chunkSize: 16);
      await encryptFileMeta(key, 'ns', h, const FileMeta(name: 'a', mime: ''));
      final enc = FileEncryptor(namespace: 'ns', key: key, header: h);
      Stream<List<int>> src() => Stream.fromIterable([data(7), data(43, 3)]);
      final all = await enc.encryptStream(src()).toList();
      final tail = await enc.encryptStream(src(), fromChunk: 2).toList();
      expect([for (final c in tail) c.index], [2, 3]);
      expect(tail[0].ciphertext, all[2].ciphertext);
      expect(tail[1].ciphertext, all[3].ciphertext);
      expect(tail[1].isLast, isTrue);
      await expectLater(enc.encryptStream(src(), fromChunk: 4).toList(),
          throwsA(isA<CryptoFormatException>()));
      await expectLater(
          enc.encryptStream(Stream.value(data(40)), fromChunk: 1).toList(),
          throwsA(isA<FileSourceChangedException>()));
    });
  });

  group('defaultUploadSource', () {
    test('reopens an unchanged file, refuses changed/missing ones',
        () async {
      final dir = await io.Directory.systemTemp.createTemp('buf');
      addTearDown(() => dir.delete(recursive: true));
      final f = io.File('${dir.path}/a.bin')..writeAsBytesSync(data(10));
      final src = await LocalFileSource.open(f.path, mime: 'x/y');
      expect(src.reopenKey, f.path);
      UploadRecord r({int? size, int? mtime, String? key}) => UploadRecord(
          fileId: 'id',
          header: FileHeader(),
          name: 'a.bin',
          mime: 'x/y',
          size: size ?? src.size,
          mtimeMs: mtime ?? src.mtimeMs,
          sourceKey: key);
      final back = await FilesEngine.defaultUploadSource(r(key: f.path));
      expect(back!.size, 10);
      expect(back.mime, 'x/y');
      expect(await FilesEngine.defaultUploadSource(r(key: f.path, size: 11)),
          isNull);
      expect(await FilesEngine.defaultUploadSource(r(key: f.path, mtime: 1)),
          isNull);
      expect(await FilesEngine.defaultUploadSource(r()), isNull);
      expect(
          await FilesEngine.defaultUploadSource(
              r(key: '${dir.path}/missing')),
          isNull);
    });
  });

  late FakeBufferServer server;
  late TestDevice a;
  late TestDevice b;
  FakeNamespace ns() => server.namespaces['family']!;

  Future<void> start() async {
    server = FakeBufferServer();
    await server.addNamespace('family', 'pw');
    await server.start();
    a = TestDevice(server, name: 'A');
    b = TestDevice(server, name: 'B');
    await a.loginAndKeys();
    await b.loginAndKeys();
    await a.keys.sweep();
    await b.keys.syncEnvelopes();
  }

  Future<void> stop() async {
    await a.close();
    await b.close();
    await server.stop();
  }

  Map<String, Uint8List> saved() => b.fileStorage.files;

  Future<SignatureStatus?> downloadOnB(String id) async {
    await b.files.resync();
    final path = await b.files.download(id);
    expect(saved()[path], isNotNull);
    return b.files.state.items.firstWhere((i) => i.id == id).signature;
  }

  group('signatures (CONTRACT.md §13.3)', () {
    setUp(start);
    tearDown(stop);

    test('upload is signed; download verifies', () async {
      final events = <FileEvent>[];
      b.files.events.listen(events.add);
      final up = await a.files.upload(MemoryFileSource('s.bin', data(100)));
      expect(up.signature, SignatureStatus.verified);
      expect(ns().fileSignatures[up.id], hasLength(64));
      expect(ns().files.first.signed, isTrue);
      expect(await downloadOnB(up.id), SignatureStatus.verified);
      expect(saved().values.single, data(100));
      await until(() => events.whereType<FileDownloadedEvent>().isNotEmpty);
      final ev = events.whereType<FileDownloadedEvent>().single;
      expect(ev.item.signature, SignatureStatus.verified);
      expect(ev.item.signed, isTrue);
    });

    test('tampered signature → invalid (file still saved, flagged)',
        () async {
      final up = await a.files.upload(MemoryFileSource('s.bin', data(40)));
      ns().tamperSignature = List.filled(64, 3);
      expect(await downloadOnB(up.id), SignatureStatus.invalid);
    });

    test('no trailer from a signing device → missing', () async {
      final up = await a.files.upload(MemoryFileSource('s.bin', data(40)));
      ns().fileSignatures.clear();
      final st = await downloadOnB(up.id);
      expect(st, SignatureStatus.missing);
      expect(st!.untrusted, isTrue);
    });

    test('unsigned upload from a device with a registered key → missing',
        () async {
      a.auth.signingKeyRegistered = false;
      final up = await a.files.upload(MemoryFileSource('s.bin', data(40)));
      expect(up.signature, SignatureStatus.unverified);
      expect(ns().fileSignatures, isEmpty);
      expect(await downloadOnB(up.id), SignatureStatus.missing);
    });

    test('server downgraded to pre-v1.2: trailer still requested; '
        'unsigned content of a signing device → missing', () async {
      server.contractRevision = 0;
      await a.auth.probeContractRevision();
      await b.auth.probeContractRevision();
      expect(b.auth.downgradeSuspected, isTrue);
      final up = await a.files.upload(MemoryFileSource('s.bin', data(40)));
      expect(ns().fileSignatures, isEmpty);
      expect(await downloadOnB(up.id), SignatureStatus.missing);
    });

    test('resumed download completes chunks_hash from persisted hashes',
        () async {
      final up = await a.files.upload(MemoryFileSource('r.bin', data(100)));
      ns().downloadCutAfter = 3;
      expect(await downloadOnB(up.id), SignatureStatus.verified);
      expect(ns().downloadFrom, [0, 3]);
      expect(saved().values.single, data(100));
    });

    test('long download checkpoints chunk hashes', () async {
      final up =
          await a.files.upload(MemoryFileSource('l.bin', data(16 * 40)));
      ns().downloadCutAfter = 35;
      expect(await downloadOnB(up.id), SignatureStatus.verified);
      expect(ns().downloadFrom, [0, 35]);
      expect(saved().values.single, data(16 * 40));
    });

    test('resume after restart uses hashes from the journal', () async {
      final up = await a.files.upload(MemoryFileSource('r.bin', data(100)));
      await b.files.resync();
      ns().downloadCutAfter = 4;
      b.files = b.newFilesEngine();
      await b.files.resync();
      // Offline engine: the cut download waits; dispose keeps the journal.
      b.files.onConnection(ConnectionStatus.offline);
      final f = b.files.download(up.id);
      await until(() => b.fileJournal.records[up.id]?.chunkHashes.length == 4,
          what: 'hashes persisted');
      await b.files.dispose();
      await expectLater(f, throwsA(anything));
      b.files = b.newFilesEngine();
      await b.files.resync();
      await until(() => saved().containsKey('/dl/r.bin'), what: 'resumed');
      expect(ns().downloadFrom, [0, 4]);
      expect(saved()['/dl/r.bin'], data(100));
      expect(b.files.state.items.single.signature, SignatureStatus.verified);
    });

    test('misplaced signature trailer is a corruption', () async {
      final up = await a.files.upload(MemoryFileSource('r.bin', data(40)));
      // Drop the last chunk: the signature now precedes completion.
      final cs = ns().fileChunks[up.id]!;
      ns().fileChunks[up.id] = cs.sublist(0, cs.length - 1);
      await b.files.resync();
      await expectLater(b.files.download(up.id),
          throwsA(isA<FileCorruptedException>()));
    });
  });

  group('resumable upload (CONTRACT.md §13.8)', () {
    setUp(start);
    tearDown(stop);

    test('broken stream resumes from next_chunk with the same file id',
        () async {
      ns().uploadCutAfter = 3;
      final up = await a.files.upload(MemoryFileSource('big.bin', data(100)));
      expect(ns().resumes, [(up.id, 3)]);
      expect(ns().files.single.header.fileId, up.id);
      expect(ns().partials, isEmpty);
      expect(ns().reservedBytes, 0);
      expect(server.calls, contains('GetUploadStatus'));
      expect(a.files.uploadJournal is MemoryUploadJournal, isTrue);
      expect((a.files.uploadJournal as MemoryUploadJournal).records, isEmpty);
      expect(up.signature, SignatureStatus.verified);
      expect(await downloadOnB(up.id), SignatureStatus.verified);
      expect(saved().values.single, data(100));
    });

    test('write-ahead: header and hashes are persisted before sending',
        () async {
      final journal = a.files.uploadJournal as MemoryUploadJournal;
      final seen = <int>[];
      ns().uploadChunkGate = (id) async {
        // Every chunk the server receives has its hash persisted already.
        seen.add(journal.records[id]!.chunkHashes.length);
      };
      await a.files.upload(MemoryFileSource('w.bin', data(50)));
      expect(seen, hasLength(4));
      for (var i = 0; i < seen.length; i++) {
        expect(seen[i], greaterThanOrEqualTo(i + 1));
      }
    });

    test('changed source on resume → restart with a new file id', () async {
      final src = MutableSource(data(100));
      var first = true;
      final resumable = <String>[];
      int? chunksBeforeCleanup;
      server.onCall = (m) async {
        if (m == 'GetUploadStatus' && first) {
          first = false;
          resumable.addAll(ns().partials.keys);
          src.bytes = data(100, 9); // same size, different content
        }
        if (m == 'DeleteFile' && resumable.isNotEmpty) {
          chunksBeforeCleanup = ns().partials[resumable.single]?.chunks.length;
        }
      };
      ns().uploadCutAfter = 3;
      final up = await a.files.upload(src);
      // The resumed call is cancelled at the first mismatching chunk; whether
      // the server saw its resume message first is a race.
      expect(resumable, hasLength(1));
      final oldId = resumable.single;
      expect(ns().resumes.map((r) => r.$1), everyElement(oldId));
      expect(up.id, isNot(oldId));
      // The mismatching ciphertext was never sent, and the abandoned
      // reservation is released before retrying with a new ID.
      expect(chunksBeforeCleanup, 3);
      expect(ns().partials[oldId], isNull);
      expect(await downloadOnB(up.id), SignatureStatus.verified);
      expect(saved().values.single, data(100, 9));
    });

    test('source now shorter on resume → restart with the new content',
        () async {
      final src = MutableSource(data(100));
      final resumable = <String>[];
      server.onCall = (m) async {
        if (m == 'GetUploadStatus') {
          resumable.addAll(ns().partials.keys);
          src.bytes = data(90);
        }
      };
      ns().uploadCutAfter = 3;
      final up = await a.files.upload(src);
      // The resumed call is cancelled as soon as the source turns out
      // shorter; whether the server saw its resume message first is a race
      // (ns().resumes is empty or holds the old id).
      expect(resumable, hasLength(1));
      expect(ns().resumes.map((r) => r.$1), everyElement(resumable.single));
      expect(up.id, isNot(resumable.single));
      expect(up.size, 90);
    });

    test('different header on the server → restart', () async {
      server.onCall = (m) async {
        if (m != 'GetUploadStatus') return;
        for (final p in ns().partials.values) {
          p.header.createdAt = ts(DateTime(2001));
        }
      };
      ns().uploadCutAfter = 2;
      final up = await a.files.upload(MemoryFileSource('h.bin', data(60)));
      expect(ns().resumes, isEmpty);
      expect(ns().files.single.header.fileId, up.id);
      expect(ns().partials, isEmpty);
    });

    test('expired partial (UPLOAD_NOT_FOUND) → restart', () async {
      server.onCall = (m) async {
        if (m != 'GetUploadStatus') return;
        for (final p in ns().partials.values) {
          p.expiresAt = DateTime(2000);
        }
      };
      ns().uploadCutAfter = 2;
      final up = await a.files.upload(MemoryFileSource('e.bin', data(60)));
      expect(ns().resumes, isEmpty);
      expect(ns().partials, isEmpty);
      expect(ns().reservedBytes, 0);
      expect(ns().files.single.header.fileId, up.id);
    });

    test('committed upload with lost response → COMMITTED status',
        () async {
      server.onCall = (m) async {
        if (m != 'GetUploadStatus') return;
        // The commit happened, but the client never saw the response.
        for (final e in ns().partials.entries.toList()) {
          final h = e.value.header;
          ns().partials.remove(e.key);
          ns().reservedBytes -= e.value.reserved;
          ns().files.insert(
              0,
              FileInfo(
                  header: h,
                  receivedAt: ts(DateTime.now()),
                  expiresAt: ts(DateTime.now().add(const Duration(days: 1))),
                  senderDisplayName: 'A'));
          ns().fileChunks[h.fileId] = e.value.chunks;
        }
      };
      ns().uploadCutAfter = 4;
      final src = MemoryFileSource('c.bin', data(64));
      final up = await a.files.upload(src);
      expect(ns().resumes, isEmpty);
      expect(up.status, FileItemStatus.available);
      expect(ns().files, hasLength(1));
      expect(ns().files.single.header.fileId, up.id);
    });

    test('GetUploadStatus UNIMPLEMENTED → restart', () async {
      server.onCall = (m) async {
        if (m == 'GetUploadStatus') {
          server.onCall = null;
          throw const GrpcError.unimplemented('old');
        }
      };
      ns().uploadCutAfter = 2;
      final up = await a.files.upload(MemoryFileSource('u.bin', data(60)));
      expect(ns().resumes, isEmpty);
      expect(ns().files.single.header.fileId, up.id);
    });

    test('resume answered FILE_ALREADY_EXISTS → committed file is used',
        () async {
      var n = 0;
      server.onCall = (m) async {
        if (m != 'GetUploadStatus') return;
        if (n++ == 0) {
          server.failNext['Upload'] = [
            apiError(StatusCode.alreadyExists,
                ErrorReason.ERROR_REASON_FILE_ALREADY_EXISTS),
          ];
          return;
        }
        for (final e in ns().partials.entries.toList()) {
          ns().partials.remove(e.key);
          ns().reservedBytes -= e.value.reserved;
          ns().files.insert(
              0,
              FileInfo(
                  header: e.value.header,
                  receivedAt: ts(DateTime.now()),
                  senderDisplayName: 'A'));
        }
      };
      ns().uploadCutAfter = 2;
      final up = await a.files.upload(MemoryFileSource('x.bin', data(60)));
      expect(ns().files, hasLength(1));
      expect(ns().files.single.header.fileId, up.id);
      expect(server.calls.where((c) => c == 'GetUploadStatus'), hasLength(2));
    });

    test('resume answered FILE_ALREADY_EXISTS without a commit → restart',
        () async {
      var n = 0;
      server.onCall = (m) async {
        if (m != 'GetUploadStatus') return;
        if (n++ == 0) {
          server.failNext['Upload'] = [
            apiError(StatusCode.alreadyExists,
                ErrorReason.ERROR_REASON_FILE_ALREADY_EXISTS),
          ];
          return;
        }
        for (final p in ns().partials.values) {
          p.expiresAt = DateTime(2000);
        }
      };
      ns().uploadCutAfter = 2;
      final up = await a.files.upload(MemoryFileSource('x.bin', data(60)));
      expect(ns().files.single.header.fileId, up.id);
      expect(ns().resumes, isEmpty);
    });

    test('UPLOAD_OFFSET_MISMATCH is retried', () async {
      var n = 0;
      server.onCall = (m) async {
        if (m == 'GetUploadStatus' && n++ == 0) {
          for (final p in ns().partials.values) {
            p.active = true;
          }
        } else if (m == 'GetUploadStatus') {
          for (final p in ns().partials.values) {
            p.active = false;
          }
        }
      };
      ns().uploadCutAfter = 2;
      final up = await a.files.upload(MemoryFileSource('o.bin', data(60)));
      expect(ns().resumes, [(up.id, 2)]);
      expect(server.calls.where((c) => c == 'GetUploadStatus'), hasLength(2));
    });

    test('persistent UPLOAD_OFFSET_MISMATCH → restart', () async {
      server.onCall = (m) async {
        if (m != 'GetUploadStatus') return;
        for (final p in ns().partials.values) {
          p.active = true;
        }
      };
      ns().uploadCutAfter = 2;
      final up = await a.files.upload(MemoryFileSource('o.bin', data(60)));
      expect(ns().resumes, isEmpty);
      expect(ns().files.single.header.fileId, up.id);
      expect(server.calls.where((c) => c == 'GetUploadStatus'), hasLength(3));
    });

    test('rotation before the resume commit → STALE_EPOCH → new key',
        () async {
      var rotated = false;
      server.onCall = (m) async {
        if (m == 'GetUploadStatus' && !rotated) {
          rotated = true;
          await b.keys.rotate(EpochReason.EPOCH_REASON_MANUAL);
        }
      };
      ns().uploadCutAfter = 2;
      final up = await a.files.upload(MemoryFileSource('k.bin', data(60)));
      expect(ns().resumes, hasLength(1));
      expect(ns().files.single.header.epoch, 2);
      expect(ns().files.single.header.fileId, up.id);
      expect(ns().partials, isEmpty);
      expect(await downloadOnB(up.id), SignatureStatus.verified);
    });

    test('resume disabled (upload_resume_seconds = 0): restart', () async {
      ns().limits.uploadResumeSeconds = 0;
      await a.auth.applySettings(limits: ns().limits.deepCopy());
      expect(a.files.uploadResumeSupported, isFalse);
      ns().uploadCutAfter = 2;
      final up = await a.files.upload(MemoryFileSource('d.bin', data(60)));
      expect(ns().resumes, isEmpty);
      expect(server.calls, isNot(contains('GetUploadStatus')));
      expect(ns().partials, isEmpty);
      expect(ns().files.single.header.fileId, up.id);
      expect((a.files.uploadJournal as MemoryUploadJournal).records, isEmpty);
    });

    test('app restart: journaled upload resumes in the next session',
        () async {
      final src = MemoryFileSource('big.bin', data(100));
      final blocking = BlockingSource(src, 48);
      final f = a.files.upload(blocking);
      await until(() => blocking.blocked, what: 'source blocked');
      final records = (a.files.uploadJournal as MemoryUploadJournal).records;
      final id = records.keys.single;
      await until(() => ns().log.isNotEmpty && records[id]!.chunkHashes.length == 3);
      await a.files.dispose();
      blocking.release.completeError(StateError('app closing'));
      await expectLater(f, throwsA(isA<FileTransferCancelledException>()));
      await until(() => ns().partials.containsKey(id), what: 'partial kept');
      final journal = a.files.uploadJournal;
      expect((await journal.load())[id], isNotNull);

      final resolved = <String>[];
      final events = <FileEvent>[];
      final e2 = FilesEngine(
          auth: a.auth,
          keys: a.keys,
          client: FileServiceClient(a.channel,
              interceptors: [a.auth.interceptor]),
          storage: a.fileStorage,
          journal: a.fileJournal,
          uploadJournal: journal,
          resolveUploadSource: (r) async {
            resolved.add(r.fileId);
            return src;
          },
          chunkSize: 16,
          delay: (_) async {},
          defaultDirectory: '/dl');
      e2.events.listen(events.add);
      await e2.resync();
      await until(() => events.whereType<FileUploadedEvent>().isNotEmpty,
          what: 'resumed upload committed');
      expect(resolved, [id]);
      expect(ns().resumes.single.$1, id);
      expect(ns().files.single.header.fileId, id);
      expect(await journal.load(), isEmpty);
      await e2.dispose();
      expect(await downloadOnB(id), SignatureStatus.verified);
      expect(saved().values.single, data(100));
    });

    test('app restart: unresolvable source / committed file drop records',
        () async {
      final journal = MemoryUploadJournal();
      final up = await a.files.upload(MemoryFileSource('x.bin', data(20)));
      await journal.put(UploadRecord(
          fileId: up.id,
          header: ns().files.single.header,
          name: 'x.bin',
          mime: '',
          size: 20,
          mtimeMs: 0));
      await journal.put(UploadRecord(
          fileId: 'gone',
          header: FileHeader(fileId: 'gone'),
          name: 'y',
          mime: '',
          size: 20,
          mtimeMs: 0));
      final e2 = FilesEngine(
          auth: a.auth,
          keys: a.keys,
          client: FileServiceClient(a.channel,
              interceptors: [a.auth.interceptor]),
          storage: a.fileStorage,
          uploadJournal: journal,
          chunkSize: 16,
          defaultDirectory: '/dl');
      await e2.resync();
      expect(journal.records, isEmpty);
      await e2.dispose();
    });

    test('cancel drops the journal record', () async {
      final block = Completer<void>();
      ns().uploadChunkGate = (id) => block.future;
      final f = a.files.upload(MemoryFileSource('c.bin', data(60)));
      final journal = a.files.uploadJournal as MemoryUploadJournal;
      await until(() => journal.records.isNotEmpty);
      await a.files.cancel(journal.records.keys.single);
      await expectLater(f, throwsA(isA<FileTransferCancelledException>()));
      block.complete();
      await until(() => journal.records.isEmpty);
    });

    test('cancel releases the server partial and its reservation', () async {
      final block = Completer<void>();
      ns().uploadChunkGate = (id) => block.future;
      final f = a.files.upload(MemoryFileSource('c.bin', data(60)));
      final journal = a.files.uploadJournal as MemoryUploadJournal;
      await until(() => journal.records.isNotEmpty);
      await until(() => ns().reservedBytes > 0);
      await a.files.cancel(journal.records.keys.single);
      await expectLater(f, throwsA(isA<FileTransferCancelledException>()));
      block.complete();
      await until(() => server.calls.contains('DeleteFile'),
          what: 'DeleteFile');
      await until(() => ns().partials.isEmpty && ns().reservedBytes == 0,
          what: 'partial released');
    });
  });
}
