// This is a generated file - do not edit.
//
// Generated from buffer/v1/telemetry.proto.

// @dart = 3.3

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names
// ignore_for_file: curly_braces_in_flow_control_structures
// ignore_for_file: deprecated_member_use_from_same_package, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_relative_imports

import 'dart:async' as $async;
import 'dart:core' as $core;

import 'package:grpc/service_api.dart' as $grpc;
import 'package:protobuf/protobuf.dart' as $pb;

import 'telemetry.pb.dart' as $0;

export 'telemetry.pb.dart';

/// Optional (servers from release 1.6.0). Older servers answer
/// UNIMPLEMENTED: clients then stop reporting for the session, silently.
@$pb.GrpcServiceName('buffer.v1.TelemetryService')
class TelemetryServiceClient extends $grpc.Client {
  /// The hostname for this service.
  static const $core.String defaultHost = '';

  /// OAuth scopes needed for the client.
  static const $core.List<$core.String> oauthScopes = [
    '',
  ];

  TelemetryServiceClient(super.channel, {super.options, super.interceptors});

  /// Uploads the metric deltas and error reports collected since the last
  /// successful report. Errors: RESOURCE_EXHAUSTED/RATE_LIMITED
  /// (`retry_after_seconds`) — at most 6 reports per minute per device;
  /// INVALID_ARGUMENT/MALFORMED_REQUEST (`field`) — limits below violated.
  /// A rate-limited or failed report is retried later with the same (merged)
  /// data; a MALFORMED_REQUEST one is dropped (it would fail again).
  $grpc.ResponseFuture<$0.ReportResponse> report(
    $0.ReportRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$report, request, options: options);
  }

  // method descriptors

  static final _$report =
      $grpc.ClientMethod<$0.ReportRequest, $0.ReportResponse>(
          '/buffer.v1.TelemetryService/Report',
          ($0.ReportRequest value) => value.writeToBuffer(),
          $0.ReportResponse.fromBuffer);
}

@$pb.GrpcServiceName('buffer.v1.TelemetryService')
abstract class TelemetryServiceBase extends $grpc.Service {
  $core.String get $name => 'buffer.v1.TelemetryService';

  TelemetryServiceBase() {
    $addMethod($grpc.ServiceMethod<$0.ReportRequest, $0.ReportResponse>(
        'Report',
        report_Pre,
        false,
        false,
        ($core.List<$core.int> value) => $0.ReportRequest.fromBuffer(value),
        ($0.ReportResponse value) => value.writeToBuffer()));
  }

  $async.Future<$0.ReportResponse> report_Pre(
      $grpc.ServiceCall $call, $async.Future<$0.ReportRequest> $request) async {
    return report($call, await $request);
  }

  $async.Future<$0.ReportResponse> report(
      $grpc.ServiceCall call, $0.ReportRequest request);
}
