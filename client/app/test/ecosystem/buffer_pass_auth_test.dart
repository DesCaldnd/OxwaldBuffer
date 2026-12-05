import 'dart:convert';

import 'package:buffer_app/ecosystem/buffer_identity.dart';
import 'package:buffer_app/ecosystem/buffer_account.dart';
import 'package:buffer_app/ecosystem/buffer_pass_auth.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grpc/grpc.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oxwald_auth/testing.dart';

void main() {
  final issuer = Uri.parse('https://identity.example/pass');

  BufferPassAuth makeAuth(MockClient client) {
    final auth = BufferPassAuth(
      issuer: issuer,
      channel: ClientChannel(issuer.host),
      client: client,
      storage: InMemorySecureStorage(),
    );
    addTearDown(auth.close);
    return auth;
  }

  Map<String, Object> grant(String uri) => {
    'device_code': 'device-secret',
    'user_code': 'ABCD-EFGH',
    'verification_uri_complete': uri,
    'expires_in': 900,
    'interval': 5,
  };

  test('native credentials approve the same grant the app polls', () async {
    final seen = <String>[];
    final auth = makeAuth(
      MockClient((request) async {
        expect(request.url.origin, issuer.origin);
        expect(request.followRedirects, isFalse);
        seen.add(request.url.path);
        return switch (request.url.path) {
          '/pass/device/authorize' => http.Response(
            jsonEncode(
              grant('https://identity.example/pass/device?user_code=ABCD-EFGH'),
            ),
            200,
          ),
          '/pass/api/v1/auth/device/password' => () {
            final body = jsonDecode(request.body) as Map<String, Object?>;
            expect(body['client_id'], bufferAppId);
            expect(body['device_code'], 'device-secret');
            expect(body['totp_code'], '123456');
            return http.Response('{"approved":true}', 200);
          }(),
          '/pass/token' => () {
            expect(request.bodyFields['device_code'], 'device-secret');
            return http.Response('{"access_token":"access"}', 200);
          }(),
          _ => throw StateError('Unexpected endpoint'),
        };
      }),
    );

    final challenge = await auth.authorizeDevice();
    expect(challenge.url.queryParameters['user_code'], challenge.userCode);
    expect(challenge.url.toString(), isNot(contains(challenge.code)));
    final nativeUri = await nativeQrLink(challenge);
    expect(nativeUri.toString(), isNot(contains(challenge.code)));
    expect(nativeUri.queryParameters['proof'], matches(r'^[0-9a-f]{64}$'));
    await auth.approveDeviceWithPassword(
      challenge,
      identifier: 'sample',
      password: 'synthetic-password',
      totp: '123456',
    );
    expect(auth.accessToken(await auth.poll(challenge.code)), 'access');
    expect(seen, [
      '/pass/device/authorize',
      '/pass/api/v1/auth/device/password',
      '/pass/token',
    ]);
  });

  test('rejects a device grant sent to a different authority', () async {
    final auth = makeAuth(
      MockClient(
        (_) async => http.Response(
          jsonEncode(
            grant('https://example.net/pass/device?user_code=ABCD-EFGH'),
          ),
          200,
        ),
      ),
    );
    await expectLater(
      auth.authorizeDevice(),
      throwsA(
        isA<PassAuthFailure>().having(
          (e) => e.code,
          'code',
          'invalid_device_uri',
        ),
      ),
    );
  });

  test('binding signs the exact app, session, and device transcript', () async {
    final algorithm = Ed25519();
    final pair = await algorithm.newKeyPair();
    final public = await pair.extractPublicKey();
    final auth = makeAuth(
      MockClient((request) async {
        expect(request.url.path, '/pass/api/v1/auth/device/bind');
        expect(request.headers['authorization'], 'Bearer access');
        final body = jsonDecode(request.body) as Map<String, Object?>;
        expect(body['device_id'], 'device');
        final encoded = body['signature']! as String;
        final signature = Signature(
          base64Url.decode(base64Url.normalize(encoded)),
          publicKey: public,
        );
        expect(
          await algorithm.verify(
            utf8.encode(
              'oxwald-device-binding-v1\nsession\noxwald.buffer\ndevice',
            ),
            signature: signature,
          ),
          isTrue,
        );
        return http.Response('', 204);
      }),
    );
    await auth.bindDevice('access', 'session', 'device', pair);
  });
}
