import 'dart:typed_data';

import 'package:buffer_core/api.dart';
import 'package:buffer_core/src/files/file_io.dart';
import 'package:buffer_core/src/files/models.dart';
import 'package:buffer_core/src/sync/models.dart';
import 'package:test/test.dart';

import '../support/fake/fake_server.dart';
import '../support/harness.dart';

Future<void> until(bool Function() cond, {String what = 'condition'}) async {
  final sw = Stopwatch()..start();
  while (!cond()) {
    if (sw.elapsed > const Duration(seconds: 5)) fail('timeout waiting for $what');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

Uint8List data(int n) =>
    Uint8List.fromList(List.generate(n, (i) => (i * 7 + 3) & 0xff));

/// FilesEngine wired to SyncEngine like the real session.
void main() {
  late FakeBufferServer server;
  late TestDevice a;
  late TestDevice b;
  FakeNamespace ns() => server.namespaces['family']!;

  setUp(() async {
    server = FakeBufferServer();
    await server.addNamespace('family', 'pw');
    await server.start();
    a = TestDevice(server, name: 'A')..wireFiles();
    b = TestDevice(server, name: 'B')..wireFiles();
    await a.loginAndKeys();
    await b.loginAndKeys();
    await a.keys.sweep();
    await b.keys.syncEnvelopes();
    for (final d in [a, b]) {
      d.sync.start();
      await until(() => d.sync.connection == ConnectionStatus.online,
          what: 'online');
      await until(() => d.files.state.supported == true, what: 'files listed');
    }
  });
  tearDown(() async {
    await a.close();
    await b.close();
    await server.stop();
  });

  test('FileAdded / FileDeleted events keep feeds and quota in sync', () async {
    final bEvents = <FileEvent>[];
    b.files.events.listen(bEvents.add);
    final item = await a.files.upload(MemoryFileSource('a.txt', data(50)));
    await until(() => b.files.state.items.isNotEmpty, what: 'B sees file');
    final seen = b.files.state.items.single;
    expect(seen.id, item.id);
    expect(seen.name, 'a.txt');
    expect(b.files.state.quota.usedBytes, 50);
    await until(() => bEvents.whereType<FileAddedEvent>().isNotEmpty);
    // The sender's own FileAdded does not double-count.
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(a.files.state.quota.usedBytes, 50);
    expect(a.files.state.items.single.fromSelf, isTrue);
    expect(a.keys.liveEpochs!(), {1});

    await a.files.delete(item.id);
    expect(a.files.state.items, isEmpty);
    expect(a.files.state.quota.usedBytes, 0);
    await until(() => b.files.state.items.isEmpty, what: 'B removes file');
    expect(b.files.state.quota.usedBytes, 0);
    await until(() => bEvents.whereType<FileDeletedEvent>().isNotEmpty);
    final del = bEvents.whereType<FileDeletedEvent>().single;
    expect(del.reason, FileDeletedReason.FILE_DELETED_REASON_USER);
    expect(del.name, 'a.txt');
    // Idempotent: unknown id is success.
    await a.files.delete(item.id);
    // Late FileAdded for a deleted id is ignored.
    b.files.onFileAdded(item.info);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(b.files.state.items, isEmpty);
  });

  test('non-resumed Welcome re-lists the feed', () async {
    await a.files.upload(MemoryFileSource('x', data(5)));
    ns().files.clear(); // e.g. janitor while B missed the events
    ns().generation = 'gen-2';
    b.sync.reconnectNow();
    await until(() => b.files.state.items.isEmpty, what: 'relist');
  });

  test('download interrupted by a network loss resumes after reconnect',
      () async {
    final bytes = data(100);
    final item = await a.files.upload(MemoryFileSource('big.bin', bytes));
    await until(() => b.files.state.byId(item.id) != null);
    b.sync.setNetworkAvailable(false);
    await until(() => b.sync.connection == ConnectionStatus.offline);
    ns().downloadCutAfter = 3;
    final f = b.files.download(item.id);
    await until(
        () =>
            b.files.state.byId(item.id)?.transfer?.phase ==
            TransferPhase.waitingForNetwork,
        what: 'waiting');
    b.sync.setNetworkAvailable(true);
    final path = await f;
    expect(b.fileStorage.files[path], bytes);
    expect(ns().downloadFrom, [0, 3]);
  });

  test('pending upload survives a relist; own upload shows first', () async {
    await a.files.upload(MemoryFileSource('old', data(3)));
    final gate = <void>[];
    ns().uploadChunkGate = (_) async {
      while (gate.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    };
    final f = a.files.upload(MemoryFileSource('new', data(20)));
    await until(() => a.files.state.items.length == 2);
    await a.files.refresh();
    expect(a.files.state.items.first.name, 'new');
    expect(a.files.state.items.first.status, FileItemStatus.uploading);
    gate.add(null);
    await f;
    expect(a.files.state.items.first.name, 'new');
    expect(a.files.state.items.first.status, FileItemStatus.available);
  });
}
