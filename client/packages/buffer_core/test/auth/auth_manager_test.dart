import 'dart:async';

import 'package:buffer_core/api.dart';
import 'package:buffer_core/src/api/errors.dart';
import 'package:buffer_core/src/auth/auth_manager.dart';
import 'package:buffer_core/src/crypto/password.dart';
import 'package:buffer_core/src/storage/namespace_secrets.dart';
import 'package:grpc/grpc.dart';
import 'package:test/test.dart';

import '../support/fake/fake_server.dart';
import '../support/harness.dart';

void main() {
  late FakeBufferServer server;
  late TestDevice dev;

  setUp(() async {
    server = FakeBufferServer();
    await server.addNamespace('family', 'correct horse');
    await server.start();
    dev = TestDevice(server);
  });
  tearDown(() async {
    await dev.close();
    await server.stop();
  });

  group('login', () {
    test('derives, registers identity, stores secrets, reports phases', () async {
      final phases = <LoginPhase>[];
      final states = <SessionStatus>[];
      dev.auth.states.listen((s) => states.add(s.status));
      final r = await dev.auth.login('correct horse', onPhase: phases.add);
      expect(phases, [LoginPhase.derivingKey, LoginPhase.loggingIn]);
      expect(r.currentEpoch, 0);
      expect(dev.auth.state.status, SessionStatus.active);
      expect(dev.auth.identity, isNotNull);
      expect(dev.auth.deviceId, dev.auth.identity!.deviceId);
      expect(await dev.secrets.readProofKey(), hasLength(32));
      expect(await dev.secrets.readRefreshToken(), isNotNull);
      expect(dev.auth.limits!.historySize, 20);
      final d = server.namespaces['family']!.devices[dev.auth.deviceId]!;
      expect(d.info.displayName, 'Mac');
      expect(d.info.deviceProof, hasLength(32));
      await Future<void>.delayed(Duration.zero);
      expect(states, contains(SessionStatus.active));
    });

    test('wrong password → INVALID_CREDENTIALS, state unchanged', () async {
      await expectLater(
          dev.auth.login('nope'),
          throwsA(isA<BufferApiException>().having((e) => e.reason, 'reason',
              ErrorReason.ERROR_REASON_INVALID_CREDENTIALS)));
      expect(dev.auth.state.status, SessionStatus.signedOut);
    });

    test('re-login keeps device identity', () async {
      await dev.auth.login('correct horse');
      final id = dev.auth.deviceId;
      await dev.auth.login('correct horse', displayName: 'Renamed');
      expect(dev.auth.deviceId, id);
      expect(server.namespaces['family']!.devices[id]!.info.displayName, 'Renamed');
    });

    test('device id conflict → new identity and retry', () async {
      await dev.auth.login('correct horse');
      final id = dev.auth.deviceId!;
      server.namespaces['family']!.devices[id]!.info.publicKey = List.filled(32, 9);
      await dev.auth.login('correct horse');
      expect(dev.auth.deviceId, isNot(id));
    });

    test('revoked device → wipes and logs in with fresh identity', () async {
      await dev.auth.login('correct horse');
      final id = dev.auth.deviceId!;
      server.namespaces['family']!.devices[id]!.info.revoked = true;
      await dev.auth.login('correct horse');
      expect(dev.auth.deviceId, isNot(id));
    });

    test('rejects unsupported protocol and params', () async {
      server.namespaces['family'];
      final ns = server.namespaces['family']!;
      server.namespaces['bad'] = FakeNamespace('bad', ns.salt,
          const Argon2idParams(memoryKib: 4, iterations: 1, parallelism: 1),
          ns.verifier, ns.pwv);
      final bad = TestDevice(server, namespace: 'bad', name: 'x');
      await expectLater(bad.auth.login('correct horse'),
          throwsA(isA<UnsupportedParamsException>()));
      await bad.close();
    });

    test('production floor rejects weak server params before the password '
        'is used', () async {
      // The audit PoC: m=8 KiB, t=1 was accepted.
      await server.addNamespace('weak', 'pw',
          params: const Argon2idParams(
              memoryKib: 8, iterations: 1, parallelism: 1));
      final auth = AuthManager(
        namespace: 'weak',
        channel: dev.channel,
        secrets: NamespaceSecrets(dev.store, 'weak'),
        hasher: const DartArgon2idHasher(),
        device: dev.auth.device,
      );
      expect(auth.minParams, Argon2idParams.serverFloor);
      await expectLater(
          auth.login('pw'),
          throwsA(isA<WeakParamsException>()
              .having((e) => e.params.memoryKib, 'm', 8)
              .having((e) => e.floor, 'floor', Argon2idParams.serverFloor)));
      await expectLater(auth.fetchParams(), throwsA(isA<WeakParamsException>()));
      expect(server.calls, isNot(contains('Login')));
      expect(auth.state.status, SessionStatus.signedOut);
      await auth.dispose();
    });

    test('floor: OWASP minimum accepted, anything weaker rejected', () {
      Argon2idParams.serverFloor.validateServerParams();
      const Argon2idParams(memoryKib: 65536, iterations: 3, parallelism: 1)
          .validateServerParams();
      for (final p in const [
        Argon2idParams(memoryKib: 19455, iterations: 2, parallelism: 1),
        Argon2idParams(memoryKib: 1 << 20, iterations: 1, parallelism: 1),
      ]) {
        expect(() => p.validateServerParams(),
            throwsA(isA<WeakParamsException>()), reason: '$p');
      }
      // The generic range (test vectors) is unchanged.
      const Argon2idParams(memoryKib: 256, iterations: 1, parallelism: 1)
          .validate();
    });

    test('salt/params are pinned at login; a change needs consent', () async {
      await dev.auth.login('correct horse');
      final pinned = await dev.secrets.readLoginParams();
      expect(pinned!.salt, server.namespaces['family']!.salt);
      expect(pinned.memoryKib, testArgon.memoryKib);

      // Same salt/params: plain re-login works.
      await dev.auth.login('correct horse');

      // Server now serves another salt (password rewritten on the server,
      // or an attacker): refused before deriving / sending anything.
      final old = server.namespaces['family']!;
      final fresh = await server.addNamespace('family', 'correct horse');
      fresh.devices.addAll(old.devices);
      server.calls.clear();
      await expectLater(
          dev.auth.login('correct horse'),
          throwsA(isA<NamespaceParamsChangedException>()
              .having((e) => e.saltOnly, 'saltOnly', isTrue)));
      expect(server.calls, isNot(contains('Login')));

      // Weaker params (still above the test floor) are also a change.
      server.namespaces['family'] = FakeNamespace('family', old.salt,
          const Argon2idParams(memoryKib: 32, iterations: 1, parallelism: 1),
          old.verifier, old.pwv);
      await expectLater(
          dev.auth.login('correct horse'),
          throwsA(isA<NamespaceParamsChangedException>()
              .having((e) => e.saltOnly, 'saltOnly', isFalse)
              .having((e) => e.current.memoryKib, 'm', 32)));

      // The user confirmed the password change.
      server.namespaces['family'] = fresh;
      await dev.auth.login('correct horse', acceptParamsChange: true);
      expect((await dev.secrets.readLoginParams())!.salt, fresh.salt);
      await dev.auth.login('correct horse');
    });

    test('pinned params survive a device revocation wipe', () async {
      await dev.auth.login('correct horse');
      await dev.secrets.wipeDeviceState();
      expect(await dev.secrets.readLoginParams(), isNotNull);
      await dev.secrets.wipe();
      expect(await dev.secrets.readLoginParams(), isNull);
    });

    test('fetchParams validates protocol version', () async {
      final p = await dev.auth.fetchParams();
      expect(p.protocolVersion, 1);
      expect(UnsupportedProtocolException(2).toString(), contains('2'));
    });

    test('rate limit error propagates with retry-after', () async {
      server.failNext['Login'] = [
        apiError(StatusCode.resourceExhausted, ErrorReason.ERROR_REASON_RATE_LIMITED,
            {'retry_after_seconds': '42'})
      ];
      await expectLater(
          dev.auth.login('correct horse'),
          throwsA(isA<BufferApiException>()
              .having((e) => e.retryAfterSeconds, 'retry', 42)));
    });
  });

  group('tokens', () {
    setUp(() => dev.auth.login('correct horse'));

    test('accessToken returns cached token', () async {
      final a = await dev.auth.accessToken();
      expect(await dev.auth.accessToken(), a);
      expect(server.calls.where((c) => c == 'Refresh'), isEmpty);
    });

    test('refresh is singleflight', () async {
      final futures = [for (var i = 0; i < 5; i++) dev.auth.refresh()];
      await Future.wait(futures);
      expect(server.calls.where((c) => c == 'Refresh'), hasLength(1));
    });

    test('authorized call refreshes once on TOKEN_EXPIRED and retries', () async {
      server.expireAccessTokens();
      final keys = KeyServiceClient(dev.channel, interceptors: [dev.auth.interceptor]);
      final r = await dev.auth.call(() => keys.listDevices(ListDevicesRequest()));
      expect(r.devices, hasLength(1));
      expect(server.calls.where((c) => c == 'Refresh'), hasLength(1));
    });

    test('expired local token triggers refresh before the call', () async {
      dev.auth.debugExpireAccessToken();
      await dev.auth.accessToken();
      expect(server.calls.where((c) => c == 'Refresh'), hasLength(1));
    });

    test('refresh token reuse → needs password', () async {
      final old = (await dev.secrets.readRefreshToken())!.token;
      await dev.auth.refresh();
      server.refresh[old]!.used = true;
      await dev.secrets.writeRefreshToken(StoredRefreshToken(old, null));
      await expectLater(dev.auth.refresh(), throwsA(isA<SessionEndedException>()));
      expect(dev.auth.state.status, SessionStatus.needsPassword);
      expect(dev.auth.state.reason, SessionEndReason.refreshReused);
      expect(await dev.secrets.readRefreshToken(), isNull);
      await expectLater(dev.auth.accessToken(), throwsA(isA<SessionEndedException>()));
    });

    test('password changed → call fails and session ends', () async {
      await server.changePassword('family', 'new');
      dev.auth.debugExpireAccessToken();
      final keys = KeyServiceClient(dev.channel, interceptors: [dev.auth.interceptor]);
      await expectLater(dev.auth.call(() => keys.listDevices(ListDevicesRequest())),
          throwsA(isA<BufferApiException>()));
      expect(dev.auth.state.status, SessionStatus.needsPassword);
      expect(dev.auth.state.reason, SessionEndReason.passwordChanged);
    });

    test('device revoked on call → wipes device state', () async {
      server.namespaces['family']!.devices[dev.auth.deviceId]!.info.revoked = true;
      final keys = KeyServiceClient(dev.channel, interceptors: [dev.auth.interceptor]);
      await expectLater(dev.auth.call(() => keys.listDevices(ListDevicesRequest())),
          throwsA(isA<BufferApiException>()));
      expect(dev.auth.state.status, SessionStatus.revoked);
      expect(await dev.secrets.readIdentity(), isNull);
    });

    test('transient refresh failure keeps the session', () async {
      server.failNext['Refresh'] = [const GrpcError.unavailable('down')];
      await expectLater(dev.auth.refresh(), throwsA(isA<BufferApiException>()));
      expect(dev.auth.state.status, SessionStatus.active);
    });

    test('session invalidated event maps reasons', () async {
      await dev.auth.handleSessionInvalidated(
          SessionInvalidatedReason.SESSION_INVALIDATED_REASON_SUPERSEDED);
      expect(dev.auth.state.reason, SessionEndReason.superseded);
      for (final (r, want) in [
        (SessionInvalidatedReason.SESSION_INVALIDATED_REASON_PASSWORD_CHANGED,
            SessionEndReason.passwordChanged),
        (SessionInvalidatedReason.SESSION_INVALIDATED_REASON_REFRESH_TOKEN_REUSED,
            SessionEndReason.refreshReused),
        (SessionInvalidatedReason.SESSION_INVALIDATED_REASON_NAMESPACE_REMOVED,
            SessionEndReason.namespaceRemoved),
        (SessionInvalidatedReason.SESSION_INVALIDATED_REASON_LOGGED_OUT,
            SessionEndReason.loggedOut),
        (SessionInvalidatedReason.SESSION_INVALIDATED_REASON_UNSPECIFIED,
            SessionEndReason.sessionRevoked),
      ]) {
        await dev.auth.handleSessionInvalidated(r);
        expect(dev.auth.state.reason, want);
      }
    });
  });

  group('restore and logout', () {
    test('restore picks up stored session', () async {
      await dev.auth.login('correct horse');
      final again = TestDevice.withStore(server, dev.store, 'Mac');
      await again.auth.restore();
      expect(again.auth.state.status, SessionStatus.active);
      expect(again.auth.deviceId, dev.auth.deviceId);
      expect(await again.auth.accessToken(), isNotEmpty);
      await again.close();
    });

    test('restore without refresh token but with identity → needsPassword', () async {
      await dev.auth.login('correct horse');
      await dev.secrets.deleteRefreshToken();
      final again = TestDevice.withStore(server, dev.store, 'Mac');
      await again.auth.restore();
      expect(again.auth.state.status, SessionStatus.needsPassword);
      await again.close();
    });

    test('restore of nothing → signedOut', () async {
      await dev.auth.restore();
      expect(dev.auth.state.status, SessionStatus.signedOut);
    });

    test('logout keeps identity; logout(revoke) wipes', () async {
      await dev.auth.login('correct horse');
      await dev.auth.logout();
      expect(dev.auth.state.status, SessionStatus.needsPassword);
      expect(await dev.secrets.readIdentity(), isNotNull);
      await dev.auth.login('correct horse');
      final id = dev.auth.deviceId!;
      await dev.auth.logout(revokeDevice: true);
      expect(dev.auth.state.status, SessionStatus.signedOut);
      expect(await dev.secrets.readProofKey(), isNull);
      expect(server.namespaces['family']!.devices[id]!.info.revoked, isTrue);
    });

    test('logout tolerates server errors', () async {
      await dev.auth.login('correct horse');
      server.failNext['Logout'] = [const GrpcError.unavailable()];
      await dev.auth.logout();
      expect(dev.auth.state.status, SessionStatus.needsPassword);
      await dev.auth.dispose();
    });
  });
}
