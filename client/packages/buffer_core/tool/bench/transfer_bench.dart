/// File transfer throughput benchmark against the real buffer-server behind
/// a WAN-emulating proxy (integration/go/cmd/latproxy).
///
///   cd client/packages/buffer_core
///   dart run tool/bench/transfer_bench.dart [--mb 128] [--rtt 0,20,60]
///       [--rate 0] [--clients go,dart] [--dirs up,down]
///
/// For every RTT: the Go testclient (baseline: what server + protocol can
/// do) and the Dart buffer_core client (BufferFiles upload/download) each
/// upload and download one random file; throughput is printed as a table.
/// "raw up" / "raw down": Dart gRPC transfers over the same channel with
/// chunks encrypted beforehand / without decryption and disk writes (the
/// Dart transport ceiling, independent of crypto speed).
/// BUFFER_SERVER_BIN / BUFFER_GOCLIENT_BIN reuse prebuilt binaries.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:buffer_core/buffer_core.dart' hide Platform;

import '../../test/integration/support/dart_device.dart';
import '../../test/integration/support/it_server.dart';
import '../../test/integration/support/scenario.dart';

const ns = 'bench';
const pw = 'bench-passphrase-9Qx2';
const mib = 1 << 20;

Future<void> main(List<String> args) async {
  final opt = _parse(args);
  final mb = int.parse(opt['mb'] ?? '128');
  final rtts = (opt['rtt'] ?? '0,20,60').split(',').map(int.parse).toList();
  final rate = opt['rate'] ?? '0';
  final clients = (opt['clients'] ?? 'go,dart').split(',');
  final dirs = (opt['dirs'] ?? 'up,down').split(','); // upload always runs

  final bin = await ItBinaries.build();
  final proxyBin = await _buildProxy();
  final server = await ItServer.start(
    bin,
    [nsPlain(ns, pw)],
    extra: {
      'limits': {
        'login_attempts_per_minute': 1000,
        'max_devices_per_namespace': 50,
        'max_file_mb': mb + 1,
        'files_quota_mb': 4 * (mb + 1),
      },
      'log': {'level': 'info'},
    },
  );
  final proxy = await _Proxy.start(proxyBin, server.port, rate);
  final tmp = await Directory.systemTemp.createTemp('buffer-bench-');
  final dart = DartDevice('Bench Dart');
  _GoBench? go;
  try {
    final src = '${tmp.path}/src.bin';
    await _writeRandom(src, mb * mib);

    // Enrolment runs over the proxy too (the channel address is fixed).
    await proxy.set(0);
    final link = server
        .connectLink(ns)!
        .replaceFirst(':${server.port}/', ':${proxy.port}/');
    final check = await dart.client.checkLink(ConnectLink.parse(link));
    await retryRateLimited(
      () => dart.client.addNamespace(
        check: check,
        password: pw,
        deviceName: dart.name,
      ),
    );
    await dart.keyReady(1);
    await dart.online();
    if (clients.contains('go')) {
      go = await _GoBench.start(
        bin.goclient,
        proxy.port,
        server.fingerprintHex,
      );
      await go.cmd({'cmd': 'login'});
      await go.cmd({'cmd': 'subscribe'});
      await go.cmd({'cmd': 'wait_key', 'epoch': 1, 'timeout_ms': 20000});
    }

    final rows = <String>[];
    // Enrolment (client-side Argon2) dominates maxRss; sample the resident
    // set during transfers only.
    final rssBase = ProcessInfo.currentRss;
    var rssPeak = rssBase;
    final sampler = Timer.periodic(const Duration(milliseconds: 20), (_) {
      rssPeak = max(rssPeak, ProcessInfo.currentRss);
    });
    stdout.writeln(
      'file ${mb}MiB, rate ${rate == '0' ? 'unlimited' : '${rate}Mbit/s'}',
    );
    for (final rtt in rtts) {
      await proxy.set(rtt);
      for (final c in clients) {
        late String id;
        final cells = <String, String>{};
        {
          final sw = Stopwatch()..start();
          if (c == 'go') {
            final r = await go!.cmd({
              'cmd': 'upload_file',
              'name': 'src.bin',
              'mime': 'application/octet-stream',
              'path': src,
              'timeout_ms': 3600000,
            });
            id = r['file_id'] as String;
          } else {
            final up = await dart.client.files.upload(
              await LocalFileSource.open(src, name: 'src.bin'),
            );
            id = up.id;
          }
          cells['up'] = _mbps(mb, sw.elapsed);
          if (c == 'dart') cells['rawup'] = await _rawUpload(dart, mb);
        }
        if (dirs.contains('down')) {
          final sw = Stopwatch()..start();
          if (c == 'go') {
            await go!.cmd({
              'cmd': 'download_file',
              'file_id': id,
              'path': '${tmp.path}/go.out',
              'timeout_ms': 3600000,
            });
          } else {
            final p = await dart.client.files.download(
              id,
              directory: '${tmp.path}/d',
            );
            await File(p).delete();
          }
          cells['down'] = _mbps(mb, sw.elapsed);
          if (c == 'dart') {
            // Same channel, no decryption / disk: the Dart transport ceiling.
            final session = dart.client.session!;
            final stub = FileServiceClient(
              session.channel,
              interceptors: [session.auth.interceptor],
            );
            final sw = Stopwatch()..start();
            var n = 0;
            await for (final r in stub.download(DownloadRequest(fileId: id))) {
              if (r.hasChunk()) n += r.chunk.ciphertext.length;
            }
            cells['raw'] = _mbps(mb, sw.elapsed);
            if (n < mb * mib) throw StateError('raw download short: $n');
          }
        }
        await dart.client.files.delete(id);
        final row =
            '| ${rtt.toString().padLeft(4)} ms | ${c.padRight(4)} '
            '| ${(cells['up'] ?? '-').padLeft(8)} | ${(cells['down'] ?? '-').padLeft(8)} '
            '| ${(cells['rawup'] ?? '-').padLeft(8)} | ${(cells['raw'] ?? '-').padLeft(8)} |';
        rows.add(row);
        stdout.writeln(row);
      }
    }
    stdout.writeln(
      '\n|    RTT  | cli  |  up MB/s | down MB/s |   raw up | raw down |\n|---------|------|----------|----------|----------|----------|',
    );
    rows.forEach(stdout.writeln);
    sampler.cancel();
    stdout.writeln(
      'Dart RSS during transfers: ${rssBase ~/ mib} MiB before, '
      'peak ${rssPeak ~/ mib} MiB',
    );
  } finally {
    await go?.close();
    await dart.dispose();
    await proxy.stop();
    await server.stop();
    await tmp.delete(recursive: true);
    await bin.dispose();
  }
  exit(0);
}

/// Upload through the session's metered channel with chunks encrypted
/// beforehand: the Dart upload transport ceiling (meter backpressure
/// included, crypto excluded). Deletes the file afterwards.
Future<String> _rawUpload(DartDevice dart, int mb) async {
  final session = dart.client.session!;
  final key = session.keys.currentKey!;
  final h = newFileHeader(
    fileId: uuidV7(),
    epoch: session.keys.currentEpoch,
    senderDeviceId: session.auth.deviceId!,
    plaintextSize: mb * mib,
  );
  await encryptFileMeta(key, ns, h, const FileMeta(name: 'raw.bin', mime: ''));
  final chunks = await FileEncryptor(namespace: ns, key: key, header: h)
      .encryptStream(
        Stream.fromIterable(List.generate(mb, (_) => Uint8List(mib))),
      )
      .toList();
  final meter = session.channel.meter!;
  Stream<UploadRequest> requests() async* {
    yield UploadRequest(header: h);
    for (final c in chunks) {
      await meter.reserve(c.ciphertext.length);
      yield UploadRequest(chunk: c);
    }
  }

  final stub = FileServiceClient(
    session.channel,
    interceptors: [session.auth.interceptor],
  );
  final sw = Stopwatch()..start();
  await stub.upload(requests());
  final r = _mbps(mb, sw.elapsed);
  await stub.deleteFile(DeleteFileRequest(fileId: h.fileId));
  return r;
}

String _mbps(int mb, Duration d) =>
    (mb * mib / 1e6 / (d.inMicroseconds / 1e6)).toStringAsFixed(2);

Map<String, String> _parse(List<String> args) {
  final m = <String, String>{};
  for (var i = 0; i + 1 < args.length; i += 2) {
    m[args[i].replaceFirst('--', '')] = args[i + 1];
  }
  return m;
}

Future<void> _writeRandom(String path, int size) async {
  final r = Random(42);
  final sink = File(path).openWrite();
  final block = Uint8List(mib);
  final words = block.buffer.asUint32List();
  for (var done = 0; done < size; done += mib) {
    for (var i = 0; i < words.length; i++) {
      words[i] = r.nextInt(1 << 32);
    }
    sink.add(Uint8List.fromList(block.sublist(0, min(mib, size - done))));
    await sink.flush();
  }
  await sink.close();
}

Future<String> _buildProxy() async {
  final out = '${Directory.systemTemp.path}/buffer-latproxy';
  final r = await Process.run('go', [
    'build',
    '-o',
    out,
    './cmd/latproxy',
  ], workingDirectory: '${repoRoot().path}/integration/go');
  if (r.exitCode != 0) throw StateError('go build latproxy:\n${r.stderr}');
  return out;
}

class _Proxy {
  _Proxy(this._p, this._lines, this.port);
  final Process _p;
  final StreamIterator<String> _lines;
  final int port;

  static Future<_Proxy> start(String bin, int target, String rate) async {
    final p = await Process.start(bin, [
      '--target',
      '127.0.0.1:$target',
      '--rate',
      rate,
    ]);
    p.stderr.transform(utf8.decoder).listen(stderr.write);
    final it = StreamIterator(
      p.stdout.transform(utf8.decoder).transform(const LineSplitter()),
    );
    await it.moveNext();
    return _Proxy(p, it, int.parse(it.current.split(':').last));
  }

  Future<void> set(int rttMs) async {
    _p.stdin.writeln('rtt=${rttMs}ms');
    await _p.stdin.flush();
    await _lines.moveNext();
  }

  Future<void> stop() async {
    _p.kill();
    await _p.exitCode;
  }
}

class _GoBench {
  _GoBench(this._p, this._it);
  final Process _p;
  final StreamIterator<String> _it;

  static Future<_GoBench> start(String bin, int port, String fp) async {
    final p = await Process.start(bin, [
      '--addr', '127.0.0.1:$port', '--fp', fp, //
      '--ns', ns, '--password', pw, '--name', 'Bench Go',
    ]);
    p.stderr.transform(utf8.decoder).listen((_) {});
    return _GoBench(
      p,
      StreamIterator(
        p.stdout.transform(utf8.decoder).transform(const LineSplitter()),
      ),
    );
  }

  Future<Map<String, Object?>> cmd(Map<String, Object?> req) async {
    _p.stdin.writeln(jsonEncode(req));
    await _p.stdin.flush();
    if (!await _it.moveNext()) throw StateError('goclient exited');
    final m = jsonDecode(_it.current) as Map<String, Object?>;
    if (m['ok'] != true) throw StateError('goclient: ${m['error']}');
    return m;
  }

  Future<void> close() async {
    _p.kill();
    await _p.exitCode;
  }
}
