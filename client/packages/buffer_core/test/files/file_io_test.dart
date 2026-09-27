import 'dart:io';
import 'dart:typed_data';

import 'package:buffer_core/api.dart' hide Platform;
import 'package:buffer_core/src/files/download_journal.dart';
import 'package:buffer_core/src/files/file_io.dart';
import 'package:buffer_core/src/files/models.dart';
import 'package:buffer_core/src/storage/stores.dart';
import 'package:fixnum/fixnum.dart';
import 'package:test/test.dart';

void main() {
  group('LocalFileStorage / LocalFileSource', () {
    late Directory dir;
    const fs = LocalFileStorage();
    setUp(() async => dir = await Directory.systemTemp.createTemp('buffer-io-'));
    tearDown(() async => dir.delete(recursive: true));

    test('append with truncate, length, exists, move without overwrite',
        () async {
      final part = fs.join(dir.path, 'sub/a.txt.bufferpart');
      expect(await fs.length(part), isNull);
      expect(await fs.exists(part), isFalse);
      var sink = await fs.openAppend(part, truncateTo: 0);
      await sink.add([1, 2, 3, 4, 5]);
      await sink.flush();
      await sink.close();
      expect(await fs.length(part), 5);
      sink = await fs.openAppend(part, truncateTo: 2);
      await sink.add([9]);
      await sink.close();
      expect(await File(part).readAsBytes(), [1, 2, 9]);

      final target = fs.join('${dir.path}/sub/', 'a.txt');
      File(target).writeAsStringSync('existing');
      expect(await fs.move(part, target), isFalse);
      expect(File(target).readAsStringSync(), 'existing');
      final t2 = fs.join(dir.path, 'sub/a (1).txt');
      expect(await fs.move(part, t2), isTrue);
      expect(await File(t2).readAsBytes(), [1, 2, 9]);
      File(part).writeAsBytesSync([7]);
      expect(await fs.move(part, target, replace: true), isTrue);
      expect(await File(target).readAsBytes(), [7]);

      final when = DateTime.fromMillisecondsSinceEpoch(1767225600000);
      await fs.setModified(target, when);
      expect(File(target).lastModifiedSync(), when);
      await fs.delete(target);
      await fs.delete(target); // already gone
      expect(await fs.exists(target), isFalse);
    });

    test('LocalFileSource stats and streams the file', () async {
      final p = '${dir.path}${Platform.pathSeparator}doc.pdf';
      File(p).writeAsBytesSync(List.generate(300, (i) => i & 0xff));
      final src = await LocalFileSource.open(p, mime: 'application/pdf');
      expect(src.name, 'doc.pdf');
      expect(src.size, 300);
      expect(src.mime, 'application/pdf');
      expect(src.mtimeMs, greaterThan(0));
      final read = await src.openRead().expand((b) => b).toList();
      expect(read, hasLength(300));
      expect(LocalFileSource('/x/y/z.bin', size: 1).name, 'z.bin');
      expect(LocalFileSource('C:\\x\\w.bin', size: 1, name: 'n').name, 'n');
      await expectLater(LocalFileSource.open(dir.path),
          throwsA(isA<FileSystemException>()));
    });
  });

  test('MemoryFileSource yields pieces; empty yields nothing', () async {
    final s = MemoryFileSource('a', List.filled(10, 1), pieceSize: 4);
    expect(await s.openRead().map((p) => p.length).toList(), [4, 4, 2]);
    expect(await MemoryFileSource('e', const []).openRead().toList(), isEmpty);
  });

  test('MemoryFileStorage basics and fault injection', () async {
    final fs = MemoryFileStorage();
    expect(fs.join('/d/', 'x'), '/d/x');
    final sink = await fs.openAppend('/d/x', truncateTo: 0);
    fs.failNextWrite = const FileSystemException('disk full');
    await expectLater(sink.add([1]), throwsA(isA<FileSystemException>()));
    await sink.add([1, 2]);
    await sink.flush();
    await sink.close();
    expect(await fs.length('/d/x'), 2);
    expect(() => fs.move('/nope', '/d/y'), throwsA(isA<StateError>()));
  });

  group('KvDownloadJournal', () {
    DownloadRecord rec(String id) => DownloadRecord(
          fileId: id,
          header: FileHeader(fileId: id, plaintextSize: Int64(5), chunkSize: 16),
          tempPath: '/d/$id.bufferpart',
          targetPath: '/d/$id',
          exactPath: id == 'b',
          name: id,
        );

    test('persists across instances', () async {
      final kv = InMemoryKvStore();
      final j = KvDownloadJournal(kv, 'ns1');
      expect(await j.load(), isEmpty);
      await j.put(rec('a'));
      await j.put(rec('b'));
      await j.remove('a');
      await j.remove('zzz');
      final j2 = KvDownloadJournal(kv, 'ns1');
      final m = await j2.load();
      expect(m.keys, ['b']);
      expect(m['b']!.exactPath, isTrue);
      expect(m['b']!.header.plaintextSize.toInt(), 5);
      expect(m['b']!.targetPath, '/d/b');
      expect(await KvDownloadJournal(kv, 'other').load(), isEmpty);
    });

    test('corrupt JSON is ignored', () async {
      final kv = InMemoryKvStore();
      await kv.write('buffer.files.ns1.downloads', '{not json');
      expect(await KvDownloadJournal(kv, 'ns1').load(), isEmpty);
    });
  });

  group('models', () {
    test('FileTransfer / FileItem / FilesQuota / FilesState helpers', () {
      const t = FileTransfer(
          direction: TransferDirection.download,
          phase: TransferPhase.running,
          bytesDone: 25,
          totalBytes: 100);
      expect(t.progress, 0.25);
      expect(t.isActive, isTrue);
      final done = t.copyWith(phase: TransferPhase.completed, savedPath: '/p');
      expect(done.isActive, isFalse);
      expect(done.savedPath, '/p');
      expect(done.toString(), contains('completed'));
      expect(
          const FileTransfer(
                  direction: TransferDirection.upload,
                  phase: TransferPhase.completed)
              .progress,
          1);
      expect(
          const FileTransfer(
                  direction: TransferDirection.upload, phase: TransferPhase.queued)
              .progress,
          0);

      final info = FileInfo(
          header: FileHeader(
              fileId: 'f',
              epoch: 2,
              plaintextSize: Int64(9),
              createdAt: Timestamp(seconds: Int64(100))));
      final item = FileItem(info: info, status: FileItemStatus.uploading);
      expect(item.time, DateTime.fromMillisecondsSinceEpoch(100000, isUtc: true));
      expect(item.expiresAt, isNull);
      expect(item.daysLeft(DateTime.now()), isNull);
      expect(item.canDownload, isFalse);
      expect(item.name, isNull);
      expect(item.copyWith(transfer: t).copyWith(clearTransfer: true).transfer,
          isNull);
      expect(item.toString(), contains('uploading'));

      const q = FilesQuota(usedBytes: 10, quotaBytes: 5);
      expect(q.freeBytes, 0);
      expect(const FilesQuota(usedBytes: 1, quotaBytes: 0).freeBytes, 0);
      expect(q.toString(), contains('10/5'));
      expect(q.hashCode, const FilesQuota(usedBytes: 10, quotaBytes: 5).hashCode);

      final s = const FilesState().copyWith(
          supported: true,
          items: [item],
          quota: q,
          maxFileBytes: 3,
          fileTtl: const Duration(hours: 1),
          loading: true,
          defaultDirectory: '/d');
      expect(s.byId('f'), same(item));
      expect(s.byId('g'), isNull);
      expect(s.maxFileBytes, 3);
      expect(s.defaultDirectory, '/d');
    });

    test('failure messages', () {
      final all = <FileFailure>[
        const FilesUnsupportedException(),
        const FileTooLargeException(2, 1),
        const FilesQuotaExceededException(size: 1, usedBytes: 2, quotaBytes: 3),
        const FileGoneException('f'),
        const FileCorruptedException('f', 'x'),
        const FileKeyMissingException(3),
        const FileTransferCancelledException('f'),
        const FileTransferInterruptedException('x'),
        const FileIoException('x'),
        const FileServerException('x'),
      ];
      for (final f in all) {
        expect(f.toString(), isNotEmpty);
      }
    });
  });

  test('Uint8List source bytes are copied', () {
    final b = Uint8List.fromList([1, 2]);
    final s = MemoryFileSource('a', b);
    b[0] = 9;
    expect(s.bytes[0], 1);
  });
}
