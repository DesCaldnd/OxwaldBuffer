import 'dart:convert';

import 'package:buffer_app/ecosystem/buffer_account.dart';
import 'package:buffer_app/ecosystem/buffer_pass_auth.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grpc/grpc.dart';
import 'package:oxwald_auth/oxwald_auth.dart';
import 'package:oxwald_proto/oxwald_proto.dart' as proto;

import '../support/fakes.dart';

const _userId = 'cddb6f48-dd1e-4e31-b476-51b0ba97ca38';
const _deviceId = '6eed38bd-668b-4228-9d6a-6ad3ed9ad1af';
const _sessionId = '38055228-eea9-49d5-8eba-f2e139e12d3a';

void main() {
  test('only a new sign-in replaces both revoked device keys', () async {
    final storage = InMemorySecureStorage();
    await storage.write('account', '{"refresh_token":"saved"}');
    final auth = _RevokedDeviceAuth(storage: storage);
    final account = BufferAccount(
      client: FakeBufferClient(),
      platform: _ApprovedLogin(),
      storage: storage,
      deviceName: 'Test device',
      devicePlatform: proto.DevicePlatform.DEVICE_PLATFORM_WINDOWS,
      transport: auth,
    );
    addTearDown(account.dispose);

    await account.restore();
    expect(account.error, 'device_revoked');
    final (oldSigning, oldExchange) = auth.attempts.single;
    expect(auth.boundSigningKey, isNull);

    await account.signInInstalled();
    expect(auth.attempts, hasLength(3));
    expect(auth.attempts[1], (oldSigning, oldExchange));
    final (newSigning, newExchange) = auth.attempts.last;
    expect(newSigning, isNot(oldSigning));
    expect(newExchange, isNot(oldExchange));
    expect(auth.boundSigningKey, newSigning);
  });
}

class _ApprovedLogin implements PassLoginPlatform {
  @override
  String get brokerRedirect => 'http://127.0.0.1/callback';

  @override
  Future<String> approveInstalled(PkceChallenge pkce) async => 'approved';

  @override
  bool get browserPasskey => false;

  @override
  Future<void> openPasskeyApproval(Uri uri) => throw UnimplementedError();

  @override
  Future<Map<String, dynamic>> assertPasskey(Map<String, dynamic> options) =>
      throw UnimplementedError();
}

class _RevokedDeviceAuth extends BufferPassAuth {
  _RevokedDeviceAuth({required super.storage})
    : super(
        issuer: Uri.parse('https://pass.example.test/pass'),
        channel: ClientChannel('pass.example.test'),
      );

  final attempts = <(String, String)>[];
  String? boundSigningKey;

  @override
  Future<Map<String, dynamic>> refresh(String refreshToken) async => {
    'access_token': 'access',
    'refresh_token': 'refresh',
    'expires_in': 300,
  };

  @override
  Future<Map<String, dynamic>> exchange(
    String code,
    String verifier,
    String redirectUri,
  ) => refresh('exchange');

  @override
  Future<Map<String, dynamic>> verifiedClaims(
    String jwt, {
    required bool online,
  }) async => {'sub': _userId, 'sid': _sessionId};

  @override
  Future<String> getOrRegisterDevice(
    String token,
    String userId,
    List<int> publicKey, {
    required List<int> exchangeKey,
    required String deviceName,
    required proto.DevicePlatform platform,
  }) async {
    final signing = base64Encode(publicKey);
    attempts.add((signing, base64Encode(exchangeKey)));
    if (signing == attempts.first.$1) {
      throw const PassAuthFailure('device_revoked');
    }
    return _deviceId;
  }

  @override
  Future<void> bindDevice(
    String accessToken,
    String sessionId,
    String deviceId,
    SimpleKeyPair signingKey,
  ) async {
    expect(deviceId, _deviceId);
    boundSigningKey = base64Encode((await signingKey.extractPublicKey()).bytes);
    throw const PassAuthFailure('stop_after_binding');
  }
}
