/// Client telemetry against the real buffer-server (TelemetryService).
///
///   dart test -t integration test/integration/telemetry_interop_test.dart
@Tags(['integration'])
@Timeout(Duration(minutes: 5))
library;

import 'package:buffer_core/buffer_core.dart' as core;
import 'package:buffer_core/buffer_core.dart' hide Platform;
import 'package:fixnum/fixnum.dart';
import 'package:test/test.dart';

import 'support/dart_device.dart';
import 'support/it_server.dart';
import 'support/scenario.dart';

const ns = 'family';
const pw = 'family-telemetry-passphrase-9Kd';

void main() {
  late ItBinaries bin;
  late ItServer server;
  final a = DartDevice('Dart A');

  setUpAll(() async {
    bin = await ItBinaries.build();
    server = await ItServer.start(bin, [nsPlain(ns, pw)]);
    await addViaLink(a, server, ns, pw);
  });

  tearDownAll(() async {
    await a.dispose();
    await server.stop();
    await bin.dispose();
  });

  void dumpOnFailure() =>
      addTearDown(() => printOnFailure('server logs:\n${server.logs}'));

  TelemetryTransport transport() {
    final s = a.client.session!;
    return telemetryTransportFor(s.channel, s.auth);
  }

  ClientInfo client({String appVersion = '1.6.0'}) => ClientInfo(
      platform: core.Platform.PLATFORM_MACOS,
      appVersion: appVersion,
      osVersion: '15.1',
      coreVersion: coreClientVersion,
      buildMode: 'debug');

  test('Report with counters, histograms and an error is accepted', () async {
    dumpOnFailure();
    final r = await transport()(ReportRequest(
      client: client(),
      counters: [
        CounterValue(name: 'push', reason: 'ok', value: Int64(3)),
        CounterValue(name: 'push', reason: 'network', value: Int64(1)),
        CounterValue(name: 'reconnect', value: Int64(1)),
      ],
      histograms: [
        HistogramValue(
            name: 'push_latency',
            bucketCounts: [for (var i = 0; i < 10; i++) Int64(i == 2 ? 3 : 0)],
            sumSeconds: 0.6),
      ],
      errors: [
        ErrorReport(
          kind: ErrorKind.ERROR_KIND_DART_EXCEPTION,
          type: 'StateError',
          message: 'Bad state: boom',
          stackTrace: '#0 f (package:a/b.dart:1:2)',
          occurredAt: Timestamp.fromDateTime(DateTime.now().toUtc()),
          appVersion: '1.6.0',
          count: 2,
          fingerprint: errorFingerprint('dartException', 'StateError', '#0 f (package:a/b.dart:1:2)'),
        ),
      ],
    ));
    expect(r.disabled, isFalse);
  });

  test('invalid app_version → MALFORMED_REQUEST', () async {
    dumpOnFailure();
    await expectLater(
        transport()(ReportRequest(client: client(appVersion: 'not a version'))),
        throwsA(apiError(ErrorReason.ERROR_REASON_MALFORMED_REQUEST)));
  });

  test('Telemetry uploads recorded metrics and errors through the session', () async {
    dumpOnFailure();
    final t = Telemetry(
        kv: InMemoryKvStore(),
        info: const TelemetryClientInfo(
            platform: core.Platform.PLATFORM_MACOS, appVersion: '1.6.0'),
        minUploadGap: Duration.zero);
    addTearDown(t.dispose);
    t.attach(transport());
    t.count('pull', reason: 'ok');
    t.observe('fetch_latency', const Duration(milliseconds: 120));
    await t.recordError(StateError('x at /Users/me/secret.txt'), StackTrace.current);
    await t.flush();
    expect(t.disabledForSession, isFalse);
    expect(t.pendingErrors, 0);
    expect(t.counters, isEmpty);
    expect(t.histograms, isEmpty);
  });
}
