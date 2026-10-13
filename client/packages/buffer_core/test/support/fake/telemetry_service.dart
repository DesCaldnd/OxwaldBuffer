import 'package:buffer_core/api.dart';
import 'package:grpc/grpc.dart';

import 'fake_server.dart';

/// Behaviour and recordings of the fake TelemetryService.
class FakeTelemetry {
  /// false → the service is not registered (UNIMPLEMENTED). Set before
  /// `FakeBufferServer.start`.
  bool implemented = true;

  /// Answer `ReportResponse.disabled` (nothing recorded).
  bool disabled = false;

  /// `next_report_seconds` of the response.
  int nextReportSeconds = 0;

  /// Reject the next N reports with RATE_LIMITED (`retry_after_seconds`).
  int rateLimitNext = 0;
  int retryAfterSeconds = 7;

  /// Accepted reports (with the authenticated device id).
  final reports = <ReportRequest>[];
  final deviceIds = <String>[];

  /// Every received request, accepted or not.
  final received = <ReportRequest>[];
}

final _semver = RegExp(
    r'^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-[0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?$');
final _name = RegExp(r'^[a-z0-9_]{1,32}$');
final _reason = RegExp(r'^[a-z0-9_]{0,32}$');

class FakeTelemetryService extends TelemetryServiceBase {
  FakeTelemetryService(this.s);
  final FakeBufferServer s;

  FakeTelemetry get t => s.telemetry;

  @override
  Future<ReportResponse> report(ServiceCall call, ReportRequest r) async {
    await s.hook('Report');
    final (_, dev) = s.authorize(call);
    t.received.add(r);
    if (t.rateLimitNext > 0) {
      t.rateLimitNext--;
      throw apiError(StatusCode.resourceExhausted,
          ErrorReason.ERROR_REASON_RATE_LIMITED,
          {'retry_after_seconds': '${t.retryAfterSeconds}'});
    }
    Never bad(String field) => throw apiError(StatusCode.invalidArgument,
        ErrorReason.ERROR_REASON_MALFORMED_REQUEST, {'field': field});
    if (r.client.platform == Platform.PLATFORM_UNSPECIFIED) bad('client.platform');
    if (!_semver.hasMatch(r.client.appVersion)) bad('client.app_version');
    if (r.counters.length > 64) bad('counters');
    if (r.histograms.length > 16) bad('histograms');
    if (r.errors.length > 20) bad('errors');
    for (final c in r.counters) {
      if (!_name.hasMatch(c.name) || !_reason.hasMatch(c.reason)) bad('counters.name');
      if (c.value.toInt() > 1000000) bad('counters.value');
    }
    for (final h in r.histograms) {
      if (!_name.hasMatch(h.name) || h.bucketCounts.length != 10) bad('histograms');
      if (!h.sumSeconds.isFinite || h.sumSeconds < 0) bad('histograms.sum_seconds');
    }
    for (final e in r.errors) {
      if (e.kind == ErrorKind.ERROR_KIND_UNSPECIFIED) bad('errors.kind');
      if (e.type.length > 128) bad('errors.type');
      if (e.message.length > 1024) bad('errors.message');
      if (e.stackTrace.length > 16 * 1024) bad('errors.stack_trace');
      if (e.fingerprint.length > 64) bad('errors.fingerprint');
    }
    if (t.disabled) return ReportResponse(disabled: true);
    t.reports.add(r);
    t.deviceIds.add(dev.info.deviceId);
    return ReportResponse(nextReportSeconds: t.nextReportSeconds);
  }
}
