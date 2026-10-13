import 'dart:io' as io;

import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Native crash reports of previous runs → [Telemetry] (channel
/// `app.buffer/crash`, reported once):
///
/// * Android 11+ (CrashReports.kt): `exitReasons {sinceMs}` — Java crashes,
///   native crashes and ANRs from ApplicationExitInfo after the last
///   reported one ([lastExitKey] in the KV store);
/// * iOS 14+ / macOS 12+ (AppDelegate.swift): `takeDiagnostics` — MetricKit
///   crash and hang diagnostics, deleted natively once taken;
/// * elsewhere (Windows, Linux, older OS versions) nothing: the channel is
///   missing or returns an empty list.
///
/// Messages and traces are redacted by [Telemetry] before they are queued.
class NativeCrashReports {
  NativeCrashReports({
    required this.telemetry,
    required this.kv,
    MethodChannel? channel,
    bool? android,
    DateTime Function()? now,
  })  : channel = channel ?? crashChannel,
        android = android ?? io.Platform.isAndroid,
        _now = now ?? DateTime.now;

  static const crashChannel = MethodChannel('app.buffer/crash');

  /// Timestamp (ms since epoch) of the newest Android exit already reported.
  static const lastExitKey = 'telemetry.native.lastExitMs';

  /// On the first run only exits of the last week are reported.
  static const firstRunWindow = Duration(days: 7);

  final Telemetry telemetry;
  final KvStore kv;
  final MethodChannel channel;
  final bool android;
  final DateTime Function() _now;

  /// Records the reports of previous runs; returns how many. Never throws.
  Future<int> collect() async {
    if (!telemetry.enabled) return 0;
    try {
      return android ? await _android() : await _apple();
    } on MissingPluginException {
      return 0;
    } on Object catch (e) {
      debugPrint('native crash reports: $e');
      return 0;
    }
  }

  Future<int> _android() async {
    final stored = int.tryParse(await kv.read(lastExitKey) ?? '');
    final since = stored ??
        _now().subtract(firstRunWindow).millisecondsSinceEpoch;
    final list = await channel.invokeListMethod<Object?>(
            'exitReasons', {'sinceMs': since}) ??
        const [];
    var newest = since;
    var n = 0;
    for (final raw in list) {
      if (raw is! Map) continue;
      final ts = (raw['timestamp'] as num?)?.toInt() ?? 0;
      if (ts <= since) continue;
      if (ts > newest) newest = ts;
      final r = mapAndroidExit(raw);
      if (r == null) continue;
      await telemetry.recordNativeReport(
        kind: r.kind,
        type: r.type,
        message: r.message,
        stackTrace: r.stackTrace,
        occurredAt: r.occurredAt,
      );
      n++;
    }
    if (stored == null || newest > stored) {
      await kv.write(lastExitKey, '$newest');
    }
    return n;
  }

  Future<int> _apple() async {
    final list =
        await channel.invokeListMethod<Object?>('takeDiagnostics') ?? const [];
    var n = 0;
    for (final raw in list) {
      if (raw is! Map) continue;
      final r = mapAppleDiagnostic(raw);
      if (r == null) continue;
      await telemetry.recordNativeReport(
        kind: r.kind,
        type: r.type,
        message: r.message,
        stackTrace: r.stackTrace,
        occurredAt: r.occurredAt,
        appVersion: r.appVersion,
      );
      n++;
    }
    return n;
  }
}

/// Coarse hardware model from the native side ("Pixel 8", "iPhone15,2",
/// "MacBookPro18,3"), '' where unavailable. Never throws.
Future<String> nativeDeviceModel(
        {MethodChannel channel = NativeCrashReports.crashChannel}) =>
    _nativeString(channel, 'deviceModel');

/// Android version from the native side, e.g. "14 (API 34)" ('' elsewhere).
Future<String> nativeOsVersion(
        {MethodChannel channel = NativeCrashReports.crashChannel}) =>
    _nativeString(channel, 'osVersion');

Future<String> _nativeString(MethodChannel channel, String method) async {
  try {
    final m = (await channel.invokeMethod<String>(method))?.trim() ?? '';
    return m.length <= 64 ? m : m.substring(0, 64);
  } on Object {
    return '';
  }
}

/// A native report mapped for [Telemetry.recordNativeReport].
@immutable
class NativeReport {
  const NativeReport({
    required this.kind,
    required this.type,
    this.message = '',
    this.stackTrace = '',
    this.occurredAt,
    this.appVersion,
  });

  final TelemetryErrorKind kind;
  final String type, message, stackTrace;
  final DateTime? occurredAt;
  final String? appVersion;
}

DateTime? _time(Object? ms) => ms is num && ms > 0
    ? DateTime.fromMillisecondsSinceEpoch(ms.toInt(), isUtc: true)
    : null;

String _str(Object? v) => v is String ? v : '';

/// Android ApplicationExitInfo entry → report (null for unknown kinds).
NativeReport? mapAndroidExit(Map<Object?, Object?> e) {
  final trace = _str(e['trace']);
  final description = _str(e['description']);
  final at = _time(e['timestamp']);
  switch (e['kind']) {
    case 'crash':
      return NativeReport(
        kind: TelemetryErrorKind.nativeCrash,
        type: javaExceptionType(trace) ?? javaExceptionType(description) ??
            'crash',
        message: description,
        stackTrace: trace,
        occurredAt: at,
      );
    case 'native_crash':
      final sig = RegExp(r'\b(SIG[A-Z]{2,6})\b').firstMatch(trace)?.group(1);
      return NativeReport(
        kind: TelemetryErrorKind.nativeCrash,
        type: sig == null ? 'native_crash' : 'native_crash:$sig',
        message: description,
        stackTrace: trace,
        occurredAt: at,
      );
    case 'anr':
      return NativeReport(
        kind: TelemetryErrorKind.anr,
        type: 'anr',
        message: description,
        stackTrace: trace,
        occurredAt: at,
      );
  }
  return null;
}

/// Exception class of a Java stack trace, e.g.
/// "java.lang.IllegalStateException" (first lines only).
String? javaExceptionType(String trace) {
  final re = RegExp(
      r'^\s*(?:Caused by:\s*|Exception in thread "[^"]*"\s*)?((?:[A-Za-z_$][\w$]*\.)+[A-Za-z_$][\w$]*(?:Exception|Error|Throwable))\b');
  var i = 0;
  for (final line in trace.split('\n')) {
    if (i++ >= 8) break;
    final m = re.firstMatch(line);
    if (m != null) return m.group(1);
  }
  return null;
}

/// MetricKit diagnostic (iOS / macOS) → report (null for unknown kinds).
NativeReport? mapAppleDiagnostic(Map<Object?, Object?> d) {
  final at = _time(d['timestamp']);
  final version = _str(d['appVersion']);
  final stack = _str(d['callStack']);
  switch (d['kind']) {
    case 'crash':
      final exc = machExceptionName(d['exceptionType']);
      final sig = signalName(d['signal']);
      final type = [?exc, ?sig].join(':');
      return NativeReport(
        kind: TelemetryErrorKind.nativeCrash,
        type: type.isEmpty ? 'crash' : type,
        message: _str(d['terminationReason']),
        stackTrace: stack,
        occurredAt: at,
        appVersion: version.isEmpty ? null : version,
      );
    case 'hang':
      return NativeReport(
        kind: TelemetryErrorKind.anr,
        type: 'hang',
        stackTrace: stack,
        occurredAt: at,
        appVersion: version.isEmpty ? null : version,
      );
  }
  return null;
}

const _machExceptions = {
  1: 'EXC_BAD_ACCESS',
  2: 'EXC_BAD_INSTRUCTION',
  3: 'EXC_ARITHMETIC',
  4: 'EXC_EMULATION',
  5: 'EXC_SOFTWARE',
  6: 'EXC_BREAKPOINT',
  7: 'EXC_SYSCALL',
  8: 'EXC_MACH_SYSCALL',
  9: 'EXC_RPC_ALERT',
  10: 'EXC_CRASH',
  11: 'EXC_RESOURCE',
  12: 'EXC_GUARD',
  13: 'EXC_CORPSE_NOTIFY',
};

const _signals = {
  1: 'SIGHUP',
  2: 'SIGINT',
  3: 'SIGQUIT',
  4: 'SIGILL',
  5: 'SIGTRAP',
  6: 'SIGABRT',
  7: 'SIGEMT',
  8: 'SIGFPE',
  9: 'SIGKILL',
  10: 'SIGBUS',
  11: 'SIGSEGV',
  12: 'SIGSYS',
  13: 'SIGPIPE',
  14: 'SIGALRM',
  15: 'SIGTERM',
};

/// Mach exception type name (`EXC_…`), `EXC_<n>` if unknown, null if absent.
String? machExceptionName(Object? v) =>
    v is num ? _machExceptions[v.toInt()] ?? 'EXC_${v.toInt()}' : null;

/// Darwin signal name (`SIG…`), `SIG<n>` if unknown, null if absent / 0.
String? signalName(Object? v) => v is num && v.toInt() != 0
    ? _signals[v.toInt()] ?? 'SIG${v.toInt()}'
    : null;
