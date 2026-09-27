import 'dart:async';

import 'package:buffer_core/src/sync/models.dart';
import 'package:grpc/grpc.dart';
import 'package:test/test.dart';

import '../support/blackhole_proxy.dart';
import '../support/fake/fake_server.dart';
import '../support/harness.dart';

Future<void> until(bool Function() cond, {String what = 'condition'}) async {
  final sw = Stopwatch()..start();
  while (!cond()) {
    if (sw.elapsed > const Duration(seconds: 5)) fail('timeout waiting for $what');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

/// App lifecycle / network changes (Android kills sockets in background):
/// the client must not sit "offline" on a half-dead connection.
void main() {
  late FakeBufferServer server;
  late BlackholeProxy proxy;
  late TestDevice a;
  late TestDevice b;
  FakeNamespace ns() => server.namespaces['family']!;
  int subscribes() => server.calls.where((c) => c == 'Subscribe').length;
  bool bSubscribed() =>
      ns().subscribers.any((s) => s.deviceId == b.auth.deviceId);

  setUp(() async {
    server = FakeBufferServer();
    await server.addNamespace('family', 'pw');
    await server.start();
    proxy = BlackholeProxy(server.port);
    await proxy.start();
    a = TestDevice(server, name: 'A');
    b = TestDevice(server, name: 'B', port: proxy.port);
    await a.loginAndKeys();
    await b.loginAndKeys();
    await a.keys.sweep();
    await b.keys.syncEnvelopes();
  });
  tearDown(() async {
    await a.close();
    await b.close();
    await proxy.stop();
    await server.stop();
  });

  Future<void> online(TestDevice d) async {
    d.sync.start();
    await until(() => d.sync.connection == ConnectionStatus.online,
        what: 'online');
  }

  test('half-dead socket: resume recreates the channel and resubscribes now',
      () async {
    await online(b);
    final seq = b.sync.lastSeq;
    final gen = b.channel.generation;
    // Android froze the app and killed its sockets without FIN/RST.
    proxy.blackholeExisting();
    await a.sync.push(ClipPayload.text('while away'));
    b.fakeNow = DateTime.now().add(const Duration(minutes: 2));

    b.sync.resume();
    expect(b.sync.connection, ConnectionStatus.reconnecting,
        reason: 'never "offline" right after resume');
    await until(() => b.sync.connection == ConnectionStatus.online,
        what: 'online again via a fresh connection');
    expect(b.channel.generation, greaterThan(gen));
    expect(b.delays, isEmpty, reason: 'no backoff on resume');
    expect(b.sync.lastSubscribe!.resumeAfterSeq.toInt(), seq);
    expect(b.sync.lastSubscribe!.resumeGeneration, 'gen-1');
    await until(() => b.sync.history.any((h) => h.payload?.text == 'while away'),
        what: 'missed clip replayed');
  });

  test('resume with a fresh stream keeps it (no needless reconnect)', () async {
    await online(b);
    final n = subscribes();
    final gen = b.channel.generation;
    b.fakeNow = DateTime.now().add(const Duration(seconds: 3));
    b.sync.resume();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(subscribes(), n);
    expect(b.channel.generation, gen);
    expect(b.sync.connection, ConnectionStatus.online);
  });

  test('pause closes the stream gracefully; push queues; resume flushes',
      () async {
    await online(b);
    final gen = b.channel.generation;
    b.sync.suspend();
    await until(() => !bSubscribed(), what: 'server saw the stream close');
    expect(b.channel.generation, greaterThan(gen),
        reason: 'idle socket dropped before Android kills it');
    expect(b.sync.connection, isNot(ConnectionStatus.offline));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(bSubscribed(), isFalse, reason: 'no reconnect while paused');

    expect(await b.sync.push(ClipPayload.text('queued')), PushResult.queued);
    final sent = <QueuedPushSentEvent>[];
    b.sync.events.listen((e) {
      if (e is QueuedPushSentEvent) sent.add(e);
    });
    b.sync.resume();
    expect(b.sync.connection, ConnectionStatus.reconnecting);
    await until(() => b.sync.connection == ConnectionStatus.online);
    await until(() => sent.isNotEmpty, what: 'queue flushed');
    expect(b.sync.queued, isNull);
    expect(ns().clips.single.header.plaintextSize.toInt(), 6);
    expect(b.delays, isEmpty);
  });

  test('reconnecting (not offline) until failures last > offlineAfter',
      () async {
    final gate = Completer<void>();
    b.gate = gate.future;
    b.sync.offlineAfter = const Duration(milliseconds: 300);
    server.failNext['Subscribe'] = [
      for (var i = 0; i < 5; i++) const GrpcError.unavailable('down'),
    ];
    b.sync.start();
    await until(() => b.sync.connection == ConnectionStatus.reconnecting);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(b.sync.connection, ConnectionStatus.reconnecting);
    await until(() => b.sync.connection == ConnectionStatus.offline,
        what: 'offline after the grace period');
    // Coming back to the app retries immediately instead of waiting out
    // the (possibly 30 s) backoff, and shows "reconnecting" again.
    server.failNext['Subscribe']!.clear();
    b.sync.resume();
    expect(b.sync.connection, ConnectionStatus.reconnecting);
    await until(() => b.sync.connection == ConnectionStatus.online);
  });

  test('network lost → offline at once; network back → immediate reconnect',
      () async {
    await online(b);
    final gen = b.channel.generation;
    final gate = Completer<void>();
    b.gate = gate.future; // a backoff sleep would hang the test
    b.sync.setNetworkAvailable(false);
    expect(b.sync.connection, ConnectionStatus.offline);
    proxy.blackholeExisting();
    b.sync.setNetworkAvailable(true);
    expect(b.sync.connection, ConnectionStatus.reconnecting);
    await until(() => b.sync.connection == ConnectionStatus.online);
    expect(b.channel.generation, greaterThan(gen));
    gate.complete();
  });

  test('network "available" while healthy is ignored (startup emission)',
      () async {
    await online(b);
    final n = subscribes();
    b.sync.setNetworkAvailable(true);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(subscribes(), n);
    expect(b.sync.connection, ConnectionStatus.online);
  });
}
