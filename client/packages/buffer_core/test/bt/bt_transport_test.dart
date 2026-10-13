import 'dart:async';

import 'package:buffer_core/crypto.dart';
import 'package:buffer_core/src/bt/ble_radio.dart';
import 'package:buffer_core/src/bt/bt_transport.dart';
import 'package:buffer_core/src/lan/peer_transport.dart';
import 'package:test/test.dart';

import '../support/fake_ble.dart';
import '../support/peer_nodes.dart';

BtOptions testBt({
  int maxPayloadBytes = 64 * 1024,
  Duration tagRotation = const Duration(minutes: 10),
  int maxIncoming = 4,
  Duration peerTimeout = const Duration(seconds: 2),
}) => BtOptions(
  maxPayloadBytes: maxPayloadBytes,
  tagRotation: tagRotation,
  peerTimeout: peerTimeout,
  connectTimeout: const Duration(seconds: 1),
  retryDelay: const Duration(milliseconds: 10),
  handshakeTimeout: const Duration(seconds: 2),
  transferTimeout: const Duration(seconds: 5),
  fileIdleTimeout: const Duration(seconds: 2),
  fileFirstFrameTimeout: const Duration(seconds: 2),
  maxIncoming: maxIncoming,
  linger: const Duration(milliseconds: 200),
);

void main() {
  late FakeBleNetwork net;
  late PeerNode a, b;
  late FakeBleRadio ra, rb;
  late BtTransport ta, tb;
  final transports = <BtTransport>[];

  BtTransport transport(FakeBleRadio r, {BtOptions? options}) {
    final t = BtTransport(radio: r, options: options ?? testBt());
    transports.add(t);
    return t;
  }

  setUp(() async {
    net = FakeBleNetwork();
    final pk = randomBytes(32);
    a = await PeerNode.create('dev-a', pk);
    b = await PeerNode.create('dev-b', pk);
    PeerNode.link([a, b]);
    ra = net.radio('AA:AA');
    rb = net.radio('BB:BB');
    ta = transport(ra);
    tb = transport(rb);
  });

  tearDown(() async {
    for (final t in transports) {
      await t.dispose();
    }
    transports.clear();
  });

  Future<void> bothFound() async {
    await ta.start(a.context());
    await tb.start(b.context());
    await until(
      () => ta.knows(b.id) && tb.knows(a.id),
      what: 'peers found over BT',
    );
  }

  test('discovery: members find each other by tag; outsiders do not', () async {
    final x = await PeerNode.create('dev-x', randomBytes(32));
    x.members[a.id] = a.pub;
    final tx = transport(net.radio('XX:XX'));
    await tx.start(x.context());
    await bothFound();
    expect(ta.peers.single.deviceId, b.id);
    expect(ta.peers.single.transport, 'bt');
    expect(ra.advertising, ta.advertisedTag);
    // Another namespace: tags never match either way.
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(tx.peers, isEmpty);
    expect(ta.knows(x.id), isFalse);
  });

  test('clip delivered over the GATT link, acked', () async {
    await bothFound();
    final clip = fakePeerClip(a.id, size: 5000, chunkSize: 1024);
    expect(await ta.sendClip(b.id, clip), LanAckStatus.LAN_ACK_STATUS_ACCEPTED);
    expect(b.received.single.$2.header, clip.header);
    expect(tb.acceptedConnections, 1);
    expect(await ta.deliver(fakePeerClip(a.id)), 1);
    expect(b.received, hasLength(2));
  });

  test('clip over the Bluetooth cap: never sent (no connection)', () async {
    await bothFound();
    final before = ra.connectAttempts;
    await expectLater(
      ta.sendClip(
        b.id,
        fakePeerClip(a.id, size: 64 * 1024 + 1, chunkSize: 4096),
      ),
      throwsA(isA<PeerFileUnavailable>()),
    );
    expect(ra.connectAttempts, before);
    expect(b.received, isEmpty);
  });

  test(
    'receiver enforces its own cap (min of namespace and Bluetooth)',
    () async {
      final big = transport(
        net.radio('CC:CC'),
        options: testBt(maxPayloadBytes: 1 << 20),
      );
      final small = transport(
        net.radio('DD:DD'),
        options: testBt(maxPayloadBytes: 1000),
      );
      await big.start(a.context());
      await small.start(b.context());
      await until(() => big.knows(b.id), what: 'found');
      expect(
        await big.sendClip(
          b.id,
          fakePeerClip(a.id, size: 2000, chunkSize: 512),
        ),
        LanAckStatus.LAN_ACK_STATUS_REJECTED,
      );
      expect(b.received, isEmpty);
    },
  );

  test(
    'file announce and download over Bluetooth; over the cap refused',
    () async {
      await bothFound();
      final file = fakeFile(b.id, size: 9000);
      final id = file.first.info.header.fileId;
      b.files[id] = file;
      final got = await ta.openFile(b.id, id, 0).toList();
      expect(got, hasLength(file.length));
      expect(got.first.info.header, file.first.info.header);

      final big = fakeFile(b.id, size: 64 * 1024 + 1, chunkSize: 16384);
      b.files[big.first.info.header.fileId] = big;
      await expectLater(
        ta.openFile(b.id, big.first.info.header.fileId, 0).toList(),
        throwsA(isA<PeerFileUnavailable>()),
      );
      expect(tb.fileChunksSent, 3); // only the small file's chunks

      final ownFile = fakeFile(a.id, size: 10);
      expect(
        await ta.sendFileAnnounce(b.id, ownFile.first.info),
        LanAckStatus.LAN_ACK_STATUS_ACCEPTED,
      );
      expect(b.announced.single.$1, a.id);
    },
  );

  test('central-only device (Linux): sends, is not discoverable', () async {
    final rl = net.radio('LL:LL', canAdvertise: false);
    final tl = transport(rl);
    await tl.start(a.context());
    await tb.start(b.context());
    await until(() => tl.knows(b.id), what: 'found');
    expect(rl.advertising, isNull);
    expect(
      await tl.sendClip(b.id, fakePeerClip(a.id)),
      LanAckStatus.LAN_ACK_STATUS_ACCEPTED,
    );
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(tb.knows(a.id), isFalse);
  });

  test(
    'permission denied: asked once, stays idle; granted later: runs',
    () async {
      rb.setState(BleRadioState.unauthorized);
      rb.grantPermission = false;
      await ta.start(a.context());
      await tb.start(b.context());
      await until(() => rb.authorizeCalls == 1, what: 'asked');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(rb.authorizeCalls, 1);
      expect(tb.isLive, isFalse);
      expect(tb.radioState, BleRadioState.unauthorized);
      expect(rb.advertising, isNull);
      expect(tb.peers, isEmpty);
      expect(ta.knows(b.id), isFalse);
      // The user grants it in the system settings.
      rb.setState(BleRadioState.ready);
      await until(() => ta.knows(b.id) && tb.knows(a.id), what: 'live');
      expect(tb.isLive, isTrue);
    },
  );

  test('permission granted on request: starts at once', () async {
    rb.setState(BleRadioState.unauthorized);
    await ta.start(a.context());
    await tb.start(b.context());
    await until(() => ta.knows(b.id) && tb.knows(a.id), what: 'live');
    expect(rb.authorizeCalls, 1);
  });

  test('radio off: dormant, peers dropped; back on: found again', () async {
    await bothFound();
    rb.setState(BleRadioState.poweredOff);
    await until(() => !tb.isLive && tb.peers.isEmpty, what: 'dormant');
    await until(() => !ta.knows(b.id), what: 'expired on A');
    rb.setState(BleRadioState.ready);
    await until(() => ta.knows(b.id) && tb.knows(a.id), what: 'found again');
  });

  test('reconnect: a failed connection attempt is retried', () async {
    await bothFound();
    ra.failConnects = 1;
    expect(
      await ta.sendClip(b.id, fakePeerClip(a.id)),
      LanAckStatus.LAN_ACK_STATUS_ACCEPTED,
    );
    expect(ra.connectAttempts, 2);
  });

  test(
    'disconnect mid-transfer: fails cleanly, next attempt succeeds',
    () async {
      await bothFound();
      ra.dropLinksAfterPackets = 15;
      final clip = fakePeerClip(a.id, size: 8000, chunkSize: 1024);
      await expectLater(ta.sendClip(b.id, clip), throwsA(anything));
      expect(b.received, isEmpty);
      ra.dropLinksAfterPackets = null;
      expect(
        await ta.sendClip(b.id, clip),
        LanAckStatus.LAN_ACK_STATUS_ACCEPTED,
      );
      await until(
        () => net.links.every((l) => l.isClosed),
        what: 'links closed',
      );
    },
  );

  test('too many incoming links: extra ones dropped at once', () async {
    await tb.stop();
    tb = transport(rb, options: testBt(maxIncoming: 1));
    await bothFound();
    // Two raw connections that never speak.
    final l1 = await ra.connect('BB:BB', timeout: const Duration(seconds: 1));
    final l2 = await ra.connect('BB:BB', timeout: const Duration(seconds: 1));
    await until(() => tb.droppedIncoming == 1, what: 'dropped');
    await l2.done.timeout(const Duration(seconds: 1));
    // The first one is closed by the handshake timeout.
    await l1.done.timeout(const Duration(seconds: 4));
    expect(tb.rejectedHandshakes, 0);
  });

  test('a device leaving the member list stops matching its (cached) tag',
      () async {
    await tb.stop();
    tb = transport(
      rb,
      options: testBt(peerTimeout: const Duration(milliseconds: 300)),
    );
    await ta.stop();
    ta = transport(
      ra,
      options: testBt(peerTimeout: const Duration(milliseconds: 300)),
    );
    await bothFound();
    // Revoked: its advertisement (same tag) is no longer attributed.
    final pub = a.members.remove(b.id)!;
    await until(() => !ta.knows(b.id), what: 'forgotten after revocation');
    a.members[b.id] = pub;
    await until(() => ta.knows(b.id), what: 'member again');
  });

  test('tag rotation keeps the device recognizable to members', () async {
    await ta.start(a.context());
    await tb.stop();
    tb = transport(
      rb,
      options: testBt(tagRotation: const Duration(milliseconds: 80)),
    );
    await tb.start(b.context());
    await until(() => ta.knows(b.id), what: 'found');
    final seen = <String>{};
    final sw = Stopwatch()..start();
    while (seen.length < 3 && sw.elapsed < const Duration(seconds: 3)) {
      final t = rb.advertising;
      if (t != null) seen.add(hexEncode(t));
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(seen.length, greaterThanOrEqualTo(3));
    expect(ta.knows(b.id), isTrue);
    expect(ta.peers, hasLength(1));
  });

  test(
    'out of range: forgotten after the peer timeout; stop clears all',
    () async {
      await tb.stop();
      tb = transport(
        rb,
        options: testBt(peerTimeout: const Duration(milliseconds: 300)),
      );
      await ta.stop();
      ta = transport(
        ra,
        options: testBt(peerTimeout: const Duration(milliseconds: 300)),
      );
      await bothFound();
      rb.outOfRange = true;
      await until(() => !ta.knows(b.id), what: 'expired');
      rb.outOfRange = false;
      await until(() => ta.knows(b.id), what: 'back');
      await ta.stop();
      expect(ta.isRunning, isFalse);
      expect(ta.peers, isEmpty);
      expect(ra.advertising, isNull);
      expect(ra.scanning, isFalse);
      await expectLater(
        ta.sendClip(b.id, fakePeerClip(a.id)),
        throwsA(isA<PeerFileUnavailable>()),
      );
    },
  );
}
