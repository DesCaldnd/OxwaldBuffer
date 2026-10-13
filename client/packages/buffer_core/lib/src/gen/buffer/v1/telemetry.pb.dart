// This is a generated file - do not edit.
//
// Generated from buffer/v1/telemetry.proto.

// @dart = 3.3

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names
// ignore_for_file: curly_braces_in_flow_control_structures
// ignore_for_file: deprecated_member_use_from_same_package, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_relative_imports

import 'dart:core' as $core;

import 'package:fixnum/fixnum.dart' as $fixnum;
import 'package:protobuf/protobuf.dart' as $pb;
import 'package:protobuf/well_known_types/google/protobuf/timestamp.pb.dart'
    as $1;

import 'common.pbenum.dart' as $2;
import 'telemetry.pbenum.dart';

export 'package:protobuf/protobuf.dart' show GeneratedMessageGenericExtensions;

export 'telemetry.pbenum.dart';

/// The reporting client. Every string is free of user data.
class ClientInfo extends $pb.GeneratedMessage {
  factory ClientInfo({
    $2.Platform? platform,
    $core.String? osVersion,
    $core.String? appVersion,
    $core.String? coreVersion,
    $core.String? deviceModel,
    $core.String? buildMode,
  }) {
    final result = ClientInfo._();
    if (platform != null) result.platform = platform;
    if (osVersion != null) result.osVersion = osVersion;
    if (appVersion != null) result.appVersion = appVersion;
    if (coreVersion != null) result.coreVersion = coreVersion;
    if (deviceModel != null) result.deviceModel = deviceModel;
    if (buildMode != null) result.buildMode = buildMode;
    return result;
  }

  ClientInfo._();

  factory ClientInfo.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ClientInfo()..mergeFromBuffer(data, registry);
  factory ClientInfo.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ClientInfo()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ClientInfo',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: ClientInfo.$_createMessage)
    ..aE<$2.Platform>(1, _omitFieldNames ? '' : 'platform',
        enumValues: $2.Platform.values)
    ..aOS(2, _omitFieldNames ? '' : 'osVersion')
    ..aOS(3, _omitFieldNames ? '' : 'appVersion')
    ..aOS(4, _omitFieldNames ? '' : 'coreVersion')
    ..aOS(5, _omitFieldNames ? '' : 'deviceModel')
    ..aOS(6, _omitFieldNames ? '' : 'buildMode')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ClientInfo clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ClientInfo copyWith(void Function(ClientInfo) updates) =>
      super.copyWith((message) => updates(message as ClientInfo)) as ClientInfo;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ClientInfo() / ClientInfo.new instead')
  static ClientInfo create() => ClientInfo._();
  static $pb.GeneratedMessage $_createMessage() => ClientInfo._();
  @$core.override
  ClientInfo createEmptyInstance() => ClientInfo._();
  @$core.pragma('dart2js:noInline')
  static ClientInfo getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<ClientInfo>(ClientInfo.$_createMessage);
  static ClientInfo? _defaultInstance;

  /// Required (not UNSPECIFIED).
  @$pb.TagNumber(1)
  $2.Platform get platform => $_getN(0);
  @$pb.TagNumber(1)
  set platform($2.Platform value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasPlatform() => $_has(0);
  @$pb.TagNumber(1)
  void clearPlatform() => $_clearField(1);

  /// Coarse OS version, e.g. "14", "17.5", "10.0.22631", "Ubuntu 24.04"
  /// (≤ 64 chars).
  @$pb.TagNumber(2)
  $core.String get osVersion => $_getSZ(1);
  @$pb.TagNumber(2)
  set osVersion($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasOsVersion() => $_has(1);
  @$pb.TagNumber(2)
  void clearOsVersion() => $_clearField(2);

  /// App version, SemVer "MAJOR.MINOR.PATCH[-pre][+build]" (required).
  @$pb.TagNumber(3)
  $core.String get appVersion => $_getSZ(2);
  @$pb.TagNumber(3)
  set appVersion($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasAppVersion() => $_has(2);
  @$pb.TagNumber(3)
  void clearAppVersion() => $_clearField(3);

  /// buffer_core version (≤ 32 chars, informative).
  @$pb.TagNumber(4)
  $core.String get coreVersion => $_getSZ(3);
  @$pb.TagNumber(4)
  set coreVersion($core.String value) => $_setString(3, value);
  @$pb.TagNumber(4)
  $core.bool hasCoreVersion() => $_has(3);
  @$pb.TagNumber(4)
  void clearCoreVersion() => $_clearField(4);

  /// Coarse device model, e.g. "Pixel 8", "iPhone15,2", "MacBookPro18,3"
  /// (≤ 64 chars, optional).
  @$pb.TagNumber(5)
  $core.String get deviceModel => $_getSZ(4);
  @$pb.TagNumber(5)
  set deviceModel($core.String value) => $_setString(4, value);
  @$pb.TagNumber(5)
  $core.bool hasDeviceModel() => $_has(4);
  @$pb.TagNumber(5)
  void clearDeviceModel() => $_clearField(5);

  /// Build mode: "release", "profile" or "debug" (≤ 16 chars, optional).
  @$pb.TagNumber(6)
  $core.String get buildMode => $_getSZ(5);
  @$pb.TagNumber(6)
  set buildMode($core.String value) => $_setString(5, value);
  @$pb.TagNumber(6)
  $core.bool hasBuildMode() => $_has(5);
  @$pb.TagNumber(6)
  void clearBuildMode() => $_clearField(6);
}

/// Monotonic counter delta since the previous report.
///
/// Names and reasons understood by the server (others are ignored and
/// counted, never rejected, so newer clients work with older servers):
///   push, pull, file_upload, file_download — reason = "ok" or a failure
///       class: "network", "timeout", "rate_limited", "too_large", "auth",
///       "no_key", "server", "other";
///   lan_delivery, bt_delivery — per carrier (local network, Bluetooth
///       LE): reason "ok" (delivered to ≥ 1 nearby device over it) or
///       "failed" (tried over it, no device took the clip);
///   reconnect — reason "" (event stream re-established after a loss);
///   cache_restore — reason "hit" (offline cache had history) or "miss".
class CounterValue extends $pb.GeneratedMessage {
  factory CounterValue({
    $core.String? name,
    $core.String? reason,
    $fixnum.Int64? value,
  }) {
    final result = CounterValue._();
    if (name != null) result.name = name;
    if (reason != null) result.reason = reason;
    if (value != null) result.value = value;
    return result;
  }

  CounterValue._();

  factory CounterValue.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CounterValue()..mergeFromBuffer(data, registry);
  factory CounterValue.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CounterValue()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'CounterValue',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: CounterValue.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'name')
    ..aOS(2, _omitFieldNames ? '' : 'reason')
    ..a<$fixnum.Int64>(3, _omitFieldNames ? '' : 'value', $pb.PbFieldType.OU6,
        defaultOrMaker: $fixnum.Int64.ZERO)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CounterValue clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CounterValue copyWith(void Function(CounterValue) updates) =>
      super.copyWith((message) => updates(message as CounterValue))
          as CounterValue;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use CounterValue() / CounterValue.new instead')
  static CounterValue create() => CounterValue._();
  static $pb.GeneratedMessage $_createMessage() => CounterValue._();
  @$core.override
  CounterValue createEmptyInstance() => CounterValue._();
  @$core.pragma('dart2js:noInline')
  static CounterValue getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<CounterValue>(
          CounterValue.$_createMessage);
  static CounterValue? _defaultInstance;

  /// ≤ 32 chars, [a-z0-9_].
  @$pb.TagNumber(1)
  $core.String get name => $_getSZ(0);
  @$pb.TagNumber(1)
  set name($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasName() => $_has(0);
  @$pb.TagNumber(1)
  void clearName() => $_clearField(1);

  /// ≤ 32 chars, [a-z0-9_] or empty.
  @$pb.TagNumber(2)
  $core.String get reason => $_getSZ(1);
  @$pb.TagNumber(2)
  set reason($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasReason() => $_has(1);
  @$pb.TagNumber(2)
  void clearReason() => $_clearField(2);

  /// Delta (≤ 1 000 000 per report).
  @$pb.TagNumber(3)
  $fixnum.Int64 get value => $_getI64(2);
  @$pb.TagNumber(3)
  set value($fixnum.Int64 value) => $_setInt64(2, value);
  @$pb.TagNumber(3)
  $core.bool hasValue() => $_has(2);
  @$pb.TagNumber(3)
  void clearValue() => $_clearField(3);
}

/// Histogram delta since the previous report, fixed buckets (seconds):
///   0.05, 0.1, 0.25, 0.5, 1, 2.5, 5, 10, 30, +Inf
/// Names understood by the server: push_latency, fetch_latency,
/// connect_time (until the event stream is live), startup_time (app start
/// until content is shown).
class HistogramValue extends $pb.GeneratedMessage {
  factory HistogramValue({
    $core.String? name,
    $core.Iterable<$fixnum.Int64>? bucketCounts,
    $core.double? sumSeconds,
  }) {
    final result = HistogramValue._();
    if (name != null) result.name = name;
    if (bucketCounts != null) result.bucketCounts.addAll(bucketCounts);
    if (sumSeconds != null) result.sumSeconds = sumSeconds;
    return result;
  }

  HistogramValue._();

  factory HistogramValue.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      HistogramValue()..mergeFromBuffer(data, registry);
  factory HistogramValue.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      HistogramValue()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'HistogramValue',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: HistogramValue.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'name')
    ..p<$fixnum.Int64>(
        2, _omitFieldNames ? '' : 'bucketCounts', $pb.PbFieldType.KU6)
    ..aD(3, _omitFieldNames ? '' : 'sumSeconds')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  HistogramValue clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  HistogramValue copyWith(void Function(HistogramValue) updates) =>
      super.copyWith((message) => updates(message as HistogramValue))
          as HistogramValue;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use HistogramValue() / HistogramValue.new instead')
  static HistogramValue create() => HistogramValue._();
  static $pb.GeneratedMessage $_createMessage() => HistogramValue._();
  @$core.override
  HistogramValue createEmptyInstance() => HistogramValue._();
  @$core.pragma('dart2js:noInline')
  static HistogramValue getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<HistogramValue>(
          HistogramValue.$_createMessage);
  static HistogramValue? _defaultInstance;

  /// ≤ 32 chars, [a-z0-9_].
  @$pb.TagNumber(1)
  $core.String get name => $_getSZ(0);
  @$pb.TagNumber(1)
  set name($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasName() => $_has(0);
  @$pb.TagNumber(1)
  void clearName() => $_clearField(1);

  /// Exactly 10 NON-cumulative counts, one per bucket above (last = +Inf),
  /// each ≤ 1 000 000.
  @$pb.TagNumber(2)
  $pb.PbList<$fixnum.Int64> get bucketCounts => $_getList(1);

  /// Sum of observations in seconds (finite, ≥ 0, ≤ 10^7 × the number of
  /// observations).
  @$pb.TagNumber(3)
  $core.double get sumSeconds => $_getN(2);
  @$pb.TagNumber(3)
  set sumSeconds($core.double value) => $_setDouble(2, value);
  @$pb.TagNumber(3)
  $core.bool hasSumSeconds() => $_has(2);
  @$pb.TagNumber(3)
  void clearSumSeconds() => $_clearField(3);
}

/// One (possibly deduplicated) error.
class ErrorReport extends $pb.GeneratedMessage {
  factory ErrorReport({
    ErrorKind? kind,
    $core.String? type,
    $core.String? message,
    $core.String? stackTrace,
    $1.Timestamp? occurredAt,
    $core.String? appVersion,
    $core.int? count,
    $core.String? fingerprint,
    $core.bool? fatal,
  }) {
    final result = ErrorReport._();
    if (kind != null) result.kind = kind;
    if (type != null) result.type = type;
    if (message != null) result.message = message;
    if (stackTrace != null) result.stackTrace = stackTrace;
    if (occurredAt != null) result.occurredAt = occurredAt;
    if (appVersion != null) result.appVersion = appVersion;
    if (count != null) result.count = count;
    if (fingerprint != null) result.fingerprint = fingerprint;
    if (fatal != null) result.fatal = fatal;
    return result;
  }

  ErrorReport._();

  factory ErrorReport.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ErrorReport()..mergeFromBuffer(data, registry);
  factory ErrorReport.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ErrorReport()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ErrorReport',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: ErrorReport.$_createMessage)
    ..aE<ErrorKind>(1, _omitFieldNames ? '' : 'kind',
        enumValues: ErrorKind.values)
    ..aOS(2, _omitFieldNames ? '' : 'type')
    ..aOS(3, _omitFieldNames ? '' : 'message')
    ..aOS(4, _omitFieldNames ? '' : 'stackTrace')
    ..aOM<$1.Timestamp>(5, _omitFieldNames ? '' : 'occurredAt',
        subBuilder: $1.Timestamp.$_createMessage)
    ..aOS(6, _omitFieldNames ? '' : 'appVersion')
    ..aI(7, _omitFieldNames ? '' : 'count', fieldType: $pb.PbFieldType.OU3)
    ..aOS(8, _omitFieldNames ? '' : 'fingerprint')
    ..aOB(9, _omitFieldNames ? '' : 'fatal')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ErrorReport clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ErrorReport copyWith(void Function(ErrorReport) updates) =>
      super.copyWith((message) => updates(message as ErrorReport))
          as ErrorReport;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ErrorReport() / ErrorReport.new instead')
  static ErrorReport create() => ErrorReport._();
  static $pb.GeneratedMessage $_createMessage() => ErrorReport._();
  @$core.override
  ErrorReport createEmptyInstance() => ErrorReport._();
  @$core.pragma('dart2js:noInline')
  static ErrorReport getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<ErrorReport>(
          ErrorReport.$_createMessage);
  static ErrorReport? _defaultInstance;

  /// Required (not UNSPECIFIED).
  @$pb.TagNumber(1)
  ErrorKind get kind => $_getN(0);
  @$pb.TagNumber(1)
  set kind(ErrorKind value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasKind() => $_has(0);
  @$pb.TagNumber(1)
  void clearKind() => $_clearField(1);

  /// Exception / signal type, e.g. "StateError", "SIGSEGV" (≤ 128 chars).
  @$pb.TagNumber(2)
  $core.String get type => $_getSZ(1);
  @$pb.TagNumber(2)
  set type($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasType() => $_has(1);
  @$pb.TagNumber(2)
  void clearType() => $_clearField(2);

  /// Redacted message (≤ 1024 chars; empty when dropped by redaction).
  @$pb.TagNumber(3)
  $core.String get message => $_getSZ(2);
  @$pb.TagNumber(3)
  set message($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasMessage() => $_has(2);
  @$pb.TagNumber(3)
  void clearMessage() => $_clearField(3);

  /// Redacted stack trace (≤ 16 KiB).
  @$pb.TagNumber(4)
  $core.String get stackTrace => $_getSZ(3);
  @$pb.TagNumber(4)
  set stackTrace($core.String value) => $_setString(3, value);
  @$pb.TagNumber(4)
  $core.bool hasStackTrace() => $_has(3);
  @$pb.TagNumber(4)
  void clearStackTrace() => $_clearField(4);

  /// First occurrence (client clock).
  @$pb.TagNumber(5)
  $1.Timestamp get occurredAt => $_getN(4);
  @$pb.TagNumber(5)
  set occurredAt($1.Timestamp value) => $_setField(5, value);
  @$pb.TagNumber(5)
  $core.bool hasOccurredAt() => $_has(4);
  @$pb.TagNumber(5)
  void clearOccurredAt() => $_clearField(5);
  @$pb.TagNumber(5)
  $1.Timestamp ensureOccurredAt() => $_ensure(4);

  /// App version that produced the error (may be older than
  /// ClientInfo.app_version for crashes of a previous run; SemVer or empty).
  @$pb.TagNumber(6)
  $core.String get appVersion => $_getSZ(5);
  @$pb.TagNumber(6)
  set appVersion($core.String value) => $_setString(5, value);
  @$pb.TagNumber(6)
  $core.bool hasAppVersion() => $_has(5);
  @$pb.TagNumber(6)
  void clearAppVersion() => $_clearField(6);

  /// Occurrences merged into this report (≥ 1; 0 is read as 1).
  @$pb.TagNumber(7)
  $core.int get count => $_getIZ(6);
  @$pb.TagNumber(7)
  set count($core.int value) => $_setUnsignedInt32(6, value);
  @$pb.TagNumber(7)
  $core.bool hasCount() => $_has(6);
  @$pb.TagNumber(7)
  void clearCount() => $_clearField(7);

  /// Stable id of the error (hex, ≤ 64 chars): hash of kind, type and the
  /// top frames, so repeats deduplicate on the device and group in Grafana.
  @$pb.TagNumber(8)
  $core.String get fingerprint => $_getSZ(7);
  @$pb.TagNumber(8)
  set fingerprint($core.String value) => $_setString(7, value);
  @$pb.TagNumber(8)
  $core.bool hasFingerprint() => $_has(7);
  @$pb.TagNumber(8)
  void clearFingerprint() => $_clearField(8);

  /// The error ended the process (native crash, ANR kill).
  @$pb.TagNumber(9)
  $core.bool get fatal => $_getBF(8);
  @$pb.TagNumber(9)
  set fatal($core.bool value) => $_setBool(8, value);
  @$pb.TagNumber(9)
  $core.bool hasFatal() => $_has(8);
  @$pb.TagNumber(9)
  void clearFatal() => $_clearField(9);
}

/// Limits (MALFORMED_REQUEST beyond them): ≤ 64 counters, ≤ 16
/// histograms, ≤ 20 errors, serialized request ≤ 512 KiB.
class ReportRequest extends $pb.GeneratedMessage {
  factory ReportRequest({
    ClientInfo? client,
    $core.Iterable<CounterValue>? counters,
    $core.Iterable<HistogramValue>? histograms,
    $core.Iterable<ErrorReport>? errors,
  }) {
    final result = ReportRequest._();
    if (client != null) result.client = client;
    if (counters != null) result.counters.addAll(counters);
    if (histograms != null) result.histograms.addAll(histograms);
    if (errors != null) result.errors.addAll(errors);
    return result;
  }

  ReportRequest._();

  factory ReportRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ReportRequest()..mergeFromBuffer(data, registry);
  factory ReportRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ReportRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ReportRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: ReportRequest.$_createMessage)
    ..aOM<ClientInfo>(1, _omitFieldNames ? '' : 'client',
        subBuilder: ClientInfo.$_createMessage)
    ..pPM<CounterValue>(2, _omitFieldNames ? '' : 'counters',
        subBuilder: CounterValue.$_createMessage)
    ..pPM<HistogramValue>(3, _omitFieldNames ? '' : 'histograms',
        subBuilder: HistogramValue.$_createMessage)
    ..pPM<ErrorReport>(4, _omitFieldNames ? '' : 'errors',
        subBuilder: ErrorReport.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ReportRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ReportRequest copyWith(void Function(ReportRequest) updates) =>
      super.copyWith((message) => updates(message as ReportRequest))
          as ReportRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ReportRequest() / ReportRequest.new instead')
  static ReportRequest create() => ReportRequest._();
  static $pb.GeneratedMessage $_createMessage() => ReportRequest._();
  @$core.override
  ReportRequest createEmptyInstance() => ReportRequest._();
  @$core.pragma('dart2js:noInline')
  static ReportRequest getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<ReportRequest>(
          ReportRequest.$_createMessage);
  static ReportRequest? _defaultInstance;

  @$pb.TagNumber(1)
  ClientInfo get client => $_getN(0);
  @$pb.TagNumber(1)
  set client(ClientInfo value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasClient() => $_has(0);
  @$pb.TagNumber(1)
  void clearClient() => $_clearField(1);
  @$pb.TagNumber(1)
  ClientInfo ensureClient() => $_ensure(0);

  @$pb.TagNumber(2)
  $pb.PbList<CounterValue> get counters => $_getList(1);

  @$pb.TagNumber(3)
  $pb.PbList<HistogramValue> get histograms => $_getList(2);

  @$pb.TagNumber(4)
  $pb.PbList<ErrorReport> get errors => $_getList(3);
}

class ReportResponse extends $pb.GeneratedMessage {
  factory ReportResponse({
    $core.bool? disabled,
    $core.int? nextReportSeconds,
  }) {
    final result = ReportResponse._();
    if (disabled != null) result.disabled = disabled;
    if (nextReportSeconds != null) result.nextReportSeconds = nextReportSeconds;
    return result;
  }

  ReportResponse._();

  factory ReportResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ReportResponse()..mergeFromBuffer(data, registry);
  factory ReportResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ReportResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ReportResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: ReportResponse.$_createMessage)
    ..aOB(1, _omitFieldNames ? '' : 'disabled')
    ..aI(2, _omitFieldNames ? '' : 'nextReportSeconds',
        fieldType: $pb.PbFieldType.OU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ReportResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ReportResponse copyWith(void Function(ReportResponse) updates) =>
      super.copyWith((message) => updates(message as ReportResponse))
          as ReportResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ReportResponse() / ReportResponse.new instead')
  static ReportResponse create() => ReportResponse._();
  static $pb.GeneratedMessage $_createMessage() => ReportResponse._();
  @$core.override
  ReportResponse createEmptyInstance() => ReportResponse._();
  @$core.pragma('dart2js:noInline')
  static ReportResponse getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<ReportResponse>(
          ReportResponse.$_createMessage);
  static ReportResponse? _defaultInstance;

  /// Telemetry is switched off on this server (`telemetry.enabled: false`):
  /// nothing was recorded; stop reporting for this session.
  @$pb.TagNumber(1)
  $core.bool get disabled => $_getBF(0);
  @$pb.TagNumber(1)
  set disabled($core.bool value) => $_setBool(0, value);
  @$pb.TagNumber(1)
  $core.bool hasDisabled() => $_has(0);
  @$pb.TagNumber(1)
  void clearDisabled() => $_clearField(1);

  /// Suggested delay before the next periodic report, seconds (0 = client
  /// default).
  @$pb.TagNumber(2)
  $core.int get nextReportSeconds => $_getIZ(1);
  @$pb.TagNumber(2)
  set nextReportSeconds($core.int value) => $_setUnsignedInt32(1, value);
  @$pb.TagNumber(2)
  $core.bool hasNextReportSeconds() => $_has(1);
  @$pb.TagNumber(2)
  void clearNextReportSeconds() => $_clearField(2);
}

const $core.bool _omitFieldNames =
    $core.bool.fromEnvironment('protobuf.omit_field_names');
const $core.bool _omitMessageNames =
    $core.bool.fromEnvironment('protobuf.omit_message_names');
