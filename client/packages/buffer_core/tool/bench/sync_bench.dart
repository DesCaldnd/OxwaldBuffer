/// Startup / reconcile / clip latency benchmark of the client core against
/// the in-process FakeBufferServer (no Go needed).
///
///   cd client/packages/buffer_core
///   dart run tool/bench/sync_bench.dart [--clips 500] [--files 300]
///       [--latency 20] [--pushes 30] [--rounds 3] [--aead-hop-us 0]
///
/// Measures, for a device whose offline cache holds [--clips] history items
/// and [--files] files:
/// * cold start: `BufferClient.init()` until the cached history is visible;
/// * reconcile: until online and the history/files are settled (no state
///   change for a quiet period), with `--latency` ms added to every RPC;
/// * the number of state emissions and RPCs during that start;
/// * a fresh device's login until the whole history is decrypted;
/// * clip push → decrypted on another device (median of `--pushes`).
///
/// `--aead-hop-us N` (≥ 1000 to be effective: Dart timers have millisecond
/// resolution) simulates an asynchronous AEAD backend like Android's
/// platform channel, where every call waits for a round trip.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:buffer_core/buffer_core.dart' hide Platform;
import 'package:fixnum/fixnum.dart';
import 'package:buffer_core/buffer_core.dart' as bc show Platform;

import '../../test/support/fake/fake_server.dart';

const fixturePin =
    'c9716255d3eaae05f292966fcbf7d4e4a34474abe05418347c63bea94702d613';

class _Install {
  _Install(this.name, String dir)
    : cache = SqliteLocalCache.open('$dir/$name.sqlite');
  final String name;
  final kv = InMemoryKvStore();
  final sec = InMemorySecureStore();
  final SqliteLocalCache cache;
  final fs = MemoryFileStorage();

  BufferClient client() => BufferClient(
    kv: kv,
    secure: sec,
    cache: cache,
    fileStorage: fs,
    device: DeviceDescriptor(
      displayName: name,
      platform: bc.Platform.PLATFORM_MACOS,
    ),
    minArgon2Params: testArgonFloor,
    cacheDebounce: const Duration(milliseconds: 300),
    delay: (_) async {},
  );
}

Future<void> _until(
  bool Function() c, {
  String what = 'condition',
  Duration max = const Duration(seconds: 120),
}) async {
  final sw = Stopwatch()..start();
  while (!c()) {
    if (sw.elapsed > max) throw TimeoutException('timeout: $what');
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}

/// Simulates a platform-channel AEAD backend (Android javax.crypto): every
/// call pays a round trip of [hop] before the (pure-Dart) work; concurrent
/// calls overlap their round trips like real channel messages.
class _HopAead implements AeadBackend {
  _HopAead(this.hop);
  final Duration hop;
  static const _inner = DartAeadBackend();
  int calls = 0;
  @override
  String get name => 'dart+hop';
  @override
  Future<Uint8List> aes256GcmEncrypt(
    Uint8List key,
    Uint8List nonce,
    Uint8List plaintext,
    Uint8List aad,
  ) async {
    calls++;
    await Future<void>.delayed(hop);
    return _inner.aes256GcmEncrypt(key, nonce, plaintext, aad);
  }

  @override
  Future<Uint8List> aes256GcmDecrypt(
    Uint8List key,
    Uint8List nonce,
    Uint8List sealed,
    Uint8List aad,
  ) async {
    calls++;
    await Future<void>.delayed(hop);
    return _inner.aes256GcmDecrypt(key, nonce, sealed, aad);
  }
}

Map<String, String> _parse(List<String> args) {
  final out = <String, String>{};
  for (var i = 0; i + 1 < args.length; i += 2) {
    out[args[i].replaceFirst('--', '')] = args[i + 1];
  }
  return out;
}

double _median(List<double> v) {
  v.sort();
  return v.isEmpty ? 0 : v[v.length ~/ 2];
}

Future<void> main(List<String> args) async {
  final opt = _parse(args);
  final nClips = int.parse(opt['clips'] ?? '500');
  final nFiles = int.parse(opt['files'] ?? '300');
  final latency = int.parse(opt['latency'] ?? '20');
  final nPush = int.parse(opt['pushes'] ?? '30');
  final rounds = int.parse(opt['rounds'] ?? '3');
  final hopUs = int.parse(opt['aead-hop-us'] ?? '0');

  final tmp = await Directory.systemTemp.createTemp('buffer-sync-bench-');
  final server = FakeBufferServer();
  final ns = await server.addNamespace('family', 'pw');
  ns.limits = ns.limits.deepCopy()
    ..historySize = nClips
    ..filesQuotaBytes = Int64(1 << 30);
  await server.start(tls: true);
  final addr = ServerAddress('127.0.0.1', server.port);

  Future<BufferClient> join(_Install i) async {
    final c = i.client();
    await c.init();
    final check = await c.checkServer(addr, 'family', pinSha256Hex: fixturePin);
    await c.addNamespace(check: check, password: 'pw', label: 'family');
    await _until(() => c.state.connection == ConnectionStatus.online);
    await _until(() => c.state.keys.status == KeyStatus.ready);
    return c;
  }

  final ia = _Install('A', tmp.path);
  final ib = _Install('B', tmp.path);
  final a = await join(ia);
  var b = await join(ib);
  stdout.writeln('populating: $nClips clips, $nFiles files ...');
  for (var i = 0; i < nClips; i++) {
    await a.push(ClipPayload.text('clip number $i ${'x' * (i % 200)}'));
  }
  for (var i = 0; i < nFiles; i++) {
    await a.files.upload(
      MemoryFileSource(
        'file-$i.bin',
        Uint8List.fromList(List.filled(100 + i, i & 0xff)),
        mime: 'application/octet-stream',
      ),
    );
  }
  await _until(
    () =>
        b.state.history.length >= nClips &&
        b.state.history.every((h) => h.status == ClipItemStatus.ready) &&
        b.files.state.items.length == nFiles,
    what: 'B populated',
  );
  await b.flushCache();

  // ------------------------------------------------- fresh device full sync
  _HopAead? hop;
  if (hopUs > 0) aeadBackend = hop = _HopAead(Duration(microseconds: hopUs));
  server.latency = Duration(milliseconds: latency);
  final ic = _Install('C', tmp.path);
  final c0 = ic.client();
  await c0.init();
  final check = await c0.checkServer(addr, 'family', pinSha256Hex: fixturePin);
  var histEmits = 0;
  final hsub = c0.states.listen((_) => histEmits++);
  final swFresh = Stopwatch()..start();
  await c0.addNamespace(check: check, password: 'pw', label: 'family');
  await _until(
    () =>
        c0.state.history.length >= nClips &&
        c0.state.history.every((h) => h.status == ClipItemStatus.ready) &&
        c0.files.state.items.length == nFiles,
  );
  final freshMs = swFresh.elapsedMicroseconds / 1000;
  await hsub.cancel();
  await c0.dispose();
  server.latency = Duration.zero;

  // ---------------------------------------------------------- cold start
  final initMs = <double>[];
  final onlineMs = <double>[];
  final settledMs = <double>[];
  final emissions = <int>[];
  final rpcs = <String>[];
  final timeline = <String>[];
  for (var r = 0; r < rounds; r++) {
    await b.dispose();
    server.latency = Duration(milliseconds: latency);
    server.calls.clear();
    b = ib.client();
    var n = 0;
    var last = Stopwatch();
    final sw = Stopwatch()..start();
    timeline.clear();
    server.onCall = (m) async => timeline.add(
      '${(sw.elapsedMicroseconds / 1000).toStringAsFixed(0)}ms $m',
    );
    final sub = b.states.listen((_) {
      n++;
      last = Stopwatch()..start();
    });
    final fsub = b.files.states.listen((_) {
      n++;
      last = Stopwatch()..start();
    });
    await b.init();
    initMs.add(sw.elapsedMicroseconds / 1000);
    if (b.state.history.length < nClips) {
      stderr.writeln('cache restore incomplete: ${b.state.history.length}');
    }
    final c = b;
    await _until(() => c.state.connection == ConnectionStatus.online);
    onlineMs.add(sw.elapsedMicroseconds / 1000);
    // Settled: everything ready and no change for a quiet period.
    const quiet = Duration(milliseconds: 1500);
    await _until(
      () =>
          c.state.history.length >= nClips &&
          c.state.history.every((h) => h.status == ClipItemStatus.ready) &&
          c.files.state.items.length == nFiles &&
          last.elapsed > quiet,
    );
    settledMs.add((sw.elapsedMicroseconds - last.elapsedMicroseconds) / 1000);
    emissions.add(n);
    await sub.cancel();
    await fsub.cancel();
    rpcs
      ..clear()
      ..addAll(server.calls);
    server.latency = Duration.zero;
    server.onCall = null;
  }

  // ---------------------------------------------------------- push latency
  final pushMs = <double>[];
  for (var i = 0; i < nPush; i++) {
    final text = 'latency probe $i';
    final sw = Stopwatch()..start();
    await a.push(ClipPayload.text(text));
    await _until(() {
      final h = b.state.history.isEmpty ? null : b.state.history.first;
      return h != null && h.payload?.text == text;
    });
    pushMs.add(sw.elapsedMicroseconds / 1000);
  }

  final counts = <String, int>{};
  for (final m in rpcs) {
    counts[m] = (counts[m] ?? 0) + 1;
  }
  String f(List<double> v) => v.map((x) => x.toStringAsFixed(1)).join(' / ');
  stdout
    ..writeln(
      'clips=$nClips files=$nFiles latency=${latency}ms '
      'rounds=$rounds',
    )
    ..writeln(
      'fresh device: login → $nClips clips ready + files (ms): '
      '${freshMs.toStringAsFixed(1)}, state emissions $histEmits',
    )
    ..writeln('AEAD calls (hop backend): ${hop?.calls}')
    ..writeln('cold init → cached history visible (ms): ${f(initMs)}')
    ..writeln('init → online (ms):                      ${f(onlineMs)}')
    ..writeln('init → settled (ms):                     ${f(settledMs)}')
    ..writeln('state emissions during start:            $emissions')
    ..writeln('RPCs during last start:                  $counts')
    ..writeln('RPC timeline (last start): ${timeline.join(', ')}')
    ..writeln(
      'push → decrypted on peer, median (ms):   '
      '${_median(pushMs).toStringAsFixed(2)}',
    );

  await a.dispose();
  await b.dispose();
  await server.stop();
  await ia.cache.close();
  await ib.cache.close();
  await tmp.delete(recursive: true);
  exit(0);
}
