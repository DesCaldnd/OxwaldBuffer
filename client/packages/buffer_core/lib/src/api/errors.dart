import 'package:grpc/grpc.dart';
// ErrorInfo is decoded by package:grpc but not exported.
// ignore: implementation_imports
import 'package:grpc/src/generated/google/rpc/error_details.pb.dart';

import '../gen/buffer/v1/errors.pbenum.dart';

/// A gRPC error mapped to the contract's `ErrorReason` (CONTRACT.md §3).
class BufferApiException implements Exception {
  BufferApiException(this.code, this.reason,
      {this.metadata = const {}, this.message});

  factory BufferApiException.fromGrpc(GrpcError e) {
    ErrorReason? reason;
    var md = const <String, String>{};
    for (final d in e.details ?? const []) {
      if (d is ErrorInfo && d.domain == 'buffer.v1') {
        reason = _byName[d.reason];
        md = Map.of(d.metadata);
        break;
      }
    }
    return BufferApiException(e.code, reason, metadata: md, message: e.message);
  }

  static final _byName = {for (final r in ErrorReason.values) r.name: r};

  final int code;
  final ErrorReason? reason;
  final Map<String, String> metadata;
  final String? message;

  int? _int(String k) => int.tryParse(metadata[k] ?? '');

  int? get retryAfterSeconds => _int('retry_after_seconds');
  int? get currentEpoch => _int('current_epoch');
  int? get maxBytes => _int('max_bytes');

  /// Access token problem: refresh once and retry.
  bool get isTokenRetryable =>
      reason == ErrorReason.ERROR_REASON_TOKEN_EXPIRED ||
      reason == ErrorReason.ERROR_REASON_TOKEN_INVALID ||
      reason == ErrorReason.ERROR_REASON_TOKEN_MISSING;

  /// The session is over: a password login is required (S13).
  bool get requiresPassword => const {
        ErrorReason.ERROR_REASON_REFRESH_TOKEN_INVALID,
        ErrorReason.ERROR_REASON_REFRESH_TOKEN_REUSED,
        ErrorReason.ERROR_REASON_PASSWORD_CHANGED,
        ErrorReason.ERROR_REASON_SESSION_REVOKED,
        ErrorReason.ERROR_REASON_NAMESPACE_REMOVED,
      }.contains(reason);

  bool get isDeviceRevoked => reason == ErrorReason.ERROR_REASON_DEVICE_REVOKED;

  /// Transport-level failure worth retrying with backoff.
  bool get isTransient =>
      code == StatusCode.unavailable ||
      code == StatusCode.deadlineExceeded ||
      (code == StatusCode.unknown && reason == null) ||
      code == StatusCode.cancelled;

  bool has(ErrorReason r) => reason == r;

  @override
  String toString() =>
      'BufferApiException(${StatusCode.name(code)}, ${reason?.name}, $message)';
}

/// Runs [f] converting [GrpcError] into [BufferApiException].
Future<T> guardGrpc<T>(Future<T> Function() f) async {
  try {
    return await f();
  } on GrpcError catch (e) {
    throw BufferApiException.fromGrpc(e);
  }
}
