import 'package:buffer_app/platform/crash_reports.dart';
import 'package:buffer_app/platform/os_version.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

typedef _Native = ({
  TelemetryErrorKind kind,
  String type,
  String message,
  String stackTrace,
  DateTime? occurredAt,
  String? appVersion,
});

class _SpyTelemetry extends Telemetry {
  _SpyTelemetry({super.enabled})
      : super(
          kv: InMemoryKvStore(),
          info: const TelemetryClientInfo(
              platform: Platform.PLATFORM_ANDROID, appVersion: '1.6.0'),
        );

  final native = <_Native>[];

  @override
  Future<void> recordNativeReport(
      {required TelemetryErrorKind kind,
      required String type,
      String message = '',
      String stackTrace = '',
      DateTime? occurredAt,
      String? appVersion,
      bool fatal = true}) {
    native.add((
      kind: kind,
      type: type,
      message: message,
      stackTrace: stackTrace,
      occurredAt: occurredAt,
      appVersion: appVersion,
    ));
    return super.recordNativeReport(
        kind: kind,
        type: type,
        message: message,
        stackTrace: stackTrace,
        occurredAt: occurredAt,
        appVersion: appVersion,
        fatal: fatal);
  }
}

const _channel = MethodChannel('app.buffer/crash-test');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final now = DateTime.utc(2026, 10, 13, 12);
  late List<MethodCall> calls;

  void mock(Object? Function(MethodCall) f) {
    calls = [];
    messenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);
      return f(call);
    });
  }

  tearDown(() => messenger.setMockMethodCallHandler(_channel, null));

  group('Android exit reasons', () {
    final t1 = now.subtract(const Duration(hours: 2)).millisecondsSinceEpoch;
    final t2 = now.subtract(const Duration(hours: 1)).millisecondsSinceEpoch;
    final exits = [
      {
        'kind': 'crash',
        'timestamp': t1,
        'description': 'crash',
        'trace': 'java.lang.IllegalStateException: Not allowed\n'
            '\tat app.buffer.buffer_app.MainActivity.onCall(MainActivity.kt:12)',
        'importance': 100,
      },
      {
        'kind': 'native_crash',
        'timestamp': t2,
        'description': null,
        'trace': 'Abort message\nsignal 11 (SIGSEGV), code 1\nlibflutter.so',
        'importance': 100,
        'pss': 12345,
      },
      {
        'kind': 'anr',
        'timestamp': t2 - 10,
        'description': 'Input dispatching timed out',
        'trace': '"main" prio=5 tid=1 Native',
        'importance': 100,
      },
      {'kind': 'other', 'timestamp': t2 - 20},
    ];

    test('maps kinds and types, persists the newest timestamp', () async {
      final kv = InMemoryKvStore();
      final t = _SpyTelemetry();
      mock((_) => exits);
      final r = NativeCrashReports(
          telemetry: t, kv: kv, channel: _channel, android: true, now: () => now);
      expect(await r.collect(), 3);
      expect(calls.single.method, 'exitReasons');
      expect((calls.single.arguments as Map)['sinceMs'],
          now.subtract(const Duration(days: 7)).millisecondsSinceEpoch);
      expect(t.native.map((n) => n.kind), [
        TelemetryErrorKind.nativeCrash,
        TelemetryErrorKind.nativeCrash,
        TelemetryErrorKind.anr,
      ]);
      expect(t.native.map((n) => n.type),
          ['java.lang.IllegalStateException', 'native_crash:SIGSEGV', 'anr']);
      expect(t.native[0].occurredAt,
          DateTime.fromMillisecondsSinceEpoch(t1, isUtc: true));
      expect(t.native[2].message, 'Input dispatching timed out');
      expect(t.native[1].stackTrace, contains('libflutter.so'));
      expect(t.pendingErrors, 3);
      expect(await kv.read(NativeCrashReports.lastExitKey), '$t2');

      // Next launch: only newer exits are asked for (and reported).
      mock((_) => exits);
      expect(await r.collect(), 0);
      expect((calls.single.arguments as Map)['sinceMs'], t2);
    });

    test('nothing when disabled; missing channel is tolerated', () async {
      final kv = InMemoryKvStore();
      final off = _SpyTelemetry(enabled: false);
      mock((_) => exits);
      expect(
          await NativeCrashReports(
                  telemetry: off, kv: kv, channel: _channel, android: true)
              .collect(),
          0);
      expect(calls, isEmpty);

      messenger.setMockMethodCallHandler(_channel, null); // MissingPlugin
      final t = _SpyTelemetry();
      expect(
          await NativeCrashReports(
                  telemetry: t, kv: kv, channel: _channel, android: true)
              .collect(),
          0);
      expect(
          await NativeCrashReports(
                  telemetry: t, kv: kv, channel: _channel, android: false)
              .collect(),
          0);
      expect(await nativeDeviceModel(channel: _channel), '');
    });

    test('channel errors are swallowed', () async {
      mock((_) => throw PlatformException(code: 'crash'));
      final t = _SpyTelemetry();
      expect(
          await NativeCrashReports(
                  telemetry: t,
                  kv: InMemoryKvStore(),
                  channel: _channel,
                  android: true)
              .collect(),
          0);
    });

    test('javaExceptionType', () {
      expect(javaExceptionType('java.lang.RuntimeException: boom'),
          'java.lang.RuntimeException');
      expect(
          javaExceptionType('Process: x\nCaused by: '
              'android.os.DeadObjectException\n\tat a.b(c.java:1)'),
          'android.os.DeadObjectException');
      expect(javaExceptionType('java.lang.OutOfMemoryError'),
          'java.lang.OutOfMemoryError');
      expect(javaExceptionType('just text'), isNull);
      expect(javaExceptionType(''), isNull);
    });
  });

  group('MetricKit diagnostics', () {
    test('crashes and hangs are mapped', () async {
      final ts = now.millisecondsSinceEpoch;
      mock((call) => call.method == 'takeDiagnostics'
          ? [
              {
                'kind': 'crash',
                'timestamp': ts,
                'appVersion': '1.5.2',
                'exceptionType': 1,
                'exceptionCode': 0,
                'signal': 11,
                'terminationReason': 'Namespace SIGNAL, Code 11',
                'callStack': '{"callStacks":[]}',
              },
              {
                'kind': 'crash',
                'timestamp': ts,
                'appVersion': '1.5.2',
                'callStack': '{}',
              },
              {
                'kind': 'hang',
                'timestamp': ts,
                'appVersion': '1.5.2',
                'hangDurationMs': 4200.0,
                'callStack': '{"callStacks":[]}',
              },
              {'kind': 'cpu', 'timestamp': ts},
            ]
          : null);
      final t = _SpyTelemetry();
      final n = await NativeCrashReports(
              telemetry: t,
              kv: InMemoryKvStore(),
              channel: _channel,
              android: false)
          .collect();
      expect(n, 3);
      expect(calls.single.method, 'takeDiagnostics');
      expect(t.native.map((e) => e.kind), [
        TelemetryErrorKind.nativeCrash,
        TelemetryErrorKind.nativeCrash,
        TelemetryErrorKind.anr,
      ]);
      expect(t.native.map((e) => e.type),
          ['EXC_BAD_ACCESS:SIGSEGV', 'crash', 'hang']);
      expect(t.native[0].message, 'Namespace SIGNAL, Code 11');
      expect(t.native[0].stackTrace, '{"callStacks":[]}');
      expect(t.native[0].appVersion, '1.5.2');
      expect(t.native[0].occurredAt,
          DateTime.fromMillisecondsSinceEpoch(ts, isUtc: true));
    });

    test('names', () {
      expect(machExceptionName(10), 'EXC_CRASH');
      expect(machExceptionName(99), 'EXC_99');
      expect(machExceptionName(null), isNull);
      expect(signalName(6), 'SIGABRT');
      expect(signalName(0), isNull);
    });
  });

  test('deviceModel / osVersion from the channel', () async {
    mock((call) => switch (call.method) {
          'deviceModel' => ' Pixel 8 ',
          'osVersion' => '14 (API 34)',
          _ => null,
        });
    expect(await nativeDeviceModel(channel: _channel), 'Pixel 8');
    expect(await nativeOsVersion(channel: _channel), '14 (API 34)');
  });

  test('coarseOsVersion', () {
    expect(coarseOsVersion('Version 14.5 (Build 23F79)'), '14.5');
    expect(coarseOsVersion('Version 17.5.1 (Build 21F90)'), '17.5.1');
    expect(coarseOsVersion('"Windows 10 Pro" 10.0 (Build 22631)'),
        '10.0.22631');
    expect(
        coarseOsVersion('Linux 6.5.0-27-generic #28-Ubuntu SMP PREEMPT_DYNAMIC '
            'Thu Mar  7 18:21:00 UTC 2024'),
        'Linux 6.5.0-27-generic');
    expect(coarseOsVersion('x' * 100).length, 64);
  });
}
