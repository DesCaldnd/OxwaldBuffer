import 'package:buffer_core/api.dart';
import 'package:buffer_core/src/auth/session.dart';
import 'package:buffer_core/src/keys/key_manager.dart';
import 'package:test/test.dart';

import '../support/fake/fake_server.dart';
import '../support/harness.dart';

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

  test('first device creates epoch 1 and becomes ready', () async {
    final states = <KeyStatus>[];
    a.keys.states.listen((s) => states.add(s.status));
    await a.loginAndKeys();
    expect(ns().currentEpoch, 1);
    expect(ns().epochs[1]!.reason, EpochReason.EPOCH_REASON_INITIAL);
    expect(a.keys.state.status, KeyStatus.ready);
    expect(a.keys.currentKey, hasLength(32));
    expect((await a.secrets.readEpochKeys())[1], a.keys.currentKey);
    await Future<void>.delayed(Duration.zero);
    expect(states.last, KeyStatus.ready);
  });

  test('race loser waits for an envelope', () async {
    final ra = await a.auth.login('pw');
    final rb = await b.auth.login('pw');
    expect(rb.currentEpoch, 0);
    await a.keys.onLogin(ra);
    await b.keys.onLogin(rb);
    expect(b.keys.state.status, KeyStatus.waiting);
    expect(b.keys.currentEpoch, 1);
  });

  test('new device gets the key via KeyRequested → envelope', () async {
    await a.loginAndKeys();
    await b.loginAndKeys();
    expect(b.keys.state.status, KeyStatus.waiting);
    await a.keys.refreshDevices();
    final kr = ns().log.lastWhere((e) => e.hasKeyRequested()).keyRequested;
    expect(await a.keys.onKeyRequested(kr), 1);
    final env = ns().envelopes.single;
    expect(env.recipientDeviceId, b.auth.deviceId);
    expect(await b.keys.acceptEnvelope(env), isTrue);
    expect(b.keys.state.status, KeyStatus.ready);
    expect(b.keys.currentKey, a.keys.currentKey);
    // Duplicate is harmless.
    expect(await b.keys.acceptEnvelope(env), isFalse);
  });

  test('startup GetEnvelopes restores the key', () async {
    await a.loginAndKeys();
    await b.loginAndKeys();
    await a.keys.sweep();
    final b2 = TestDevice.withStore(server, b.store, 'B');
    await b2.auth.restore();
    await b2.keys.load();
    expect(b2.keys.state.status, isNot(KeyStatus.ready));
    await b2.keys.syncEnvelopes();
    await b2.keys.refreshDevices();
    expect(b2.keys.state.status, KeyStatus.ready);
    await b2.close();
  });

  test('refuses to serve a device whose proof does not verify', () async {
    await a.loginAndKeys();
    await b.loginAndKeys();
    ns().devices[b.auth.deviceId]!.info.deviceProof = List.filled(32, 1);
    await a.keys.refreshDevices();
    final view = a.keys.devices.firstWhere((d) => d.info.deviceId == b.auth.deviceId);
    expect(view.proofValid, isFalse);
    expect(view.unverified, isTrue);
    expect(a.keys.hasUnverifiedDevices, isTrue);
    expect(await a.keys.serve(view.info), 0);
    expect(ns().envelopes, isEmpty);
  });

  test('needs_relogin devices are skipped without warning', () async {
    await a.loginAndKeys();
    await b.loginAndKeys();
    ns().devices[b.auth.deviceId]!.info
      ..deviceProof = List.filled(32, 1)
      ..needsRelogin = true;
    await a.keys.sweep();
    expect(ns().envelopes, isEmpty);
    expect(a.keys.hasUnverifiedDevices, isFalse);
  });

  test('rejects envelopes from unverified senders or garbage', () async {
    await a.loginAndKeys();
    await b.loginAndKeys();
    await a.keys.sweep();
    final env = ns().envelopes.single.deepCopy();
    final forged = env.deepCopy()..senderDeviceProof = List.filled(32, 3);
    expect(await b.keys.acceptEnvelope(forged), isFalse);
    final broken = env.deepCopy()..ciphertext = List.filled(48, 0);
    expect(await b.keys.acceptEnvelope(broken), isFalse);
    final wrongRecipient = env.deepCopy()..recipientDeviceId = 'x';
    expect(await b.keys.acceptEnvelope(wrongRecipient), isFalse);
    expect(b.keys.state.status, KeyStatus.waiting);
  });

  test('revoke rotates immediately, keeps old keys, others get envelope', () async {
    final c = TestDevice(server, name: 'C');
    await a.loginAndKeys();
    await b.loginAndKeys();
    await c.loginAndKeys();
    await a.keys.sweep();
    await b.keys.syncEnvelopes();
    final old = a.keys.currentKey;
    await a.keys.revokeDevice(c.auth.deviceId!);
    expect(ns().currentEpoch, 2);
    expect(ns().epochs[2]!.reason, EpochReason.EPOCH_REASON_DEVICE_REVOKED);
    expect(ns().rotationRequired, isFalse);
    expect(a.keys.keyFor(1), old);
    expect(a.keys.currentKey, isNot(old));
    expect(ns().envelopes.where((e) => e.recipientDeviceId == c.auth.deviceId), isEmpty);
    await b.keys.onEpochRotated(ns().epochs[2]!);
    expect(b.keys.state.status, KeyStatus.waiting);
    await b.keys.syncEnvelopes();
    expect(b.keys.currentKey, a.keys.currentKey);
    expect(b.keys.keyFor(1), old);
    await c.close();
  });

  test('other holder rotates after delay when still required', () async {
    final c = TestDevice(server, name: 'C');
    await a.loginAndKeys();
    await b.loginAndKeys();
    await c.loginAndKeys();
    await a.keys.sweep();
    await b.keys.syncEnvelopes();
    // A revokes C but "crashes" before rotating.
    server.revokeDevice(ns(), c.auth.deviceId!, a.auth.deviceId!);
    final ev = ns().log.lastWhere((e) => e.hasDeviceRevoked()).deviceRevoked;
    await b.keys.onDeviceRevoked(ev);
    expect(ns().currentEpoch, 2);
    expect(ns().epochs[2]!.createdByDeviceId, b.auth.deviceId);
    await c.close();
  });

  test('delayed rotation is skipped if someone else rotated', () async {
    await a.loginAndKeys();
    await b.loginAndKeys();
    await a.keys.sweep();
    await b.keys.syncEnvelopes();
    ns().rotationRequired = false;
    await b.keys.onDeviceRevoked(DeviceRevoked(
        deviceId: 'zzz', revokedByDeviceId: a.auth.deviceId, rotationRequired: true));
    expect(ns().currentEpoch, 1);
  });

  test('DeviceRevoked for self wipes and marks revoked', () async {
    await a.loginAndKeys();
    await a.keys.onDeviceRevoked(DeviceRevoked(deviceId: a.auth.deviceId));
    expect(a.auth.state.status, SessionStatus.revoked);
    expect(a.keys.currentKey, isNull);
  });

  test('manual rotation and lost CAS race', () async {
    await a.loginAndKeys();
    await b.loginAndKeys();
    await a.keys.sweep();
    await b.keys.syncEnvelopes();
    await a.keys.rotate(EpochReason.EPOCH_REASON_MANUAL);
    expect(ns().currentEpoch, 2);
    // b's CreateEpoch loses the CAS race.
    server.failNext['CreateEpoch'] = [
      apiError(6, ErrorReason.ERROR_REASON_EPOCH_ALREADY_EXISTS,
          {'current_epoch': '2'})
    ];
    await b.keys.rotate(EpochReason.EPOCH_REASON_MANUAL);
    expect(ns().currentEpoch, 2);
    expect(b.keys.currentEpoch, 2);
    expect(b.keys.state.status, KeyStatus.ready);
    // Unexpected errors propagate.
    server.failNext['CreateEpoch'] = [
      apiError(13, ErrorReason.ERROR_REASON_INTERNAL)
    ];
    await expectLater(b.keys.rotate(EpochReason.EPOCH_REASON_MANUAL),
        throwsA(anything));
  });

  group('server-reported epoch cannot roll back (audit)', () {
    test('ListDevices reporting an older epoch is ignored', () async {
      await a.loginAndKeys();
      final k1 = a.keys.currentKey;
      await a.keys.rotate(EpochReason.EPOCH_REASON_MANUAL);
      final k2 = a.keys.currentKey;
      expect(a.keys.currentEpoch, 2);
      expect(k2, isNot(k1));
      ns().currentEpoch = 1; // malicious server
      await a.keys.refreshDevices();
      expect(a.keys.currentEpoch, 2);
      expect(a.keys.currentKey, k2);
      await a.keys.onWelcome(Welcome(currentEpoch: 1));
      expect(a.keys.currentEpoch, 2);
      expect(a.keys.currentKey, k2);
    });

    test('login reporting an older epoch (or none) keeps held keys', () async {
      server.contractRevision = 0; // v1.2 would drop keys < min_live_epoch
      await a.loginAndKeys();
      await a.keys.rotate(EpochReason.EPOCH_REASON_MANUAL);
      final keys = await a.secrets.readEpochKeys();
      ns().currentEpoch = 0;
      final r = await a.auth.login('pw');
      expect(r.currentEpoch, 0);
      await a.keys.onLogin(r);
      expect(a.keys.currentEpoch, 2);
      expect(a.keys.currentKey, keys[2]);
      // No INITIAL rotation overwrote epoch 1.
      final after = await a.secrets.readEpochKeys();
      expect(after[1], keys[1]);
      expect(after[2], keys[2]);
    });

    test('rotation never reuses an epoch number already held', () async {
      await a.loginAndKeys();
      await a.keys.rotate(EpochReason.EPOCH_REASON_MANUAL);
      final keys = await a.secrets.readEpochKeys();
      ns().currentEpoch = 1; // server pretends epoch 2 does not exist
      ns().epochs.remove(2);
      await a.keys.rotate(EpochReason.EPOCH_REASON_MANUAL);
      expect(ns().epochs.containsKey(2), isFalse,
          reason: 'must not ask to create an epoch we hold');
      final after = await a.secrets.readEpochKeys();
      expect(after[2], keys[2]);
      expect(a.keys.currentEpoch, greaterThanOrEqualTo(2));
    });
  });

  test('welcome with rotation_required triggers rotation by holder', () async {
    await a.loginAndKeys();
    ns().rotationRequired = true;
    await a.keys.onWelcome(Welcome(currentEpoch: 1, rotationRequired: true));
    expect(ns().currentEpoch, 2);
  });

  test('device list ordering, events, rename, request key', () async {
    await a.loginAndKeys();
    await b.loginAndKeys();
    await a.keys.refreshDevices();
    expect(a.keys.devices.first.isSelf, isTrue);
    expect(a.keys.devices.first.fingerprint, contains(' · '));
    final updated = ns().devices[b.auth.deviceId]!.info.deepCopy()..online = true;
    a.keys.onDeviceUpdated(updated);
    expect(a.keys.devices[1].info.online, isTrue);
    a.keys.onPresenceChanged(PresenceChanged(deviceId: b.auth.deviceId, online: false));
    expect(a.keys.devices[1].info.online, isFalse);
    await a.keys.renameDevice(b.auth.deviceId!, 'Phone');
    expect(ns().devices[b.auth.deviceId]!.info.displayName, 'Phone');
    final joined = DeviceInfo(deviceId: 'new', displayName: 'N', publicKey: List.filled(32, 5));
    await a.keys.onDeviceJoined(joined);
    expect(a.keys.devices.length, 3);
    expect(await b.keys.requestKey(), 0);
    expect(a.keys.epochInfo?.epoch, 1);
    await a.keys.dispose();
  });

  group('old epochs still in use (contract v1.1 §5, spec §13.7)', () {
    // Contract v1.1 semantics (no min_live_epoch; v1.2: see
    // v12_keys_test.dart).
    Future<void> rotateTwice() async {
      server.contractRevision = 0;
      await a.loginAndKeys();
      await a.keys.rotate(EpochReason.EPOCH_REASON_MANUAL);
      await a.keys.rotate(EpochReason.EPOCH_REASON_MANUAL);
      expect(ns().currentEpoch, 3);
    }

    test('serve sends current + live older epochs only', () async {
      await rotateTwice();
      a.keys.liveEpochs = () => {1};
      await b.loginAndKeys();
      final bInfo = ns().devices[b.auth.deviceId]!.info;
      expect(await a.keys.serve(bInfo), 2);
      final epochs = ns().envelopes
          .where((e) => e.recipientDeviceId == b.auth.deviceId)
          .map((e) => e.epoch)
          .toSet();
      expect(epochs, {1, 3});
    });

    test('without a live-epoch provider every held epoch is sent', () async {
      await rotateTwice();
      await b.loginAndKeys();
      expect(await a.keys.serve(ns().devices[b.auth.deviceId]!.info), 3);
    });

    test('KeyRequested for an old epoch is served even if the requester '
        'holds the current key', () async {
      await rotateTwice();
      a.keys.liveEpochs = () => const {};
      await b.loginAndKeys();
      await a.keys.sweep();
      await b.keys.syncEnvelopes();
      expect(b.keys.keyFor(3), isNotNull);
      expect(b.keys.keyFor(2), isNull);
      final added = <int>[];
      b.keys.keyAdded.listen(added.add);
      expect(await b.keys.requestKey(epoch: 2), greaterThanOrEqualTo(0));
      final kr = ns().log.lastWhere((e) => e.hasKeyRequested()).keyRequested;
      expect(kr.epoch, 2);
      expect(await a.keys.onKeyRequested(kr), greaterThan(0));
      await b.keys.syncEnvelopes();
      expect(b.keys.keyFor(2), a.keys.keyFor(2));
      await Future<void>.delayed(Duration.zero);
      expect(added, contains(2));
    });

    test('holder lacking the requested old epoch does not answer', () async {
      await a.loginAndKeys();
      await b.loginAndKeys();
      final kr = KeyRequested(
          device: ns().devices[b.auth.deviceId]!.info, epoch: 7);
      expect(await a.keys.onKeyRequested(kr), 0);
    });
  });
}
