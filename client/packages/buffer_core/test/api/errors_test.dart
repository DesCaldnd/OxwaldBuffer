import 'package:buffer_core/api.dart';
import 'package:buffer_core/src/api/errors.dart';
import 'package:grpc/grpc.dart';
import 'package:test/test.dart';

// ignore: implementation_imports
import 'package:grpc/src/generated/google/rpc/error_details.pb.dart';

GrpcError apiErrorNamed(int code, String reason) => GrpcError.custom(
    code, reason, [ErrorInfo(reason: reason, domain: 'buffer.v1')]);

void main() {
  BufferApiException ex(int code, [ErrorReason? r, Map<String, String>? md]) =>
      BufferApiException(code, r, metadata: md ?? const {});

  test('classification', () {
    expect(ex(16, ErrorReason.ERROR_REASON_TOKEN_EXPIRED).isTokenRetryable, isTrue);
    expect(ex(16, ErrorReason.ERROR_REASON_TOKEN_INVALID).isTokenRetryable, isTrue);
    expect(ex(16, ErrorReason.ERROR_REASON_PASSWORD_CHANGED).requiresPassword, isTrue);
    expect(ex(16, ErrorReason.ERROR_REASON_REFRESH_TOKEN_REUSED).requiresPassword, isTrue);
    expect(ex(7, ErrorReason.ERROR_REASON_DEVICE_REVOKED).isDeviceRevoked, isTrue);
    expect(ex(StatusCode.unavailable).isTransient, isTrue);
    expect(ex(StatusCode.unknown).isTransient, isTrue);
    expect(ex(StatusCode.internal, ErrorReason.ERROR_REASON_INTERNAL).isTransient, isFalse);
    expect(ex(9, ErrorReason.ERROR_REASON_STALE_EPOCH, {'current_epoch': '4'}).currentEpoch, 4);
    expect(ex(8, null, {'max_bytes': '10'}).maxBytes, 10);
    expect(ex(8).retryAfterSeconds, isNull);
    expect(ex(8, ErrorReason.ERROR_REASON_CLIP_TOO_LARGE).has(ErrorReason.ERROR_REASON_CLIP_TOO_LARGE), isTrue);
  });

  test('reasons newer than the enum keep their name; STORAGE_FULL', () {
    final e = BufferApiException.fromGrpc(apiErrorNamed(
        StatusCode.resourceExhausted, 'ERROR_REASON_STORAGE_FULL'));
    expect(e.reasonName, 'ERROR_REASON_STORAGE_FULL');
    expect(e.isStorageFull, isTrue);
    expect(e.isTransient, isFalse);
    final u = BufferApiException.fromGrpc(
        apiErrorNamed(StatusCode.unavailable, 'ERROR_REASON_STORAGE_FULL'));
    expect(u.isTransient, isFalse, reason: 'never retried in a loop');
    final unknown = BufferApiException.fromGrpc(
        apiErrorNamed(StatusCode.unknown, 'ERROR_REASON_SOMETHING_NEW'));
    expect(unknown.isTransient, isFalse);
    expect(unknown.isStorageFull, isFalse);
    expect(ex(8, ErrorReason.ERROR_REASON_FILE_TOO_LARGE).reasonName,
        'ERROR_REASON_FILE_TOO_LARGE');
  });

  test('fromGrpc without details has null reason', () {
    final e = BufferApiException.fromGrpc(const GrpcError.unavailable('x'));
    expect(e.reason, isNull);
    expect(e.code, StatusCode.unavailable);
    expect(e.message, 'x');
  });

  test('guardGrpc passes values and maps errors', () async {
    expect(await guardGrpc(() async => 1), 1);
    await expectLater(guardGrpc<void>(() async => throw const GrpcError.internal()),
        throwsA(isA<BufferApiException>()));
  });
}
