import 'dart:async';

import 'package:buffer_core/api.dart';
import 'package:buffer_core/crypto.dart';
import 'package:buffer_core/src/auth/auth_manager.dart';
import 'package:grpc/grpc.dart';
import 'package:test/test.dart';

import '../support/fake/fake_server.dart';
import '../support/harness.dart';

void main() {
  group('client_version (CONTRACT.md §13.5)', () {
    test('SemVer parses and orders', () {
      expect(SemVer.tryParse('1.4.0'), const SemVer(1, 4, 0));
      expect(SemVer.tryParse('v1.4.0+7'), const SemVer(1, 4, 0));
      expect(SemVer.tryParse(' 2.0.1 '), const SemVer(2, 0, 1));
      expect(SemVer.tryParse('1.5.0-beta.1'), const SemVer(1, 5, 0, 'beta.1'));
      for (final bad in ['', 't', '1.4', '01.4.0', '1.4.x', '1.4.0.1']) {
        expect(SemVer.tryParse(bad), isNull, reason: bad);
      }
      expect(const SemVer(1, 4, 0) >= const SemVer(1, 3, 9), isTrue);
      expect(const SemVer(1, 4, 0, 'rc.1') >= const SemVer(1, 4, 0), isFalse);
      expect(const SemVer(1, 4, 0) >= const SemVer(1, 4, 0, 'rc.1'), isTrue);
      expect(const SemVer(1, 4, 0, 'a').compareTo(const SemVer(1, 4, 0, 'b')),
          -1);
      expect(const SemVer(1, 4, 0).compareTo(const SemVer(1, 4, 0)), 0);
      expect(const SemVer(0, 9, 0).compareTo(const SemVer(1, 0, 0)), -1);
      expect(const SemVer(1, 5, 0, 'x').toString(), '1.5.0-x');
      expect(const SemVer(1, 5, 0).hashCode, const SemVer(1, 5, 0).hashCode);
    });

    test('rich content support: >= 1.4.0, empty/unparseable = old', () {
      expect(supportsRichContent('1.4.0'), isTrue);
      expect(supportsRichContent('1.10.2'), isTrue);
      expect(supportsRichContent('1.3.0'), isFalse);
      expect(supportsRichContent('1.4.0-beta'), isFalse);
      expect(supportsRichContent(''), isFalse);
      expect(supportsRichContent('dev'), isFalse);
    });

    test('reported version is at least the core version', () {
      expect(coreClientVersion, '1.4.0');
      expect(reportedClientVersion('1.3.0'), '1.4.0');
      expect(reportedClientVersion('garbage'), '1.4.0');
      expect(reportedClientVersion('1.5.2+9'), '1.5.2+9');
      expect(
          const DeviceDescriptor(
                  displayName: 'x',
                  platform: Platform.PLATFORM_LINUX,
                  clientVersion: '1.0.0')
              .reportedClientVersion,
          '1.4.0');
      expect(reportedVersionFor('2.0.0'), '2.0.0');
    });
  });

  late FakeBufferServer server;
  late TestDevice dev;
  FakeNamespace ns() => server.namespaces['family']!;

  setUp(() async {
    server = FakeBufferServer();
    await server.addNamespace('family', 'pw');
    await server.start();
    dev = TestDevice(server);
  });
  tearDown(() async {
    await dev.close();
    await server.stop();
  });

  group('login on a v1.2 server', () {
    test('registers a signing key with a valid proof; reads v1.2 fields',
        () async {
      ns().options = NamespaceOptions(hideMetadata: true, keyRotationDays: 30);
      final changes = <void>[];
      dev.auth.settingsChanges.listen(changes.add);
      final r = await dev.auth.login('pw');
      expect(r.contractRevision, 2);
      expect(dev.auth.supportsV12, isTrue);
      expect(dev.auth.contractRevision, 2);
      expect(dev.auth.options.hideMetadata, isTrue);
      expect(dev.auth.options.keyRotationDays, 30);
      expect(dev.auth.signingKeyRegistered, isTrue);
      final seed = await dev.secrets.readSigningSeed();
      expect(seed, hasLength(32));
      expect(dev.auth.signingSeed, seed);
      expect(dev.auth.signingPublicKey, await signingPublicKey(seed!));
      final info = ns().devices[dev.auth.deviceId]!.info;
      expect(info.signingPublicKey, dev.auth.signingPublicKey);
      expect(
          await verifySigningKeyProof(
              proofKey: dev.auth.proofKey!,
              namespace: 'family',
              deviceId: dev.auth.deviceId!,
              signingPublicKey: info.signingPublicKey,
              proof: info.signingKeyProof),
          isTrue);
      expect(info.clientVersion, '1.4.0');
      expect(await dev.secrets.readContractRevision(), 2);
      await Future<void>.delayed(Duration.zero);
      expect(changes, isNotEmpty);
    });

    test('re-login keeps the same signing key', () async {
      await dev.auth.login('pw');
      final pub = dev.auth.signingPublicKey;
      await dev.auth.login('pw');
      expect(dev.auth.signingPublicKey, pub);
      expect(ns().devices[dev.auth.deviceId]!.info.signingPublicKey, pub);
    });

    test('restore() reloads revision, options and the signing key', () async {
      ns().options = NamespaceOptions(keyRotationDays: 7);
      await dev.auth.login('pw');
      final again = TestDevice.withStore(server, dev.store, 'Mac');
      await again.auth.restore();
      expect(again.auth.state.status, SessionStatus.active);
      expect(again.auth.contractRevision, 2);
      expect(again.auth.options.keyRotationDays, 7);
      expect(again.auth.signingPublicKey, dev.auth.signingPublicKey);
      await again.close();
    });

    test('restore() tolerates corrupt stored options', () async {
      await dev.auth.login('pw');
      await dev.secrets.writeOptions([0xff, 0xff, 0xff]);
      final again = TestDevice.withStore(server, dev.store, 'Mac');
      await again.auth.restore();
      expect(again.auth.options, NamespaceOptions());
      await again.close();
    });

    test('revocation wipes the signing seed with the identity', () async {
      await dev.auth.login('pw');
      await dev.auth.markRevoked();
      expect(await dev.secrets.readSigningSeed(), isNull);
      expect(dev.auth.signingSeed, isNull);
      expect(dev.auth.signingKeyRegistered, isFalse);
    });

    test('logout with revoke forgets the signing key', () async {
      await dev.auth.login('pw');
      await dev.auth.logout(revokeDevice: true);
      expect(dev.auth.signingSeed, isNull);
      expect(await dev.secrets.readSigningSeed(), isNull);
    });

    test('device-id conflict: a new identity gets a new signing key',
        () async {
      await dev.auth.login('pw');
      final old = dev.auth.signingPublicKey;
      ns().devices[dev.auth.deviceId]!.info.publicKey = List.filled(32, 1);
      await dev.auth.login('pw');
      expect(dev.auth.signingPublicKey, isNot(old));
      expect(ns().devices[dev.auth.deviceId]!.info.signingPublicKey,
          dev.auth.signingPublicKey);
    });

    test('signingKeyMaterial is null without an identity', () async {
      expect(await dev.auth.signingKeyMaterial(), isNull);
    });
  });

  group('older servers', () {
    test('pre-v1.2 server: no signing key, no v1.2 fields', () async {
      server.contractRevision = 0;
      await dev.auth.login('pw');
      expect(dev.auth.supportsV12, isFalse);
      expect(dev.auth.signingKeyRegistered, isFalse);
      expect(dev.auth.signingSeed, isNull);
      expect(ns().devices[dev.auth.deviceId]!.info.signingPublicKey, isEmpty);
    });

    test('probeContractRevision follows server upgrades and downgrades',
        () async {
      server.contractRevision = 0;
      await dev.auth.login('pw');
      final changes = <void>[];
      dev.auth.settingsChanges.listen(changes.add);
      server.contractRevision = 2;
      await dev.auth.probeContractRevision();
      expect(dev.auth.supportsV12, isTrue);
      expect(await dev.secrets.readContractRevision(), 2);
      dev.auth.signingKeyRegistered = true;
      server.contractRevision = 0;
      await dev.auth.probeContractRevision();
      expect(dev.auth.supportsV12, isFalse);
      expect(dev.auth.signingKeyRegistered, isFalse);
      // Unchanged / failing probes keep the value.
      await dev.auth.probeContractRevision();
      server.failNext['GetNamespaceParams'] = [
        const GrpcError.unavailable('down'),
      ];
      await dev.auth.probeContractRevision();
      expect(dev.auth.contractRevision, 0);
      await Future<void>.delayed(Duration.zero);
      expect(changes, hasLength(2));
    });
  });

  group('settings', () {
    test('applySettings replaces and persists only changed values', () async {
      await dev.auth.login('pw');
      final changes = <void>[];
      dev.auth.settingsChanges.listen(changes.add);
      await dev.auth.applySettings();
      await dev.auth.applySettings(limits: dev.auth.limits);
      await Future<void>.delayed(Duration.zero);
      expect(changes, isEmpty);
      final l = dev.auth.limits!.deepCopy()..maxPinned = 3;
      await dev.auth.applySettings(
          limits: l, options: NamespaceOptions(hideMetadata: true));
      expect(dev.auth.limits!.maxPinned, 3);
      expect(dev.auth.options.hideMetadata, isTrue);
      expect(ServerLimits.fromBuffer((await dev.secrets.readLimits())!)
          .maxPinned, 3);
      expect(
          NamespaceOptions.fromBuffer((await dev.secrets.readOptions())!)
              .hideMetadata,
          isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(changes, hasLength(1));
    });

    test('serverNow follows observed server time', () async {
      final t = DateTime.now().toUtc().add(const Duration(hours: 3));
      dev.auth.observeServerTime(t);
      expect(dev.auth.serverNow().difference(t).inSeconds.abs(),
          lessThanOrEqualTo(1));
    });
  });
}

