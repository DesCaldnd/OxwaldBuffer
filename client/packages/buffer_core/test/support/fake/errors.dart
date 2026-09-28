// ignore_for_file: implementation_imports
import 'dart:convert';

import 'package:buffer_core/api.dart';
import 'package:grpc/grpc.dart';
import 'package:grpc/src/generated/google/protobuf/any.pb.dart';
import 'package:grpc/src/generated/google/rpc/error_details.pb.dart';
import 'package:grpc/src/generated/google/rpc/status.pb.dart';

/// Builds a GrpcError carrying a buffer.v1 ErrorInfo, like the Go server.
GrpcError apiError(
  int code,
  ErrorReason reason, [
  Map<String, String> metadata = const {},
]) => apiErrorNamed(code, reason.name, metadata);

/// Like [apiError] with a raw reason name (reasons newer than the enum).
GrpcError apiErrorNamed(
  int code,
  String reason, [
  Map<String, String> metadata = const {},
]) {
  final info = ErrorInfo(
    reason: reason,
    domain: 'buffer.v1',
    metadata: metadata.entries,
  );
  final status = Status(
    code: code,
    message: reason,
    details: [
      Any(
        typeUrl: 'type.googleapis.com/google.rpc.ErrorInfo',
        value: info.writeToBuffer(),
      ),
    ],
  );
  return GrpcError.custom(code, reason, null, null, {
    'grpc-status-details-bin': base64Url
        .encode(status.writeToBuffer())
        .replaceAll('=', ''),
  });
}
