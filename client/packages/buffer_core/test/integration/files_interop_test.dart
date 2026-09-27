/// Files feed (contract v1.1) against the real buffer-server: upload from a
/// Dart device, download + verify on another, old-epoch key for a new
/// device, download resume after a connection drop, size/quota errors.
///
///   dart test --run-skipped -t integration test/integration/files_interop_test.dart
///
/// Skips itself while the server does not implement FileService
/// (`ServerLimits.max_file_bytes == 0`).
@Tags(['integration'])
@Timeout(Duration(minutes: 5))
library;

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:buffer_core/buffer_core.dart' hide Platform;
import 'package:test/test.dart';

import 'support/cut_proxy.dart';
import 'support/dart_device.dart';
import 'support/it_server.dart';
import 'support/scenario.dart';

const ns = 'files';
const pw = 'files-interop-passphrase-3Kd8';
const mib = 1 << 20;

Uint8List randomData(int n, int seed) {
  final r = Random(seed);
  return Uint8List.fromList(List.generate(n, (_) => r.nextInt(256)));
}

void main() {
  late ItBinaries bin;
  late ItServer server;
  late CutProxy proxy;
  late Directory tmp;
  final a = DartDevice('Dart A');
  final b = DartDevice('Dart B');
  final c = DartDevice('Dart C');
  var supported = false;
  String? firstId;
  late Uint8List firstBytes;

  setUpAll(() async {
    bin = await ItBinaries.build();
    server = await ItServer.start(bin, [nsPlain(ns, pw)], extra: {
      'limits': {
        'login_attempts_per_minute': 1000,
        'max_devices_per_namespace': 50,
        'max_file_mb': 4,
        'files_quota_mb': 9,
      },
    });
    proxy = CutProxy(server.port);
    await proxy.start();
    tmp = await Directory.systemTemp.createTemp('buffer-it-files-');
  });

  tearDownAll(() async {
    await a.dispose();
    await b.dispose();
    await c.dispose();
    await proxy.stop();
    await server.stop();
    await tmp.delete(recursive: true);
    await bin.dispose();
  });

  setUp(() => addTearDown(() => printOnFailure('server logs:\n${server.logs}')));

  bool skipIfUnsupported() {
    if (!supported) {
      markTestSkipped('server does not implement FileService yet '
          '(ServerLimits.max_file_bytes == 0)');
    }
    return !supported;
  }

  Future<FileItem> fileOn(DartDevice d, String id,
      {FileItemStatus status = FileItemStatus.available}) async {
    final f = d.client.files;
    bool ok(FilesState s) => s.byId(id)?.status == status;
    if (!ok(f.state)) {
      await f.states.firstWhere(ok).timeout(const Duration(seconds: 30));
    }
    return f.state.byId(id)!;
  }

  Future<String> writeTemp(String name, Uint8List bytes) async {
    final p = '${tmp.path}/src-$name';
    await File(p).writeAsBytes(bytes);
    return p;
  }

  test('setup: two Dart devices; detect FileService', () async {
    await addViaLink(a, server, ns, pw);
    await a.keyReady(1);
    await a.online();
    await addViaLink(b, server, ns, pw);
    await b.keyReady(1);
    await b.online();
    final limits = a.client.session!.auth.limits!;
    supported = limits.maxFileBytes.toInt() > 0;
    if (!supported) {
      expect(a.client.files.state.supported, isNot(true));
      markTestSkipped('FileService not implemented by the server yet');
      return;
    }
    expect(limits.maxFileBytes.toInt(), 4 * mib);
    expect(limits.filesQuotaBytes.toInt(), 9 * mib);
    await a.client.files.states
        .firstWhere((s) => s.supported == true)
        .timeout(const Duration(seconds: 15))
        .catchError((_) => a.client.files.state);
    expect(a.client.files.state.supported, isTrue);
  });

  test('upload a 2.5 MiB file from A (streamed, 3 chunks); B downloads and '
      'verifies', () async {
    if (skipIfUnsupported()) return;
    firstBytes = randomData(5 * mib ~/ 2, 1);
    final src = await LocalFileSource.open(
        await writeTemp('Договор (финал).pdf', firstBytes),
        name: 'Договор (финал).pdf',
        mime: 'application/pdf');
    final up = await a.client.files.upload(src);
    firstId = up.id;
    expect(up.status, FileItemStatus.available);
    expect(up.info.header.chunkCount, 3);

    final seen = await fileOn(b, up.id);
    expect(seen.name, 'Договор (финал).pdf');
    expect(seen.mime, 'application/pdf');
    expect(seen.senderName, 'Dart A');
    expect(seen.expiresAt!.isAfter(DateTime.now()), isTrue);
    final dir = '${tmp.path}/b';
    final path = await b.client.files.download(up.id, directory: dir);
    expect(path, '$dir/Договор (финал).pdf');
    expect(await File(path).readAsBytes(), firstBytes);
    expect(Directory(dir).listSync().map((e) => e.path),
        isNot(contains(endsWith('.bufferpart'))));
    final path2 = await b.client.files.download(up.id, directory: dir);
    expect(path2, '$dir/Договор (финал) (1).pdf');
    expect(b.client.files.state.quota.usedBytes, firstBytes.length);
  });

  test('after rotation the old file stays readable; a new device gets the '
      'old epoch key and opens it', () async {
    if (skipIfUnsupported()) return;
    await a.client.rotateKey();
    await a.keyReady(2);
    await b.keyReady(2);
    final dir = '${tmp.path}/b2';
    expect(await File(await b.client.files.download(firstId!, directory: dir))
        .readAsBytes(), firstBytes);

    // C joins through the proxy after the rotation: it only receives epoch 2
    // at first and must obtain epoch 1 for the live file (spec §13.7).
    final check = await c.client.checkServer(
        ServerAddress('127.0.0.1', proxy.port), ns,
        pinSha256Hex: server.fingerprintHex);
    await retryRateLimited(() =>
        c.client.addNamespace(check: check, password: pw, deviceName: c.name));
    await c.keyReady(2);
    await c.online();
    final item = await fileOn(c, firstId!);
    expect(item.name, 'Договор (финал).pdf');
    expect(item.epoch, 1);
  });

  test('download resumes from the verified prefix after a connection drop',
      () async {
    if (skipIfUnsupported()) return;
    final bytes = randomData(4 * mib, 2);
    final up = await a.client.files.upload(
        MemoryFileSource('big.bin', bytes, pieceSize: 256 * 1024));
    await fileOn(c, up.id);
    final phases = <FileTransfer>[];
    // Cut once the client has written a chunk. (Not after N wire bytes:
    // with 8 MiB receive windows the whole file is on the wire while the
    // first chunk is still being decrypted.)
    var cut = false;
    final sub = c.client.files.states.listen((s) {
      final t = s.byId(up.id)?.transfer;
      if (t == null || t.direction != TransferDirection.download) return;
      phases.add(t);
      if (!cut && t.phase == TransferPhase.running && t.bytesDone >= mib) {
        cut = true;
        proxy.cutAll();
      }
    });
    final dir = '${tmp.path}/c';
    final path = await c.client.files
        .download(up.id, directory: dir)
        .timeout(const Duration(seconds: 90));
    expect(cut, isTrue, reason: 'proxy never cut the connection');
    expect(await File(path).readAsBytes(), bytes);
    await sub.cancel();
    final afterWait = phases
        .skipWhile((t) => t.phase != TransferPhase.waitingForNetwork)
        .where((t) => t.phase == TransferPhase.running)
        .toList();
    expect(afterWait, isNotEmpty, reason: 'download never interrupted');
    expect(afterWait.first.bytesDone, greaterThan(0),
        reason: 'resumed from from_chunk > 0, not from scratch');
    expect(afterWait.first.bytesDone % mib, 0);
  });

  test('size and quota limits are typed failures', () async {
    if (skipIfUnsupported()) return;
    await expectLater(
        a.client.files
            .upload(MemoryFileSource('huge.bin', Uint8List(4 * mib + 1))),
        throwsA(isA<FileTooLargeException>()
            .having((e) => e.maxBytes, 'max', 4 * mib)));
    // used = 2.5 + 4 MiB of 9 MiB: another 3 MiB does not fit.
    await expectLater(
        b.client.files.upload(MemoryFileSource('q.bin', Uint8List(3 * mib))),
        throwsA(isA<FilesQuotaExceededException>()));
    // The server enforces it too (bypassing the local pre-check).
    final s = a.client.session!;
    final raw = FilesEngine(
        auth: s.auth,
        keys: s.keys,
        client: FileServiceClient(s.channel, interceptors: [s.auth.interceptor]));
    await expectLater(
        raw.upload(MemoryFileSource('q2.bin', Uint8List(3 * mib))),
        throwsA(isA<FilesQuotaExceededException>()
            .having((e) => e.quotaBytes, 'quota', 9 * mib)));
    await raw.dispose();
  });

  test('delete for everyone reaches the other devices', () async {
    if (skipIfUnsupported()) return;
    await b.client.files.delete(firstId!);
    final gone = a.client.files.states
        .firstWhere((st) => st.byId(firstId!) == null)
        .timeout(const Duration(seconds: 15));
    if (a.client.files.state.byId(firstId!) != null) await gone;
    await b.client.files.delete(firstId!); // idempotent
    await expectLater(a.client.files.download(firstId!, directory: tmp.path),
        throwsA(isA<FileGoneException>()));
  });
}
