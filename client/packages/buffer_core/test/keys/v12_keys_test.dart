import 'dart:math';

import 'package:buffer_core/api.dart';
import 'package:buffer_core/crypto.dart';
import 'package:buffer_core/src/api/errors.dart';
import 'package:buffer_core/src/keys/key_manager.dart';
import 'package:test/test.dart';

import '../support/fake/fake_server.dart';
import '../support/harness.dart';

/// Records requested delays and returns a fixed "random" value.
class _FixedRandom implements Random {
  _FixedRandom(this.value);
  final int value;
  final bounds = <int>[];
  @override
  int nextInt(int max) {
    bounds.add(max);
    return value < max ? value : max - 1;
  }

  @override
  bool nextBool() => false;
  @override
  double nextDouble() => 0;
}

void main() {
  late FakeBufferServer server;
  late TestDevice a;
  late TestDevice b;
  FakeNamespace ns() => server.namespaces['family']!;

  setUp(() async {
    server = FakeBufferServer();
    await server.addNamespace('family', 'pw');
    await server.start();
    a = TestDevice(server, name: 'A');
    b = TestDevice(server, name: 'B');
  });
  tearDown(() async {
    await a.close();
    await b.close();
    await server.stop();
  });

  Future<void> both() async {
    await a.loginAndKeys();
    await b.loginAndKeys();
    await a.keys.sweep();
    await b.keys.syncEnvelopes();
  }

  DeviceView viewOf(TestDevice who, TestDevice of) =>
      who.keys.devices.firstWhere((d) => d.info.deviceId == of.auth.deviceId);

  group('device signing status (spec §15.1)', () {
    test('other device verified, self verified', () async {
      await both();
      await b.keys.refreshDevices();
      expect(viewOf(b, a).signing, DeviceSigningStatus.verified);
      expect(viewOf(b, b).signing, DeviceSigningStatus.verified);
    });

    test('bad proof → invalid; needs_relogin → unverifiable; none', () async {
      await both();
      final ai = ns().devices[a.auth.deviceId]!.info;
      ai.signingKeyProof = List.filled(32, 9);
      await b.keys.refreshDevices();
      expect(viewOf(b, a).signing, DeviceSigningStatus.invalid);
      ai.needsRelogin = true;
      await b.keys.refreshDevices();
      expect(viewOf(b, a).signing, DeviceSigningStatus.unverifiable);
      ai
        ..needsRelogin = false
        ..clearSigningPublicKey()
        ..clearSigningKeyProof();
      await b.keys.refreshDevices();
      expect(viewOf(b, a).signing, DeviceSigningStatus.none);
    });

    test('own device listed with a foreign key → invalid', () async {
      await both();
      ns().devices[a.auth.deviceId]!.info.signingPublicKey =
          List.filled(32, 3);
      await a.keys.refreshDevices();
      expect(viewOf(a, a).signing, DeviceSigningStatus.invalid);
    });

    test('withInfo keeps the signing status', () async {
      await both();
      await b.keys.refreshDevices();
      final v = viewOf(b, a);
      expect(v.withInfo(v.info).signing, DeviceSigningStatus.verified);
    });
  });

  group('RegisterSigningKey for devices registered before v1.2', () {
    test('called once after the server upgrade', () async {
      server.contractRevision = 0;
      await a.loginAndKeys();
      expect(ns().devices[a.auth.deviceId]!.info.signingPublicKey, isEmpty);
      server.contractRevision = 2;
      await a.auth.probeContractRevision();
      await a.keys.sweep();
      expect(server.calls.where((c) => c == 'RegisterSigningKey'), hasLength(1));
      expect(a.auth.signingKeyRegistered, isTrue);
      final info = ns().devices[a.auth.deviceId]!.info;
      expect(info.signingPublicKey, a.auth.signingPublicKey);
      expect(
          await verifySigningKeyProof(
              proofKey: a.auth.proofKey!,
              namespace: 'family',
              deviceId: a.auth.deviceId!,
              signingPublicKey: info.signingPublicKey,
              proof: info.signingKeyProof),
          isTrue);
      expect(ns().log.where((e) => e.hasDeviceUpdated()), isNotEmpty);
      await a.keys.sweep();
      expect(server.calls.where((c) => c == 'RegisterSigningKey'), hasLength(1));
    });

    test('not called when the key was sent at login', () async {
      await a.loginAndKeys();
      await a.keys.sweep();
      expect(server.calls, isNot(contains('RegisterSigningKey')));
      expect(a.auth.signingKeyRegistered, isTrue);
    });

    test('permanent error: gives up for the session; transient: retries',
        () async {
      server.contractRevision = 0;
      await a.loginAndKeys();
      server.contractRevision = 2;
      await a.auth.probeContractRevision();
      server.failNext['RegisterSigningKey'] = [
        apiError(14, ErrorReason.ERROR_REASON_UNSPECIFIED),
      ];
      await a.keys.sweep();
      expect(a.auth.signingKeyRegistered, isFalse);
      await a.keys.sweep(); // transient → retried
      expect(a.auth.signingKeyRegistered, isTrue);

      // A fresh session where the server refuses: no retry loop.
      final c = TestDevice(server, name: 'C');
      server.contractRevision = 0;
      await c.loginAndKeys();
      server.contractRevision = 2;
      await c.auth.probeContractRevision();
      server.failNext['RegisterSigningKey'] = [
        apiError(3, ErrorReason.ERROR_REASON_INVALID_KEY_MATERIAL),
      ];
      await c.keys.sweep();
      await c.keys.sweep();
      expect(
          server.calls.where((x) => x == 'RegisterSigningKey'), hasLength(3));
      expect(c.auth.signingKeyRegistered, isFalse);
      await c.close();
    });
  });

  group('verifyContent', () {
    test('verified, invalid, unverified and refresh of stale info', () async {
      await both();
      final msg = [1, 2, 3];
      final sig = await ed25519Sign(a.auth.signingSeed!, msg);
      expect(
          await b.keys.verifyContent(
              signature: sig, message: msg, senderDeviceId: a.auth.deviceId!),
          SignatureStatus.verified);
      // Unsigned content of a device with a verified signing key is
      // suspicious (stripped trailer) ...
      expect(
          await b.keys.verifyContent(
              signature: null, message: msg, senderDeviceId: a.auth.deviceId!),
          SignatureStatus.missing);
      expect(
          await b.keys.verifyContent(
              signature: null,
              message: msg,
              senderDeviceId: a.auth.deviceId!,
              createdAt: DateTime.now()),
          SignatureStatus.missing);
      // ... unless it predates the key (sent before the upgrade to 1.4).
      expect(
          await b.keys.verifyContent(
              signature: null,
              message: msg,
              senderDeviceId: a.auth.deviceId!,
              createdAt: DateTime.now().subtract(const Duration(days: 1))),
          SignatureStatus.unverified);
      expect(
          await b.keys.verifyContent(
              signature: null, message: msg, senderDeviceId: 'unknown'),
          SignatureStatus.unverified);
      expect(
          await b.keys.verifyContent(
              signature: sig.sublist(1),
              message: msg,
              senderDeviceId: a.auth.deviceId!),
          SignatureStatus.invalid);
      expect(
          await b.keys.verifyContent(
              signature: sig, message: [9], senderDeviceId: a.auth.deviceId!),
          SignatureStatus.invalid);
      expect(
          await b.keys.verifyContent(
              signature: sig, message: msg, senderDeviceId: 'unknown'),
          SignatureStatus.unverified);
      // A re-keyed sender: the cached DeviceInfo is stale, refresh fixes it.
      final seed2 = generateSigningSeed();
      final pub2 = await signingPublicKey(seed2);
      ns().devices[a.auth.deviceId]!.info
        ..signingPublicKey = pub2
        ..signingKeyProof = await computeSigningKeyProof(
            proofKey: a.auth.proofKey!,
            namespace: 'family',
            deviceId: a.auth.deviceId!,
            signingPublicKey: pub2);
      expect(
          await b.keys.verifyContent(
              signature: await ed25519Sign(seed2, msg),
              message: msg,
              senderDeviceId: a.auth.deviceId!),
          SignatureStatus.verified);
    });

    test('revoked sender: valid signature is flagged revokedSender', () async {
      await both();
      final msg = [4, 5];
      final sig = await ed25519Sign(a.auth.signingSeed!, msg);
      final c = TestDevice(server, name: 'C');
      await c.loginAndKeys();
      expect(
          await c.keys.verifyContent(
              signature: sig, message: msg, senderDeviceId: a.auth.deviceId!),
          SignatureStatus.verified);
      await b.keys.revokeDevice(a.auth.deviceId!);
      // c missed the DeviceRevoked event; the next device listing (Welcome
      // sweep) no longer lists a → revoked (spec §15.4).
      await c.keys.refreshDevices();
      final status = await c.keys.verifyContent(
          signature: sig, message: msg, senderDeviceId: a.auth.deviceId!);
      expect(status, SignatureStatus.revokedSender);
      expect(status.untrusted, isTrue);
      final known = await c.keys.deviceInfo(a.auth.deviceId!, refresh: true);
      expect(known!.revoked, isTrue);
      // A device that never saw a (fresh cache via include_revoked).
      final d = TestDevice(server, name: 'D');
      await d.loginAndKeys();
      expect(
          await d.keys.verifyContent(
              signature: sig, message: msg, senderDeviceId: a.auth.deviceId!),
          SignatureStatus.revokedSender);
      await d.close();
      await c.close();
    });

    test('deviceInfo returns the cached value when listing fails', () async {
      await both();
      await b.keys.refreshDevices();
      server.failNext['ListDevices'] = [
        apiError(14, ErrorReason.ERROR_REASON_UNSPECIFIED),
      ];
      final d = await b.keys.deviceInfo(a.auth.deviceId!, refresh: true);
      expect(d?.deviceId, a.auth.deviceId);
    });
  });

  group('min_live_epoch and ListEpochs (CONTRACT.md §13.6)', () {
    test('ListEpochs returns every epoch and applies min_live_epoch',
        () async {
      await a.loginAndKeys();
      await a.keys.rotate(EpochReason.EPOCH_REASON_MANUAL);
      final r = await a.keys.listEpochs();
      expect([for (final e in r.epochs) e.epoch], [1, 2]);
      expect(r.currentEpoch, 2);
      expect(r.minLiveEpoch, 2);
      expect(a.keys.minLiveEpoch, 2);
      expect(a.keys.epochInfo?.epoch, 2);
      expect(a.keys.keyFor(1), isNull);
      expect((await a.secrets.readEpochKeys()).keys, [2]);
      expect(await a.secrets.readMinLiveEpoch(), 2);
    });

    test('onMinLiveEpoch never decreases and keeps the current key',
        () async {
      await a.loginAndKeys();
      await a.keys.rotate(EpochReason.EPOCH_REASON_MANUAL);
      await a.keys.onMinLiveEpoch(1);
      expect(a.keys.keyFor(1), isNotNull);
      await a.keys.onMinLiveEpoch(5); // bogus: beyond current → bounded
      expect(a.keys.currentKey, isNotNull);
      expect(a.keys.keyFor(1), isNull);
      expect(a.keys.minLiveEpoch, 2);
      await a.keys.onMinLiveEpoch(1);
      expect(a.keys.minLiveEpoch, 2);
    });

    test('a bogus min_live_epoch does not block future envelopes', () async {
      await both();
      await b.keys.onMinLiveEpoch(0xFFFFFFFF);
      expect(b.keys.minLiveEpoch, 1);
      expect(await b.secrets.readMinLiveEpoch(), 1);
      await a.keys.rotate(EpochReason.EPOCH_REASON_MANUAL);
      await b.keys.syncEnvelopes();
      expect(b.keys.keyFor(2), isNotNull);
      // A value persisted by an older build is bounded at load.
      await b.secrets.writeMinLiveEpoch(0xFFFFFFFF);
      await b.keys.load();
      expect(b.keys.minLiveEpoch, 2);
    });

    test('old epochs below min_live_epoch are neither served nor accepted',
        () async {
      await a.loginAndKeys();
      await a.keys.rotate(EpochReason.EPOCH_REASON_MANUAL);
      await b.loginAndKeys();
      await a.keys.onMinLiveEpoch(1);
      a.keys.liveEpochs = () => {1};
      // Server says min_live = 2 → epoch 1 not served any more.
      await a.keys.refreshDevices();
      expect(a.keys.minLiveEpoch, 2);
      expect(await a.keys.serve(ns().devices[b.auth.deviceId]!.info), 1);
      expect(
          ns()
              .envelopes
              .where((e) => e.recipientDeviceId == b.auth.deviceId)
              .map((e) => e.epoch),
          [2]);
      // RequestKey for a collected epoch: EPOCH_NOT_FOUND.
      await expectLater(b.keys.requestKey(epoch: 1),
          throwsA(isA<BufferApiException>()));
    });

    test('min_live_epoch from Welcome is applied', () async {
      await a.loginAndKeys();
      await a.keys.rotate(EpochReason.EPOCH_REASON_MANUAL);
      await a.keys.onWelcome(Welcome(currentEpoch: 2, minLiveEpoch: 2));
      expect(a.keys.keyFor(1), isNull);
    });
  });

  group('rich content gate', () {
    test('all devices >= 1.4.0 → true; an old device → false', () async {
      await both();
      await a.keys.refreshDevices();
      expect(a.keys.allDevicesSupportRichContent, isTrue);
      ns().devices[b.auth.deviceId]!.info.clientVersion = '1.3.0';
      await a.keys.refreshDevices();
      expect(a.keys.allDevicesSupportRichContent, isFalse);
      expect(viewOf(a, b).supportsRichContent, isFalse);
      // A revoked old device no longer counts.
      await a.keys.revokeDevice(b.auth.deviceId!);
      await a.keys.refreshDevices();
      expect(a.keys.allDevicesSupportRichContent, isTrue);
    });
  });

  group('scheduled rotation (CONTRACT.md §13.6)', () {
    late _FixedRandom rng;
    late List<Duration> delays;
    late KeyManager km;

    Future<void> setUpDue({int days = 30, int ageDays = 31}) async {
      ns().options = NamespaceOptions(keyRotationDays: days);
      await a.loginAndKeys();
      ns().epochs[1]!.createdAt = ts(
          DateTime.now().toUtc().subtract(Duration(days: ageDays)));
      rng = _FixedRandom(1234);
      delays = [];
      km = KeyManager(
          auth: a.auth,
          client: KeyServiceClient(a.channel, interceptors: [a.auth.interceptor]),
          secrets: a.secrets,
          random: rng,
          delay: (d) async => delays.add(d));
      await km.onLogin(await a.auth.login('pw'));
      await km.refreshDevices();
    }

    test('due: random 0–60 s delay, then CreateEpoch(SCHEDULED)', () async {
      await setUpDue();
      expect(km.scheduledRotationDue, isTrue);
      await km.checkScheduledRotation();
      expect(rng.bounds, contains(60001));
      expect(delays, contains(const Duration(milliseconds: 1234)));
      expect(ns().currentEpoch, 2);
      expect(ns().epochs[2]!.reason, EpochReason.EPOCH_REASON_SCHEDULED);
      expect(km.currentEpoch, 2);
      expect(km.scheduledRotationDue, isFalse);
      await km.dispose();
    });

    test('not due: fresh epoch, option off, or pre-v1.2 server', () async {
      await setUpDue(ageDays: 3);
      expect(km.scheduledRotationDue, isFalse);
      await km.checkScheduledRotation();
      expect(ns().currentEpoch, 1);
      ns().epochs[1]!.createdAt =
          ts(DateTime.now().toUtc().subtract(const Duration(days: 40)));
      await km.refreshDevices();
      expect(km.scheduledRotationDue, isTrue);
      await a.auth.applySettings(options: NamespaceOptions());
      expect(km.scheduledRotationDue, isFalse);
      await a.auth.applySettings(
          options: NamespaceOptions(keyRotationDays: 30));
      a.auth.contractRevision = 0;
      expect(km.scheduledRotationDue, isFalse);
      await km.dispose();
    });

    test('another device rotated during the delay: no second rotation',
        () async {
      await setUpDue();
      await b.loginAndKeys();
      await a.keys.sweep();
      await b.keys.syncEnvelopes();
      km = KeyManager(
          auth: a.auth,
          client: KeyServiceClient(a.channel, interceptors: [a.auth.interceptor]),
          secrets: a.secrets,
          random: rng,
          delay: (d) => b.keys.rotate(EpochReason.EPOCH_REASON_SCHEDULED));
      await km.onLogin(await a.auth.login('pw'));
      await km.refreshDevices();
      await km.checkScheduledRotation();
      expect(ns().currentEpoch, 2);
      expect(ns().epochs[2]!.createdByDeviceId, b.auth.deviceId);
      expect(server.calls.where((c) => c == 'CreateEpoch'), hasLength(2));
      await km.dispose();
    });

    test('lost CAS race at CreateEpoch is not an error', () async {
      await setUpDue();
      var raced = false;
      server.onCall = (m) async {
        if (m != 'CreateEpoch' || raced) return;
        raced = true;
        // Another device wins epoch 2 just before our CreateEpoch.
        ns().currentEpoch = 2;
        ns().epochs[2] = EpochInfo(
            epoch: 2,
            createdAt: ts(DateTime.now()),
            createdByDeviceId: 'other',
            reason: EpochReason.EPOCH_REASON_SCHEDULED);
      };
      await km.checkScheduledRotation();
      expect(ns().epochs[2]!.createdByDeviceId, 'other');
      expect(km.currentEpoch, 2);
      expect(server.calls, contains('RequestKey'));
      await km.dispose();
    });

    test('concurrent checks share one run', () async {
      await setUpDue();
      final f1 = km.checkScheduledRotation();
      final f2 = km.checkScheduledRotation();
      await Future.wait([f1, f2]);
      expect(server.calls.where((c) => c == 'CreateEpoch'), hasLength(2),
          reason: 'initial epoch + one scheduled rotation');
      await km.dispose();
    });
  });
}
