import 'package:grpc/grpc.dart';
// ErrorInfo is decoded by package:grpc but not exported.
// ignore: implementation_imports
import 'package:grpc/src/generated/google/rpc/error_details.pb.dart';

import '../gen/buffer/v1/errors.pbenum.dart';

/// Bound interactive RPCs while allowing file streams to run until idle.
final interactiveCallOptions = CallOptions(timeout: const Duration(seconds: 15));

/// A gRPC error mapped to the contract's `ErrorReason` (CONTRACT.md §3).
class BufferApiException implements Exception {
  BufferApiException(this.code, this.reason,
      {this.metadata = const {}, this.message, String? reasonName})
      : reasonName = reasonName ?? reason?.name;

  factory BufferApiException.fromGrpc(GrpcError e) {
    ErrorReason? reason;
    String? name;
    var md = const <String, String>{};
    for (final d in e.details ?? const []) {
      if (d is ErrorInfo && d.domain == 'buffer.v1') {
        name = d.reason;
        reason = _byName[d.reason];
        md = Map.of(d.metadata);
        break;
      }
    }
    return BufferApiException(e.code, reason,
        metadata: md, message: e.message, reasonName: name);
  }

  static final _byName = {for (final r in ErrorReason.values) r.name: r};

  final int code;
  final ErrorReason? reason;

  /// `ErrorInfo.reason` as sent, also for reasons newer than the generated
  /// enum (then [reason] is null).
  final String? reasonName;
  final Map<String, String> metadata;
  final String? message;

  int? _int(String k) => int.tryParse(metadata[k] ?? '');

  int? get retryAfterSeconds => _int('retry_after_seconds');
  int? get currentEpoch => _int('current_epoch');
  int? get maxBytes => _int('max_bytes');

  /// `TOO_MANY_PINNED` metadata (contract v1.2).
  int? get maxPinned => _int('max_pinned');

  /// `UPLOAD_OFFSET_MISMATCH` metadata (contract v1.2).
  int? get nextChunk => _int('next_chunk');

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
      !isStorageFull &&
      (code == StatusCode.unavailable ||
          code == StatusCode.deadlineExceeded ||
          (code == StatusCode.unknown && reasonName == null) ||
          code == StatusCode.cancelled);

  bool has(ErrorReason r) => reason == r;

  /// The server's disk is full (`ERROR_REASON_STORAGE_FULL`, matched by name
  /// so it works before the enum is regenerated).
  bool get isStorageFull => reasonName == storageFullReason;

  static const storageFullReason = 'ERROR_REASON_STORAGE_FULL';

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
