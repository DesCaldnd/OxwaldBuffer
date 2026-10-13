import 'dart:async';
import 'dart:io';

import 'package:grpc/grpc.dart';

import '../api/errors.dart';
import '../auth/session.dart';
import '../client/server_check.dart';
import '../files/models.dart';
import '../gen/buffer/v1/errors.pbenum.dart';
import '../sync/models.dart';

/// Failure classes of the `push`, `pull`, `file_upload` and
/// `file_download` counters (telemetry.proto `CounterValue`).
abstract final class TelemetryReason {
  static const ok = 'ok';
  static const network = 'network';
  static const timeout = 'timeout';
  static const rateLimited = 'rate_limited';
  static const tooLarge = 'too_large';
  static const auth = 'auth';
  static const noKey = 'no_key';
  static const server = 'server';
  static const other = 'other';
}

/// Maps an operation failure to its telemetry failure class ("network",
/// "timeout", "rate_limited", "too_large", "auth", "no_key", "server",
/// "other").
String telemetryReasonFor(Object error) {
  final e = error;
  if (e is TimeoutException) return TelemetryReason.timeout;
  if (e is SocketException ||
      e is TlsException ||
      e is HttpException ||
      e is ServerUnavailableException) {
    return TelemetryReason.network;
  }
  if (e is ClipTooLargeException ||
      e is FileTooLargeException ||
      e is FilesQuotaExceededException) {
    return TelemetryReason.tooLarge;
  }
  if (e is MissingKeyException || e is FileKeyMissingException) {
    return TelemetryReason.noKey;
  }
  if (e is SessionEndedException) return TelemetryReason.auth;
  if (e is FileTransferInterruptedException) return TelemetryReason.network;
  if (e is FileStorageFullException) return TelemetryReason.server;
  if (e is FileServerException) {
    final r = telemetryReasonFor(e.cause);
    return r == TelemetryReason.other ? TelemetryReason.server : r;
  }
  if (e is GrpcError) return _api(BufferApiException.fromGrpc(e));
  if (e is BufferApiException) return _api(e);
  return TelemetryReason.other;
}

String _api(BufferApiException e) {
  if (e.reason == ErrorReason.ERROR_REASON_RATE_LIMITED) {
    return TelemetryReason.rateLimited;
  }
  if (const {
    ErrorReason.ERROR_REASON_CLIP_TOO_LARGE,
    ErrorReason.ERROR_REASON_FILE_TOO_LARGE,
    ErrorReason.ERROR_REASON_FILES_QUOTA_EXCEEDED,
  }.contains(e.reason)) {
    return TelemetryReason.tooLarge;
  }
  if (const {
    ErrorReason.ERROR_REASON_STALE_EPOCH,
    ErrorReason.ERROR_REASON_NO_EPOCH,
    ErrorReason.ERROR_REASON_EPOCH_NOT_FOUND,
  }.contains(e.reason)) {
    return TelemetryReason.noKey;
  }
  if (e.isStorageFull) return TelemetryReason.server;
  if (e.isTokenRetryable || e.requiresPassword || e.isDeviceRevoked) {
    return TelemetryReason.auth;
  }
  switch (e.code) {
    case StatusCode.deadlineExceeded:
      return TelemetryReason.timeout;
    case StatusCode.unavailable:
    case StatusCode.cancelled:
      return TelemetryReason.network;
    case StatusCode.unauthenticated:
    case StatusCode.permissionDenied:
      return TelemetryReason.auth;
    case StatusCode.resourceExhausted:
      return TelemetryReason.rateLimited;
    case StatusCode.internal:
    case StatusCode.unimplemented:
    case StatusCode.dataLoss:
      return TelemetryReason.server;
    case StatusCode.unknown:
      return e.reasonName == null ? TelemetryReason.network : TelemetryReason.server;
  }
  return TelemetryReason.other;
}
