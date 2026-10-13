import 'dart:async';
import 'dart:typed_data';

import 'package:buffer_core/buffer_core.dart';
import 'package:grpc/grpc.dart';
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
  late ServerAddress addr;
  late Telemetry tm;
  late BufferClient c;

  Future<void> start({bool implemented = true}) async {
    server = FakeBufferServer();
    server.telemetry.implemented = implemented;
    await server.addNamespace('family', 'pw');
    await server.start(tls: true);
    addr = ServerAddress('127.0.0.1', server.port);
    tm = Telemetry(
      kv: InMemoryKvStore(),
      info: const TelemetryClientInfo(
          platform: Platform.PLATFORM_MACOS, appVersion: '1.6.0', osVersion: '15.1'),
      minUploadGap: Duration.zero,
    );
    await tm.load();
    c = BufferClient(
      kv: InMemoryKvStore(),
      secure: InMemorySecureStore(),
      device: DeviceDescriptor(displayName: 'Mac', platform: Platform.PLATFORM_MACOS),
      minArgon2Params: testArgonFloor,
      delay: (_) async {},
      telemetry: tm,
      fileStorage: MemoryFileStorage(),
    );
    await c.init();
    c.files.defaultDirectory = '/dl';
    final check = await c.checkServer(addr, 'family', pinSha256Hex: fixturePin);
    await c.addNamespace(check: check, password: 'pw', label: 'family');
    await until(() => c.state.connection == ConnectionStatus.online, what: 'online');
  }

  tearDown(() async {
    await c.dispose();
    await tm.dispose();
    await server.stop();
  });

  test('push / pull / connect metrics reach the server; errors uploaded and cleared',
      () async {
    await start();
    expect(c.telemetry, same(tm));
    expect(tm.attached, isTrue);
    expect(await c.push(ClipPayload.text('hello')), PushResult.sent);
    await until(() => c.state.history.isNotEmpty);
    expect((await c.pull()).text, 'hello');
    await expectLater(c.pull('0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b'), throwsA(anything));
    expect(tm.counters[('push', 'ok')], 1);
    expect(tm.counters[('pull', 'ok')], 1);
    expect(tm.counters.keys.where((k) => k.$1 == 'pull' && k.$2 != 'ok'), hasLength(1));
    expect(tm.counters[('cache_restore', 'miss')], 1);

    await tm.recordError(StateError('boom'), StackTrace.current);
    await tm.flush();

    final r = server.telemetry.reports.single;
    expect(server.telemetry.deviceIds.single, c.session!.auth.deviceId);
    expect(r.client.platform, Platform.PLATFORM_MACOS);
    expect(r.client.appVersion, '1.6.0');
    final counters = {for (final x in r.counters) '${x.name}/${x.reason}': x.value.toInt()};
    expect(counters['push/ok'], 1);
    expect(counters['pull/ok'], 1);
    final hist = {for (final h in r.histograms) h.name: h};
    expect(hist.keys, containsAll(['push_latency', 'fetch_latency', 'connect_time']));
    expect(hist['push_latency']!.bucketCounts.fold<int>(0, (a, b) => a + b.toInt()), 1);
    expect(r.errors.single.type, 'StateError');
    expect(r.errors.single.message, 'Bad state: boom');
    expect(r.errors.single.stackTrace, contains('telemetry_client_test.dart'));
    expect(r.errors.single.stackTrace, isNot(contains('file://')));
    expect(tm.pendingErrors, 0);
    expect(tm.counters, isEmpty);
  });

  test('file upload / download are counted', () async {
    await start();
    await until(() => c.files.state.supported == true, what: 'files');
    final up = await c.files.upload(MemoryFileSource('a.bin', Uint8List(100)));
    await c.files.download(up.id);
    await expectLater(c.files.download('missing'), throwsA(anything));
    expect(tm.counters[('file_upload', 'ok')], 1);
    expect(tm.counters[('file_download', 'ok')], 1);
    expect(tm.counters.keys.where((k) => k.$1 == 'file_download' && k.$2 != 'ok'),
        hasLength(1));
  });

  test('reconnect after a lost event stream is counted', () async {
    await start();
    final seen = <ConnectionStatus>[];
    final sub = c.states.listen((s) => seen.add(s.connection));
    server.namespaces['family']!
        .closeStreamsOf(c.session!.auth.deviceId!, GrpcError.unavailable('gone'));
    await until(() => tm.counters[('reconnect', '')] == 1, what: 'reconnect counted');
    await sub.cancel();
    expect(seen, contains(ConnectionStatus.reconnecting));
  });

  test('server without TelemetryService: reporting stops silently, client works', () async {
    await start(implemented: false);
    expect(await c.push(ClipPayload.text('x')), PushResult.sent);
    await tm.flush();
    expect(tm.disabledForSession, isTrue);
    expect(tm.counters[('push', 'ok')], 1);
    expect(await c.push(ClipPayload.text('y')), PushResult.sent);
  });

  test('server telemetry off (disabled): stopped for the session', () async {
    await start();
    server.telemetry.disabled = true;
    await c.push(ClipPayload.text('x'));
    await tm.flush();
    expect(tm.disabledForSession, isTrue);
    expect(server.telemetry.reports, isEmpty);
    expect(server.telemetry.received, hasLength(1));
  });

  test('logout detaches; toggle off sends nothing', () async {
    await start();
    await c.logout();
    await until(() => !tm.attached, what: 'detached');
    await tm.setEnabled(false);
    await expectLater(c.push(ClipPayload.text('x')), throwsA(anything));
    expect(tm.counters, isEmpty);
    await tm.flush();
    expect(server.telemetry.received, isEmpty);
  });
}
