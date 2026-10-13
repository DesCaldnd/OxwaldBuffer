import 'dart:async';
import 'dart:convert';
import 'dart:io' hide Platform;

import 'package:buffer_core/buffer_core.dart';
import 'package:buffer_core/src/telemetry/metrics.dart';
import 'package:grpc/grpc.dart';
import 'package:test/test.dart';


/// Deterministic clock + timers.
class FakeClock {
  DateTime now = DateTime.utc(2026, 10, 1, 12);
  final _timers = <_FakeTimer>[];

  Timer timer(Duration d, void Function() f) {
    final t = _FakeTimer(now.add(d), f, _timers);
    _timers.add(t);
    return t;
  }

  /// Pending timers (not cancelled).
  List<Duration> get pending =>
      [for (final t in _timers) t.due.difference(now)];

  Future<void> elapse(Duration d) async {
    final end = now.add(d);
    while (true) {
      _timers.sort((a, b) => a.due.compareTo(b.due));
      final next = _timers.where((t) => !t.due.isAfter(end)).firstOrNull;
      if (next == null) break;
      _timers.remove(next);
      if (next.due.isAfter(now)) now = next.due;
      next.f();
      await pumpEventQueue();
    }
    now = end;
    await pumpEventQueue();
  }
}

class _FakeTimer implements Timer {
  _FakeTimer(this.due, this.f, this._list);
  final DateTime due;
  final void Function() f;
  final List<_FakeTimer> _list;
  @override
  void cancel() => _list.remove(this);
  @override
  bool get isActive => _list.contains(this);
  @override
  int get tick => 0;
}

/// Recording transport with scripted answers.
class FakeTransport {
  final requests = <ReportRequest>[];
  final answers = <Object>[]; // ReportResponse or an error to throw
  Completer<void>? hold;

  Future<ReportResponse> call(ReportRequest r) async {
    requests.add(r.deepCopy());
    if (hold != null) await hold!.future;
    if (answers.isEmpty) return ReportResponse();
    final a = answers.removeAt(0);
    if (a is ReportResponse) return a;
    throw a;
  }
}

const info = TelemetryClientInfo(
    platform: Platform.PLATFORM_ANDROID,
    appVersion: '1.6.0',
    osVersion: '14',
    deviceModel: 'Pixel 8');

void main() {
  late FakeClock clock;
  late InMemoryKvStore kv;
  late FakeTransport tr;

  Telemetry make({bool enabled = true, Duration minGap = Duration.zero}) => Telemetry(
        kv: kv,
        info: info,
        enabled: enabled,
        now: () => clock.now,
        timer: clock.timer,
        minUploadGap: minGap,
      );

  setUp(() {
    clock = FakeClock();
    kv = InMemoryKvStore();
    tr = FakeTransport();
  });

  group('registry', () {
    test('counters keyed by (name, reason); invalid names ignored', () {
      final t = make();
      t.count('push', reason: 'ok');
      t.count('push', reason: 'ok', by: 2);
      t.count('push', reason: 'network');
      t.count('reconnect');
      t.count('Bad-Name');
      t.count('push', reason: 'Not OK');
      expect(t.counters, {
        ('push', 'ok'): 3,
        ('push', 'network'): 1,
        ('reconnect', ''): 1,
      });
    });

    test('histogram buckets are non-cumulative with upper-inclusive bounds', () {
      final h = HistogramData();
      for (final s in [0.0, 0.05, 0.051, 0.1, 0.3, 1, 2.5, 4, 10, 29, 30, 31, 1000]) {
        h.observe(s.toDouble());
      }
      expect(h.counts, [2, 2, 0, 1, 1, 1, 1, 1, 2, 2]);
      expect(h.sumSeconds, closeTo(1108.001 + 0.0, 1e-9));
      expect(telemetryBucketBounds, [0.05, 0.1, 0.25, 0.5, 1, 2.5, 5, 10, 30]);
    });

    test('snapshot resets, merge puts it back; counters capped at 1e6', () {
      final r = MetricRegistry()
        ..count('push', 'ok', 1500000)
        ..count('pull', 'ok', 2)
        ..observe('push_latency', 0.2);
      final s = r.take();
      expect(s.counters, {('push', 'ok'): 1000000, ('pull', 'ok'): 2});
      expect(s.histograms['push_latency']!.counts[2], 1);
      expect(r.counters, {('push', 'ok'): 500000});
      expect(r.histograms, isEmpty);
      r
        ..observe('push_latency', 0.2)
        ..merge(s);
      expect(r.counters, {('push', 'ok'): 1500000, ('pull', 'ok'): 2});
      expect(r.histograms['push_latency']!.counts[2], 2);
      expect(r.histograms['push_latency']!.sumSeconds, closeTo(0.4, 1e-9));
    });

    test('at most 64 counters / 16 histograms per snapshot', () {
      final r = MetricRegistry();
      for (var i = 0; i < 70; i++) {
        r.count('c$i', '', 1);
      }
      for (var i = 0; i < 20; i++) {
        r.observe('h$i', 1);
      }
      final s = r.take();
      expect(s.counters, hasLength(64));
      expect(s.histograms, hasLength(16));
      expect(r.counters, hasLength(6));
      expect(r.histograms, hasLength(4));
    });
  });

  group('errors', () {
    test('recorded errors are redacted, deduplicated and persisted at once', () async {
      final t = make();
      Future<void> rec() async {
        try {
          throw StateError('failed for user@example.com');
        } catch (e, st) {
          await t.recordError(e, st);
        }
      }

      clock.now = DateTime.utc(2026, 1, 1);
      await rec();
      clock.now = DateTime.utc(2026, 1, 2);
      await rec();
      expect(t.pendingErrors, 1);
      final stored = jsonDecode((await kv.read(Telemetry.errorsKey))!) as List;
      expect(stored, hasLength(1));
      final e = stored.single as Map;
      expect(e['n'], 2);
      expect(e['t'], 'StateError');
      expect(e['m'], 'Bad state: failed for <email>');
      expect(e['at'], DateTime.utc(2026, 1, 1).millisecondsSinceEpoch);
      expect(e['s'], contains('telemetry_test.dart'));
      expect(e['s'], isNot(contains('file://')));
    });

    test('queue is bounded (oldest dropped)', () async {
      final t = make();
      for (var i = 0; i < 35; i++) {
        await t.recordError(StateError('e'), StackTrace.fromString('#0 f$i (package:a/b.dart:1:1)'));
      }
      expect(t.pendingErrors, 30);
      await t.flush(); // no transport: nothing happens
      t.attach(tr.call);
      await t.flush();
      final frames = [for (final e in tr.requests.single.errors) e.stackTrace];
      expect(frames.first, contains('f5 '));
    });

    test('native reports: type sanitized, message and trace redacted', () async {
      final t = make();
      await t.recordNativeReport(
          kind: TelemetryErrorKind.nativeCrash,
          type: 'java.lang.IllegalStateException',
          message: 'bad /sdcard/secret.pdf',
          stackTrace: '\tat a.B.c(B.kt:1)',
          occurredAt: DateTime.utc(2026, 9, 1),
          appVersion: '1.5.2');
      await t.recordNativeReport(
          kind: TelemetryErrorKind.anr, type: 'ANR', appVersion: 'garbage', fatal: false);
      t.attach(tr.call);
      await t.flush();
      final errs = tr.requests.single.errors;
      expect(errs[0].kind, ErrorKind.ERROR_KIND_NATIVE_CRASH);
      expect(errs[0].type, 'java.lang.IllegalStateException');
      expect(errs[0].message, 'bad <path>');
      expect(errs[0].appVersion, '1.5.2');
      expect(errs[0].fatal, isTrue);
      expect(errs[0].occurredAt.toDateTime(), DateTime.utc(2026, 9, 1));
      expect(errs[1].kind, ErrorKind.ERROR_KIND_ANR);
      expect(errs[1].appVersion, '');
      expect(errs[1].fatal, isFalse);
    });
  });

  group('persistence', () {
    test('a new instance on the same store restores errors and metrics', () async {
      final a = make();
      a.count('push', reason: 'ok', by: 3);
      a.observe('push_latency', const Duration(milliseconds: 300));
      await a.recordError(StateError('x'), null, kind: TelemetryErrorKind.flutterError);
      await clock.elapse(const Duration(seconds: 3)); // debounced metrics write
      expect(await kv.read(Telemetry.metricsKey), isNotNull);

      final b = make();
      b.count('push', reason: 'ok');
      await b.load();
      expect(b.counters, {('push', 'ok'): 4});
      expect(b.histograms['push_latency']!.counts[3], 1);
      expect(b.pendingErrors, 1);
    });

    test('pause and dispose persist metrics immediately', () async {
      final a = make();
      a.count('pull', reason: 'ok');
      a.onAppPaused();
      await pumpEventQueue();
      expect(await kv.read(Telemetry.metricsKey), contains('pull'));
      a.count('pull', reason: 'ok');
      await a.dispose();
      final b = make();
      await b.load();
      expect(b.counters, {('pull', 'ok'): 2});
    });

    test('corrupt stored state is ignored', () async {
      await kv.write(Telemetry.errorsKey, '{not json');
      await kv.write(Telemetry.metricsKey, '[1,2]');
      final t = make();
      await t.load();
      expect(t.pendingErrors, 0);
      expect(t.counters, isEmpty);
    });
  });

  group('toggle', () {
    test('off clears memory and store, records nothing, sends nothing', () async {
      final t = make();
      t.attach(tr.call);
      t.count('push', reason: 'ok');
      await t.recordError(StateError('x'), null);
      await clock.elapse(const Duration(seconds: 3));
      await t.setEnabled(false);
      expect(await kv.readAll(), isEmpty);
      t.count('push', reason: 'ok');
      t.observe('push_latency', const Duration(seconds: 1));
      await t.recordError(StateError('y'), null);
      await t.recordNativeReport(kind: TelemetryErrorKind.anr, type: 'ANR');
      expect(t.pendingErrors, 0);
      expect(t.counters, isEmpty);
      await t.flush();
      t.onAppPaused();
      t.onAppResumed();
      await clock.elapse(const Duration(hours: 2));
      expect(tr.requests, isEmpty);
      expect(await kv.readAll(), isEmpty);
      expect(clock.pending, isEmpty);
    });

    test('load() while disabled wipes data of an earlier run', () async {
      await kv.write(Telemetry.errorsKey, '[]');
      await kv.write(Telemetry.metricsKey, '{}');
      final t = make(enabled: false);
      await t.load();
      expect(await kv.readAll(), isEmpty);
    });

    test('on again: records and reports', () async {
      final t = make(enabled: false);
      t.attach(tr.call);
      await t.setEnabled(true);
      t.count('push', reason: 'ok');
      await t.flush();
      expect(tr.requests, hasLength(1));
    });
  });

  group('upload', () {
    test('report content: client info, counters, histograms, errors; acked data cleared',
        () async {
      final t = make();
      t.attach(tr.call);
      t.count('push', reason: 'ok', by: 2);
      t.observe('push_latency', const Duration(milliseconds: 70));
      await t.recordError(StateError('x'), StackTrace.fromString('#0 f (package:a/b.dart:1:2)'));
      await t.flush();
      final r = tr.requests.single;
      expect(r.client.platform, Platform.PLATFORM_ANDROID);
      expect(r.client.appVersion, '1.6.0');
      expect(r.client.coreVersion, isNotEmpty);
      expect(r.client.osVersion, '14');
      expect(r.client.deviceModel, 'Pixel 8');
      expect(r.client.buildMode, 'release');
      expect(r.counters.single.name, 'push');
      expect(r.counters.single.reason, 'ok');
      expect(r.counters.single.value.toInt(), 2);
      final h = r.histograms.single;
      expect(h.name, 'push_latency');
      expect([for (final c in h.bucketCounts) c.toInt()], [0, 1, 0, 0, 0, 0, 0, 0, 0, 0]);
      expect(h.sumSeconds, closeTo(0.07, 1e-9));
      final e = r.errors.single;
      expect(e.kind, ErrorKind.ERROR_KIND_DART_EXCEPTION);
      expect(e.type, 'StateError');
      expect(e.count, 1);
      expect(e.fingerprint, matches(RegExp(r'^[0-9a-f]{16}$')));
      expect(t.pendingErrors, 0);
      expect(t.counters, isEmpty);
      expect(await kv.read(Telemetry.errorsKey), isNull);
      // Nothing new → no RPC.
      await t.flush();
      expect(tr.requests, hasLength(1));
    });

    test('at most 20 errors per report, the rest in a follow-up', () async {
      final t = make(minGap: const Duration(seconds: 15));
      for (var i = 0; i < 25; i++) {
        await t.recordError(StateError('e'), StackTrace.fromString('#0 f$i (package:a/b.dart:1:1)'));
      }
      t.attach(tr.call);
      await t.flush();
      expect(tr.requests.single.errors, hasLength(20));
      expect(t.pendingErrors, 5);
      await t.flush(); // within the minimal gap: skipped
      expect(tr.requests, hasLength(1));
      await clock.elapse(const Duration(seconds: 15));
      expect(tr.requests, hasLength(2));
      expect(tr.requests[1].errors, hasLength(5));
      expect(t.pendingErrors, 0);
    });

    test('occurrences during an upload are kept', () async {
      final t = make();
      t.attach(tr.call);
      final st = StackTrace.fromString('#0 f (package:a/b.dart:1:1)');
      await t.recordError(StateError('e'), st);
      tr.hold = Completer();
      final f = t.flush();
      await pumpEventQueue();
      await t.recordError(StateError('e'), st);
      t.count('push', reason: 'ok');
      tr.hold!.complete();
      await f;
      expect(tr.requests.single.errors.single.count, 1);
      expect(t.pendingErrors, 1);
      expect(t.counters, {('push', 'ok'): 1});
    });

    test('one upload in flight at a time', () async {
      final t = make();
      t.attach(tr.call);
      t.count('push', reason: 'ok');
      tr.hold = Completer();
      final a = t.flush();
      final b = t.flush();
      tr.hold!.complete();
      await Future.wait([a, b]);
      expect(tr.requests, hasLength(1));
    });

    test('periodic reports every interval while attached; next_report_seconds honoured',
        () async {
      final t = make();
      t.attach(tr.call);
      t.count('push', reason: 'ok');
      await clock.elapse(const Duration(minutes: 14));
      expect(tr.requests, isEmpty);
      tr.answers.add(ReportResponse(nextReportSeconds: 60));
      await clock.elapse(const Duration(minutes: 1));
      expect(tr.requests, hasLength(1));
      t.count('push', reason: 'ok');
      await clock.elapse(const Duration(seconds: 60));
      expect(tr.requests, hasLength(2));
      t.detach();
      t.count('push', reason: 'ok');
      await clock.elapse(const Duration(hours: 1));
      expect(tr.requests, hasLength(2));
    });

    test('pending errors are reported ~10 s after attach', () async {
      final t = make();
      await t.recordError(StateError('crash'), null, fatal: true);
      t.attach(tr.call);
      await clock.elapse(const Duration(seconds: 9));
      expect(tr.requests, isEmpty);
      await clock.elapse(const Duration(seconds: 1));
      expect(tr.requests.single.errors.single.fatal, isTrue);
    });

    test('pause uploads; resume uploads only when due', () async {
      final t = make(minGap: const Duration(seconds: 15));
      t.attach(tr.call);
      t.count('push', reason: 'ok');
      t.onAppPaused();
      await pumpEventQueue();
      expect(tr.requests, hasLength(1));
      t.count('push', reason: 'ok');
      clock.now = clock.now.add(const Duration(minutes: 5));
      t.onAppResumed();
      await pumpEventQueue();
      expect(tr.requests, hasLength(1));
      clock.now = clock.now.add(const Duration(minutes: 10));
      t.onAppResumed();
      await pumpEventQueue();
      expect(tr.requests, hasLength(2));
    });

    test('failures: data merged back, exponential backoff 1 min → 1 h', () async {
      final t = make();
      t.attach(tr.call);
      t.count('push', reason: 'ok');
      await t.recordError(StateError('x'), null);
      for (var i = 0; i < 8; i++) {
        tr.answers.add(GrpcError.unavailable('down'));
      }
      await t.flush();
      expect(tr.requests, hasLength(1));
      expect(t.counters, {('push', 'ok'): 1});
      expect(t.pendingErrors, 1);
      await t.flush(); // backing off
      expect(tr.requests, hasLength(1));
      final waits = <int>[];
      for (var i = 0; i < 7; i++) {
        final before = tr.requests.length;
        var m = 0;
        while (tr.requests.length == before && m < 120) {
          await clock.elapse(const Duration(minutes: 1));
          m++;
        }
        waits.add(m);
      }
      expect(waits, [1, 2, 4, 8, 16, 32, 60]);
      // Success: everything sent once, backoff reset.
      await clock.elapse(const Duration(minutes: 60));
      expect(t.counters, isEmpty);
      expect(t.pendingErrors, 0);
      expect(tr.requests.last.counters.single.value.toInt(), 1);
    });

    test('RATE_LIMITED: retry after retry_after_seconds', () async {
      final t = make();
      t.attach(tr.call);
      t.count('push', reason: 'ok');
      tr.answers.add(BufferApiException(
          StatusCode.resourceExhausted, ErrorReason.ERROR_REASON_RATE_LIMITED,
          metadata: {'retry_after_seconds': '42'}));
      await t.flush();
      expect(t.counters, {('push', 'ok'): 1});
      await clock.elapse(const Duration(seconds: 41));
      expect(tr.requests, hasLength(1));
      await clock.elapse(const Duration(seconds: 1));
      expect(tr.requests, hasLength(2));
      expect(t.counters, isEmpty);
    });

    test('raw RESOURCE_EXHAUSTED without retry_after: retry after 1 min', () async {
      final t = make();
      t.attach(tr.call);
      t.count('push', reason: 'ok');
      tr.answers.add(GrpcError.resourceExhausted('slow down'));
      await t.flush();
      await clock.elapse(const Duration(seconds: 59));
      expect(tr.requests, hasLength(1));
      await clock.elapse(const Duration(seconds: 1));
      expect(tr.requests, hasLength(2));
    });

    test('MALFORMED_REQUEST: the rejected data is dropped', () async {
      final t = make();
      t.attach(tr.call);
      t.count('push', reason: 'ok');
      await t.recordError(StateError('x'), null);
      tr.answers.add(BufferApiException(
          StatusCode.invalidArgument, ErrorReason.ERROR_REASON_MALFORMED_REQUEST));
      await t.flush();
      expect(t.counters, isEmpty);
      expect(t.pendingErrors, 0);
    });

    test('UNIMPLEMENTED: silently stopped for the session, data kept; re-attach resumes',
        () async {
      final t = make();
      t.attach(tr.call);
      t.count('push', reason: 'ok');
      tr.answers.add(GrpcError.unimplemented('no'));
      await t.flush();
      expect(t.disabledForSession, isTrue);
      await clock.elapse(const Duration(seconds: 3)); // metrics write only
      expect(clock.pending, isEmpty);
      t.count('push', reason: 'ok');
      await t.flush();
      t.onAppPaused();
      await clock.elapse(const Duration(hours: 3));
      expect(tr.requests, hasLength(1));
      expect(t.counters, {('push', 'ok'): 2});
      t.attach(tr.call);
      await t.flush();
      expect(tr.requests, hasLength(2));
      expect(t.counters, isEmpty);
    });

    test('response.disabled: stopped for the session', () async {
      final t = make();
      t.attach(tr.call);
      t.count('push', reason: 'ok');
      tr.answers.add(ReportResponse(disabled: true));
      await t.flush();
      expect(t.disabledForSession, isTrue);
      await clock.elapse(const Duration(hours: 3));
      expect(tr.requests, hasLength(1));
    });

    test('transport errors never reach the caller', () async {
      final t = make();
      t.attach((_) => throw StateError('boom'));
      t.count('push', reason: 'ok');
      await t.flush();
      expect(t.counters, {('push', 'ok'): 1});
    });
  });

  group('instrumentation', () {
    test('lan_delivery: ≥ 1 peer → ok, 0 or error → failed', () async {
      final t = make();
      final results = <Object>[2, 0, StateError('x')];
      final sink = CountingPeerClipSink(_Sink(results), t);
      final clip = PeerClip(info: ClipInfo(), chunks: const []);
      expect(sink.isActive, isTrue);
      expect(await sink.deliver(clip), 2);
      expect(await sink.deliver(clip), 0);
      await expectLater(sink.deliver(clip), throwsStateError);
      expect(t.counters, {('lan_delivery', 'ok'): 1, ('lan_delivery', 'failed'): 2});
    });

    test('connect_time and reconnect (not the first connect, not after resume)', () async {
      final t = make();
      final c = ConnectionTelemetry(t)..markStart();
      c
        ..onStatus(ConnectionStatus.connecting)
        ..onStatus(ConnectionStatus.online);
      expect(t.histograms['connect_time']!.counts.reduce((a, b) => a + b), 1);
      expect(t.counters, isEmpty);
      c
        ..onStatus(ConnectionStatus.reconnecting)
        ..onStatus(ConnectionStatus.offline)
        ..onStatus(ConnectionStatus.online);
      expect(t.counters, {('reconnect', ''): 1});
      // Suspended in the background, resumed: not a reconnect, timed again.
      c
        ..onStatus(ConnectionStatus.idle)
        ..markStart()
        ..onStatus(ConnectionStatus.connecting)
        ..onStatus(ConnectionStatus.online);
      expect(t.counters, {('reconnect', ''): 1});
      expect(t.histograms['connect_time']!.counts.reduce((a, b) => a + b), 2);
    });
  });

  group('telemetryReasonFor', () {
    test('maps failures to classes', () {
      expect(telemetryReasonFor(TimeoutException('x')), 'timeout');
      expect(telemetryReasonFor(const SocketException('x')), 'network');
      expect(telemetryReasonFor(GrpcError.unavailable()), 'network');
      expect(telemetryReasonFor(GrpcError.deadlineExceeded()), 'timeout');
      expect(
          telemetryReasonFor(
              BufferApiException(StatusCode.resourceExhausted, ErrorReason.ERROR_REASON_RATE_LIMITED)),
          'rate_limited');
      expect(
          telemetryReasonFor(BufferApiException(
              StatusCode.invalidArgument, ErrorReason.ERROR_REASON_CLIP_TOO_LARGE)),
          'too_large');
      expect(telemetryReasonFor(ClipTooLargeException(2, 1)), 'too_large');
      expect(telemetryReasonFor(const FileTooLargeException(2, 1)), 'too_large');
      expect(telemetryReasonFor(MissingKeyException(3)), 'no_key');
      expect(telemetryReasonFor(const FileKeyMissingException(3)), 'no_key');
      expect(
          telemetryReasonFor(
              BufferApiException(StatusCode.unauthenticated, ErrorReason.ERROR_REASON_TOKEN_EXPIRED)),
          'auth');
      expect(
          telemetryReasonFor(
              BufferApiException(StatusCode.permissionDenied, ErrorReason.ERROR_REASON_DEVICE_REVOKED)),
          'auth');
      expect(telemetryReasonFor(GrpcError.internal('x')), 'server');
      expect(telemetryReasonFor(const FileStorageFullException()), 'server');
      expect(telemetryReasonFor(FileTransferInterruptedException(GrpcError.unavailable())),
          'network');
      expect(telemetryReasonFor(StateError('x')), 'other');
    });
  });
}

class _Sink implements PeerClipSink {
  _Sink(this.results);
  final List<Object> results;
  @override
  bool get isActive => true;
  @override
  Future<int> deliver(PeerClip clip) async {
    final r = results.removeAt(0);
    if (r is int) return r;
    throw r;
  }
}
