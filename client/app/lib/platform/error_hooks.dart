import 'dart:async';
import 'dart:isolate';

import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/foundation.dart';

/// Installs the global error hooks that feed [telemetry] (error reports to
/// the user's own server; nothing is recorded while telemetry is off). The
/// existing behaviour is kept: errors are still presented / logged exactly
/// as without the hooks.
///
/// * [FlutterError.onError] (build, layout, gestures …) →
///   [TelemetryErrorKind.flutterError], then the previous handler (by default
///   [FlutterError.presentError]);
/// * [PlatformDispatcher.onError] (uncaught async errors of the root zone) →
///   [TelemetryErrorKind.dartException], then the previous handler; without
///   one `false` is returned so the engine still logs the error as
///   unhandled;
/// * an error listener on the current isolate →
///   [TelemetryErrorKind.isolateError] (errors the two above did not see).
///
/// Recording never throws. Returns a function that restores the previous
/// handlers (tests).
VoidCallback installErrorHooks(Telemetry telemetry) {
  final recorder = _Recorder(telemetry);

  final prevFlutter = FlutterError.onError;
  void onFlutterError(FlutterErrorDetails details) {
    recorder.record(details.exception, details.stack,
        TelemetryErrorKind.flutterError);
    (prevFlutter ?? FlutterError.presentError)(details);
  }

  FlutterError.onError = onFlutterError;

  final dispatcher = PlatformDispatcher.instance;
  final prevPlatform = dispatcher.onError;
  bool onPlatformError(Object error, StackTrace stack) {
    recorder.record(error, stack, TelemetryErrorKind.dartException);
    if (prevPlatform != null) return prevPlatform(error, stack);
    // Unhandled: the engine prints it as before.
    return false;
  }

  dispatcher.onError = onPlatformError;

  RawReceivePort? port;
  try {
    port = RawReceivePort((Object? message) {
      // [error.toString(), stackTrace.toString() or null]
      if (message is! List || message.isEmpty) return;
      final error = '${message[0]}';
      final stack = message.length > 1 && message[1] != null
          ? '${message[1]}'
          : '';
      if (recorder.seenRecently(error)) return;
      recorder.record(RemoteError(error, stack),
          stack.isEmpty ? null : StackTrace.fromString(stack),
          TelemetryErrorKind.isolateError);
    }, 'buffer.telemetry.errors');
    Isolate.current.addErrorListener(port.sendPort);
  } on Object catch (e) {
    debugPrint('isolate error listener: $e');
  }

  return () {
    if (identical(FlutterError.onError, onFlutterError)) {
      FlutterError.onError = prevFlutter;
    }
    if (identical(dispatcher.onError, onPlatformError)) {
      dispatcher.onError = prevPlatform;
    }
    final p = port;
    if (p != null) {
      try {
        Isolate.current.removeErrorListener(p.sendPort);
      } on Object {
        // ignore
      }
      p.close();
    }
  };
}

class _Recorder {
  _Recorder(this.telemetry);

  final Telemetry telemetry;
  bool _busy = false;
  String? _lastError;
  DateTime? _lastAt;

  /// The same error reached the isolate listener after a hook recorded it.
  bool seenRecently(String error) {
    final at = _lastAt;
    return error == _lastError &&
        at != null &&
        DateTime.now().difference(at) < const Duration(seconds: 5);
  }

  void record(Object error, StackTrace? stack, TelemetryErrorKind kind) {
    if (_busy) return; // an error while recording an error
    _busy = true;
    try {
      _lastError = '$error';
      _lastAt = DateTime.now();
      if (!telemetry.enabled) return;
      unawaited(Future<void>.sync(
              () => telemetry.recordError(error, stack, kind: kind))
          .catchError((Object e) => debugPrint('telemetry: $e')));
    } on Object catch (e) {
      debugPrint('telemetry: $e');
    } finally {
      _busy = false;
    }
  }
}
