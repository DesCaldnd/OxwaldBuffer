import 'dart:ui' show ErrorCallback, PlatformDispatcher;

import 'package:buffer_app/platform/error_hooks.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

class _SpyTelemetry extends Telemetry {
  _SpyTelemetry({super.enabled})
      : super(
          kv: InMemoryKvStore(),
          info: const TelemetryClientInfo(
              platform: Platform.PLATFORM_MACOS, appVersion: '1.6.0'),
        );

  final recorded = <(Object, TelemetryErrorKind)>[];
  bool throwOnRecord = false;

  @override
  Future<void> recordError(Object error, StackTrace? stack,
      {TelemetryErrorKind kind = TelemetryErrorKind.dartException,
      bool fatal = false}) {
    if (throwOnRecord) throw StateError('broken telemetry');
    recorded.add((error, kind));
    return super.recordError(error, stack, kind: kind, fatal: fatal);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FlutterExceptionHandler? savedFlutter;
  late ErrorCallback? savedPlatform;

  setUp(() {
    savedFlutter = FlutterError.onError;
    savedPlatform = PlatformDispatcher.instance.onError;
  });

  tearDown(() {
    FlutterError.onError = savedFlutter;
    PlatformDispatcher.instance.onError = savedPlatform;
  });

  test('FlutterError.onError records and chains to the previous handler',
      () async {
    final presented = <FlutterErrorDetails>[];
    FlutterError.onError = presented.add;
    final t = _SpyTelemetry();
    final restore = installErrorHooks(t);
    final details = FlutterErrorDetails(
        exception: StateError('layout broke'), stack: StackTrace.current);
    FlutterError.onError!(details);
    await Future<void>.delayed(Duration.zero);
    expect(presented, [details]);
    expect(t.recorded.single.$2, TelemetryErrorKind.flutterError);
    expect(t.pendingErrors, 1);
    restore();
    expect(FlutterError.onError, isNot(same(savedFlutter)));
    FlutterError.onError!(details);
    expect(presented, hasLength(2));
    expect(t.recorded, hasLength(1)); // uninstalled
  });

  test('PlatformDispatcher.onError records; unhandled stays unhandled',
      () async {
    PlatformDispatcher.instance.onError = null;
    final t = _SpyTelemetry();
    final restore = installErrorHooks(t);
    final handled =
        PlatformDispatcher.instance.onError!(ArgumentError('x'), StackTrace.empty);
    expect(handled, isFalse); // the engine still logs it
    expect(t.recorded.single.$2, TelemetryErrorKind.dartException);
    restore();
    expect(PlatformDispatcher.instance.onError, isNull);
  });

  test('PlatformDispatcher.onError chains to an existing handler', () {
    final seen = <Object>[];
    PlatformDispatcher.instance.onError = (e, st) {
      seen.add(e);
      return true;
    };
    final t = _SpyTelemetry();
    final restore = installErrorHooks(t);
    expect(PlatformDispatcher.instance.onError!('boom', StackTrace.empty),
        isTrue);
    expect(seen, ['boom']);
    expect(t.recorded, hasLength(1));
    restore();
  });

  test('recording never throws and nothing is recorded while disabled', () {
    final presented = <FlutterErrorDetails>[];
    FlutterError.onError = presented.add;
    final broken = _SpyTelemetry()..throwOnRecord = true;
    var restore = installErrorHooks(broken);
    final details = FlutterErrorDetails(exception: Exception('e'));
    FlutterError.onError!(details);
    expect(presented, hasLength(1));
    restore();

    final off = _SpyTelemetry(enabled: false);
    restore = installErrorHooks(off);
    FlutterError.onError!(details);
    expect(off.recorded, isEmpty);
    expect(off.pendingErrors, 0);
    expect(presented, hasLength(2));
    restore();
  });
}
