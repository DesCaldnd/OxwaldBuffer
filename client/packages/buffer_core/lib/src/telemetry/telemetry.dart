/// Client telemetry (telemetry.proto, CONTRACT.md §15): aggregated metrics
/// and redacted error / crash reports, uploaded to the user's own Buffer
/// server over the authenticated namespace session.
///
/// Privacy: never clip contents, file names, passwords, keys or tokens;
/// error messages and stack traces are redacted (see `redaction.dart`)
/// before they are queued or persisted. Switched off → nothing is
/// collected, persisted or sent.
library;

import 'dart:async';
import 'dart:convert';

import 'package:fixnum/fixnum.dart';
import 'package:grpc/grpc.dart';
import 'package:protobuf/well_known_types/google/protobuf/timestamp.pb.dart';

import '../api/errors.dart';
import '../auth/auth_manager.dart';
import '../gen/buffer/v1/common.pbenum.dart';
import '../gen/buffer/v1/errors.pbenum.dart';
import '../gen/buffer/v1/telemetry.pbgrpc.dart';
import '../storage/stores.dart';
import 'error_queue.dart';
import 'metrics.dart';
import 'redaction.dart';

export 'metrics.dart' show HistogramData, telemetryBucketBounds;

/// What produced an error report.
enum TelemetryErrorKind {
  dartException,
  flutterError,
  isolateError,
  nativeCrash,
  anr,
  other;

  ErrorKind get proto => switch (this) {
        dartException => ErrorKind.ERROR_KIND_DART_EXCEPTION,
        flutterError => ErrorKind.ERROR_KIND_FLUTTER_ERROR,
        isolateError => ErrorKind.ERROR_KIND_ISOLATE_ERROR,
        nativeCrash => ErrorKind.ERROR_KIND_NATIVE_CRASH,
        anr => ErrorKind.ERROR_KIND_ANR,
        other => ErrorKind.ERROR_KIND_OTHER,
      };
}

/// The reporting app (telemetry.proto `ClientInfo`); free of user data.
class TelemetryClientInfo {
  const TelemetryClientInfo({
    required this.platform,
    required this.appVersion,
    this.osVersion = '',
    this.deviceModel = '',
    this.buildMode = 'release',
  });

  /// buffer.v1 `Platform` (not UNSPECIFIED).
  final Platform platform;

  /// SemVer "MAJOR.MINOR.PATCH[-pre][+build]".
  final String appVersion;

  /// Coarse OS version ("14", "17.5"), ≤ 64 chars.
  final String osVersion;

  /// Coarse device model ("Pixel 8", "iPhone15,2"), ≤ 64 chars.
  final String deviceModel;

  /// "release", "profile" or "debug".
  final String buildMode;
}

/// Sends one report; throws [GrpcError] / [BufferApiException] on failure.
typedef TelemetryTransport = Future<ReportResponse> Function(ReportRequest request);

/// Creates timers (injectable for deterministic tests).
typedef TelemetryTimerFactory = Timer Function(Duration duration, void Function() callback);

Timer _defaultTimer(Duration d, void Function() f) => Timer(d, f);

/// `TelemetryService.Report` over an authenticated namespace channel (one
/// token refresh-and-retry like every other RPC, see [AuthManager.call]).
TelemetryTransport telemetryTransportFor(ClientChannel channel, AuthManager auth,
    {Duration timeout = const Duration(seconds: 20)}) {
  final client = TelemetryServiceClient(channel, interceptors: [auth.interceptor]);
  return (req) =>
      auth.call(() => client.report(req, options: CallOptions(timeout: timeout)));
}

/// Metrics registry + persisted error queue + uploader.
///
/// Never throws to callers and never logs contents. Uploads are
/// serialized (one in flight); a failed report is merged back and retried
/// with backoff (1 min doubling to 1 h; RATE_LIMITED → `retry_after_seconds`);
/// UNIMPLEMENTED or `ReportResponse.disabled` stop reporting until the next
/// [attach] (new session).
class Telemetry {
  Telemetry({
    required KvStore kv,
    required this.info,
    bool enabled = true,
    this.interval = const Duration(minutes: 15),
    DateTime Function()? now,
    TelemetryTimerFactory? timer,
    this.startupReportDelay = const Duration(seconds: 10),
    this.minUploadGap = const Duration(seconds: 15),
    this.persistDebounce = const Duration(seconds: 2),
    this.initialBackoff = const Duration(minutes: 1),
    this.maxBackoff = const Duration(hours: 1),
    this.maxQueuedErrors = 30,
    this.coreVersion = coreClientVersion,
  })  : _kv = kv,
        _enabled = enabled,
        _now = now ?? DateTime.now,
        _timer = timer ?? _defaultTimer,
        _queue = ErrorQueue(maxEntries: maxQueuedErrors);

  /// KvStore keys of the persisted state.
  static const errorsKey = 'telemetry.errors.v1';
  static const metricsKey = 'telemetry.metrics.v1';

  /// Errors per report (protocol limit).
  static const maxErrorsPerReport = 20;

  final TelemetryClientInfo info;

  /// Default period of reports while a session is attached.
  final Duration interval;

  /// Delay of the first report after [attach] when errors are pending
  /// (crash reports of the previous run).
  final Duration startupReportDelay;

  /// Minimal spacing of uploads (the server accepts 6 reports per minute).
  final Duration minUploadGap;

  /// Delay before changed metrics are written to the store.
  final Duration persistDebounce;
  final Duration initialBackoff;
  final Duration maxBackoff;
  final int maxQueuedErrors;
  final String coreVersion;

  final KvStore _kv;
  final DateTime Function() _now;
  final TelemetryTimerFactory _timer;
  final _metrics = MetricRegistry();
  final ErrorQueue _queue;

  bool _enabled;
  bool _disposed = false;
  TelemetryTransport? _transport;
  int _gen = 0;
  bool _sessionDisabled = false;
  DateTime? _backoffUntil;
  int _backoffAttempt = 0;
  DateTime? _lastAttempt;
  Duration? _serverInterval;
  Future<void>? _inflight;
  bool _backlog = false;
  Timer? _uploadTimer;
  Timer? _persistTimer;

  bool get enabled => _enabled;

  /// Distinct errors waiting for upload.
  int get pendingErrors => _queue.length;

  /// A transport is attached (a session is active).
  bool get attached => _transport != null;

  /// Reporting stopped for the attached session (UNIMPLEMENTED or the
  /// server's telemetry is off).
  bool get disabledForSession => _sessionDisabled;

  /// Pending counter deltas (name, reason) → value (tests, diagnostics).
  Map<(String, String), int> get counters => _metrics.counters;

  /// Pending histograms (tests, diagnostics).
  Map<String, HistogramData> get histograms => _metrics.histograms;

  /// Restores persisted state (pending errors, unsent metric deltas).
  /// Await once before use; when disabled, clears persisted data.
  Future<void> load() async {
    try {
      if (!_enabled) {
        await _wipeStore();
        return;
      }
      final e = await _kv.read(errorsKey);
      final m = await _kv.read(metricsKey);
      if (!_enabled) return;
      if (e != null) _queue.decodeInto(e);
      if (m != null) {
        try {
          _metrics.mergeJson(jsonDecode(m));
        } on FormatException {
          // Corrupt: start over.
        }
      }
    } catch (_) {
      // Storage failures never reach the app.
    }
  }

  /// Off → stops uploads, clears the queue and metrics (memory and store);
  /// nothing is recorded while off. On → resumes with an empty state.
  Future<void> setEnabled(bool on) async {
    if (on == _enabled) return;
    _enabled = on;
    if (!on) {
      _cancelTimers();
      _metrics.clear();
      _queue.clear();
      await _wipeStore();
    } else if (_transport != null) {
      _schedule(_nextDelay());
    }
  }

  /// Counter `name{reason}` += [by]. Cheap, sync; no-op when disabled or
  /// for invalid names (`[a-z0-9_]`, ≤ 32 chars).
  void count(String name, {String reason = '', int by = 1}) {
    if (!_enabled || _disposed) return;
    if (!isValidMetricName(name) || !isValidMetricReason(reason)) return;
    _metrics.count(name, reason, by);
    _metricsChanged();
  }

  /// Histogram observation (seconds, fixed buckets); no-op when disabled.
  void observe(String name, Duration d) {
    if (!_enabled || _disposed || !isValidMetricName(name)) return;
    final s = d.inMicroseconds / 1e6;
    _metrics.observe(name, s.isFinite && s > 0 ? s : 0);
    _metricsChanged();
  }

  /// Records an error: redacted, fingerprinted, deduplicated (count++) and
  /// persisted right away (a crash right after is reported next launch).
  Future<void> recordError(Object error, StackTrace? stack,
      {TelemetryErrorKind kind = TelemetryErrorKind.dartException,
      bool fatal = false}) async {
    if (!_enabled || _disposed) return;
    try {
      final type = errorTypeName(error);
      final message = redactErrorMessage(error, type: type);
      final st = stack == null ? '' : redactStackTrace(stack.toString());
      _add(kind, type, message, st, _now(), info.appVersion, fatal);
      await _persistErrors();
    } catch (_) {
      // Never throws (called from error handlers).
    }
  }

  /// Native crash / ANR of a previous run (Android exit info, MetricKit);
  /// [message] and [stackTrace] are redacted too.
  Future<void> recordNativeReport({
    required TelemetryErrorKind kind,
    required String type,
    String message = '',
    String stackTrace = '',
    DateTime? occurredAt,
    String? appVersion,
    bool fatal = true,
  }) async {
    if (!_enabled || _disposed) return;
    try {
      final ty = sanitizeTypeName(type);
      final v = appVersion ?? info.appVersion;
      _add(
          kind,
          ty.isEmpty ? 'unknown' : ty,
          redactMessage(ty, message),
          redactNativeTrace(stackTrace),
          occurredAt ?? _now(),
          SemVer.tryParse(v) == null ? '' : v,
          fatal);
      await _persistErrors();
    } catch (_) {
      // Never throws.
    }
  }

  void _add(TelemetryErrorKind kind, String type, String message, String stack,
      DateTime at, String appVersion, bool fatal) {
    _queue.add(QueuedError(
      kind: kind.name,
      type: type,
      message: message,
      stackTrace: stack,
      occurredAt: at,
      appVersion: appVersion,
      fingerprint: errorFingerprint(kind.name, type, stack, message: message),
      fatal: fatal,
    ));
  }

  // ------------------------------------------------------------ session

  /// A namespace session became active: reports go through [transport].
  /// Re-enables reporting stopped by UNIMPLEMENTED / `disabled`.
  void attach(TelemetryTransport transport) {
    _transport = transport;
    _gen++;
    _sessionDisabled = false;
    _backoffUntil = null;
    _backoffAttempt = 0;
    _serverInterval = null;
    if (!_enabled || _disposed) return;
    _schedule(_queue.isEmpty ? interval : startupReportDelay);
  }

  /// The session ended (logout, switch, close): no more uploads.
  void detach() {
    _transport = null;
    _gen++;
    _uploadTimer?.cancel();
    _uploadTimer = null;
  }

  /// App moved to the background: persists and tries an upload.
  void onAppPaused() {
    unawaited(_persistAll());
    unawaited(flush());
  }

  /// App in the foreground again: uploads when a report is due.
  void onAppResumed() {
    final last = _lastAttempt;
    if (last == null || !_now().isBefore(last.add(_period))) {
      unawaited(flush());
    }
  }

  Duration get _period => _serverInterval ?? interval;

  bool get _canUpload {
    if (!_enabled || _disposed || _transport == null || _sessionDisabled) {
      return false;
    }
    final now = _now();
    final b = _backoffUntil;
    if (b != null && now.isBefore(b)) return false;
    final last = _lastAttempt;
    if (last != null && now.isBefore(last.add(minUploadGap))) return false;
    return true;
  }

  /// Uploads now if enabled, a transport is attached and not backing off.
  /// Never throws.
  Future<void> flush() {
    final f = _inflight;
    if (f != null) return f;
    if (!_canUpload) return Future.value();
    final c = _inflight = _upload().catchError((Object _) {}).whenComplete(() {
      _inflight = null;
    });
    return c;
  }

  ReportRequest _request(MetricsSnapshot m, List<QueuedError> errors) => ReportRequest(
        client: ClientInfo(
          platform: info.platform,
          osVersion: _cut(info.osVersion, 64),
          appVersion: info.appVersion,
          coreVersion: _cut(coreVersion, 32),
          deviceModel: _cut(info.deviceModel, 64),
          buildMode: _cut(info.buildMode, 16),
        ),
        counters: [
          for (final e in m.counters.entries)
            CounterValue(name: e.key.$1, reason: e.key.$2, value: _u64(e.value)),
        ],
        histograms: [
          for (final e in m.histograms.entries)
            HistogramValue(
                name: e.key,
                bucketCounts: [for (final c in e.value.counts) _u64(c)],
                sumSeconds: e.value.sumSeconds),
        ],
        errors: [
          for (final e in errors)
            ErrorReport(
              kind: TelemetryErrorKind.values
                  .firstWhere((k) => k.name == e.kind,
                      orElse: () => TelemetryErrorKind.other)
                  .proto,
              type: e.type,
              message: e.message,
              stackTrace: e.stackTrace,
              occurredAt: Timestamp.fromDateTime(e.occurredAt.toUtc()),
              appVersion: e.appVersion,
              count: e.count,
              fingerprint: e.fingerprint,
              fatal: e.fatal,
            ),
        ],
      );

  Future<void> _upload() async {
    final transport = _transport!;
    final gen = _gen;
    _lastAttempt = _now();
    _backlog = false;
    final snap = _metrics.take();
    final errors = _queue.peek(maxErrorsPerReport);
    if (snap.isEmpty && errors.isEmpty) {
      _schedule(_nextDelay());
      return;
    }
    try {
      final r = await transport(_request(snap, errors));
      if (r.disabled) {
        _restore(snap);
        if (gen == _gen) _stopForSession();
        return;
      }
      _queue.ack(errors);
      _backlog = (errors.length == maxErrorsPerReport && !_queue.isEmpty) ||
          snap.counters.length == maxCountersPerReport ||
          snap.histograms.length == maxHistogramsPerReport;
      _backoffAttempt = 0;
      _backoffUntil = null;
      if (gen == _gen) {
        _serverInterval =
            r.nextReportSeconds > 0 ? Duration(seconds: r.nextReportSeconds) : null;
      }
      await _persistAll();
    } catch (e) {
      final api = e is GrpcError
          ? BufferApiException.fromGrpc(e)
          : e is BufferApiException
              ? e
              : null;
      if (api != null && api.code == StatusCode.unimplemented) {
        _restore(snap);
        if (gen == _gen) _stopForSession();
        return;
      }
      if (api != null &&
          (api.reason == ErrorReason.ERROR_REASON_RATE_LIMITED ||
              api.code == StatusCode.resourceExhausted)) {
        _restore(snap);
        final s = api.retryAfterSeconds;
        _backoffUntil = _now().add(s != null && s > 0 ? Duration(seconds: s) : initialBackoff);
      } else if (api != null && api.code == StatusCode.invalidArgument) {
        // The server will never accept this data: drop it rather than
        // blocking every later report.
        _queue.ack(errors);
        await _persistAll();
        _backoffUntil = _now().add(_nextBackoff());
      } else {
        _restore(snap);
        _backoffUntil = _now().add(_nextBackoff());
      }
    }
    if (gen == _gen) _schedule(_nextDelay());
  }

  Duration _nextBackoff() {
    final ms = initialBackoff.inMilliseconds * (1 << _backoffAttempt.clamp(0, 20));
    _backoffAttempt++;
    return Duration(milliseconds: ms.clamp(0, maxBackoff.inMilliseconds));
  }

  void _restore(MetricsSnapshot snap) {
    if (_enabled && !_disposed) {
      _metrics.merge(snap);
      _metricsChanged();
    }
  }

  void _stopForSession() {
    _sessionDisabled = true;
    _uploadTimer?.cancel();
    _uploadTimer = null;
  }

  Duration _nextDelay() {
    final now = _now();
    final b = _backoffUntil;
    if (b != null && now.isBefore(b)) return b.difference(now);
    // More than one report holds: follow up soon.
    if (_backlog) return minUploadGap;
    return _period;
  }

  void _schedule(Duration d) {
    _uploadTimer?.cancel();
    _uploadTimer = null;
    if (!_enabled || _disposed || _transport == null || _sessionDisabled) return;
    _uploadTimer = _timer(d, () {
      _uploadTimer = null;
      if (!_canUpload) {
        // Gap/backoff not over yet (e.g. a manual flush just ran).
        final now = _now();
        final until = [
          _backoffUntil,
          _lastAttempt?.add(minUploadGap),
        ].whereType<DateTime>().fold<DateTime>(now, (a, b) => b.isAfter(a) ? b : a);
        if (_enabled && _transport != null && !_sessionDisabled && !_disposed) {
          _schedule(until.difference(now) + const Duration(milliseconds: 1));
        }
        return;
      }
      unawaited(flush());
    });
  }

  void _cancelTimers() {
    _uploadTimer?.cancel();
    _uploadTimer = null;
    _persistTimer?.cancel();
    _persistTimer = null;
  }

  // ------------------------------------------------------------ persistence

  void _metricsChanged() {
    if (_persistTimer != null || _disposed) return;
    _persistTimer = _timer(persistDebounce, () {
      _persistTimer = null;
      unawaited(_persistMetrics());
    });
  }

  Future<void> _persistMetrics() async {
    if (!_enabled) return;
    try {
      if (_metrics.isEmpty) {
        await _kv.delete(metricsKey);
      } else {
        await _kv.write(metricsKey, jsonEncode(_metrics.toJson()));
      }
    } catch (_) {}
  }

  Future<void> _persistErrors() async {
    if (!_enabled) return;
    try {
      if (_queue.isEmpty) {
        await _kv.delete(errorsKey);
      } else {
        await _kv.write(errorsKey, _queue.encode());
      }
    } catch (_) {}
  }

  Future<void> _persistAll() async {
    _persistTimer?.cancel();
    _persistTimer = null;
    await _persistMetrics();
    await _persistErrors();
  }

  Future<void> _wipeStore() async {
    try {
      await _kv.delete(errorsKey);
      await _kv.delete(metricsKey);
    } catch (_) {}
  }

  /// Persists pending state and stops timers; later calls are no-ops.
  Future<void> dispose() async {
    if (_disposed) return;
    await _persistAll();
    _disposed = true;
    _cancelTimers();
    _transport = null;
  }
}

String _cut(String s, int max) => s.length <= max ? s : s.substring(0, max);

Int64 _u64(int v) => Int64(v < 0 ? 0 : v);
