import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:buffer_core/api.dart';
import 'package:buffer_core/crypto.dart';
import 'package:buffer_core/src/gen/buffer/v1/lan.pb.dart';
import 'package:buffer_core/src/lan/framing.dart';
import 'package:buffer_core/src/lan/lan_crypto.dart';
import 'package:buffer_core/src/lan/lan_discovery.dart';
import 'package:buffer_core/src/lan/lan_transport.dart';
import 'package:buffer_core/src/lan/peer_transport.dart';
import 'package:fixnum/fixnum.dart';
import 'package:test/test.dart';

import '../support/lan.dart';

Future<void> until(bool Function() c, {String what = 'condition'}) async {
  final sw = Stopwatch()..start();
  while (!c()) {
    if (sw.elapsed > const Duration(seconds: 5)) fail('timeout: $what');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

const ns = 'family';

/// A simulated member device: identity, and the devices it accepts.
class Node {
  Node(this.id, this.proofKey, this.priv, this.pub);
  final String id;
  final Uint8List proofKey;
  final Uint8List priv;
  final Uint8List pub;

  /// device id → registered key (the namespace device list).
  final members = <String, Uint8List>{};
  final received = <(String, PeerClip)>[];
  LanAckStatus answer = LanAckStatus.LAN_ACK_STATUS_ACCEPTED;
  int maxClip = 1 << 20;

  static Future<Node> create(String id, Uint8List proofKey) async {
    final priv = randomBytes(32);
    return Node(id, proofKey, priv, await x25519PublicKey(priv));
  }

  PeerContext context() => PeerContext(
    namespace: ns,
    proofKey: proofKey,
    deviceId: id,
    staticPrivateKey: priv,
    staticPublicKey: pub,
    authorize: (d, k) async {
      final m = members[d];
      return m != null && constantTimeEquals(m, k);
    },
    onClip: (from, c) async {
      received.add((from, c));
      return answer;
    },
    maxClipBytes: () => maxClip,
    maxChunkSize: 1 << 16,
  );
}

PeerClip fakeClip(String sender, {int size = 40, int chunkSize = 16}) {
  final h = newClipHeader(
    clipId: uuidV7(),
    epoch: 1,
    senderDeviceId: sender,
    kind: ClipKind.CLIP_KIND_TEXT,
    mime: textMime,
    plaintextSize: size,
    chunkSize: chunkSize,
  );
  final chunks = <EncryptedChunk>[];
  for (var i = 0; i < h.chunkCount; i++) {
    final len = i < h.chunkCount - 1 ? chunkSize : size - i * chunkSize;
    chunks.add(
      EncryptedChunk(
        index: i,
        isLast: i == h.chunkCount - 1,
        ciphertext: randomBytes(len + 16),
      ),
    );
  }
  return PeerClip(
    info: ClipInfo(header: h, senderDisplayName: sender),
    chunks: chunks,
    signature: ContentSignature(signature: randomBytes(64)),
  );
}

final lo = InternetAddress.loopbackIPv4;

/// Client side of the handshake driven by hand (to test replays and
/// misbehaving members). Returns the socket, its reader, the session keys
/// and the raw hello frame sent.
Future<(Socket, FrameReader, LanSessionKeys?, Uint8List)> rawHandshake(
  int port, {
  required Uint8List proofKey,
  required String id,
  required Uint8List staticPub,
  required Uint8List staticPriv,
  Uint8List? replayHello,
}) async {
  final keys = await LanKeys.derive(ns, proofKey);
  final s = await Socket.connect(lo, port);
  unawaited(s.done.then((_) {}, onError: (Object _) {}));
  final r = FrameReader(s);
  final eph = randomBytes(32);
  final LanHello ch;
  final Uint8List frame;
  if (replayHello != null) {
    frame = replayHello;
    ch = LanHello.fromBuffer(frame.sublist(4));
  } else {
    ch = await makeHello(
      keys: keys,
      role: LanRole.client,
      deviceId: id,
      staticPublicKey: staticPub,
      ephemeralPublicKey: await x25519PublicKey(eph),
    );
    frame = encodeFrame(ch.writeToBuffer());
  }
  s.add(frame);
  final LanHello sh;
  try {
    sh = LanHello.fromBuffer(
      await r.next(
        maxBytes: maxHandshakeFrame,
        timeout: const Duration(seconds: 2),
      ),
    );
  } on FrameEofException {
    return (s, r, null, frame);
  }
  final k = await deriveSessionKeys(
    keys: keys,
    client: ch,
    server: sh,
    ee: await x25519(eph, sh.ephemeralPublicKey),
    se: await x25519(staticPriv, sh.ephemeralPublicKey),
    es: await x25519(eph, sh.staticPublicKey),
  );
  s.add(
    encodeFrame(
      LanFinish(mac: await finishMac(k, LanRole.client)).writeToBuffer(),
    ),
  );
  return (s, r, k, frame);
}

void main() {
  group('LAN crypto', () {
    late Uint8List proof;
    setUp(() => proof = randomBytes(32));

    test(
      'beacon round trip; other namespace / key / tampering ignored',
      () async {
        final k = await LanKeys.derive(ns, proof);
        final b = LanBeacon(
          deviceId: 'dev-1',
          tcpPort: 1234,
          sentAtMs: Int64(42),
          reply: true,
        );
        final packet = await sealBeacon(k, b);
        expect(packet.length, lessThanOrEqualTo(maxBeaconBytes));
        final back = await openBeacon(k, packet);
        expect(back, b);
        // Two beacons of the same device do not look alike.
        final again = await sealBeacon(k, b);
        expect(again, isNot(packet));
        expect(packet.sublist(8, 20), isNot(again.sublist(8, 20)));
        // Not a member (other password) / other namespace with the same one.
        expect(
          await openBeacon(await LanKeys.derive(ns, randomBytes(32)), packet),
          isNull,
        );
        expect(
          await openBeacon(await LanKeys.derive('work', proof), packet),
          isNull,
        );
        final t = Uint8List.fromList(packet)..[packet.length - 1] ^= 1;
        expect(await openBeacon(k, t), isNull);
        final m = Uint8List.fromList(packet)..[0] ^= 1;
        expect(await openBeacon(k, m), isNull);
        expect(await openBeacon(k, packet.sublist(0, 30)), isNull);
        expect(await openBeacon(k, Uint8List(maxBeaconBytes + 1)), isNull);
      },
    );

    test('hello MAC binds role, namespace and the peer nonce', () async {
      final k = await LanKeys.derive(ns, proof);
      final h = await makeHello(
        keys: k,
        role: LanRole.client,
        deviceId: 'd',
        staticPublicKey: randomBytes(32),
        ephemeralPublicKey: randomBytes(32),
      );
      expect(await verifyHello(k, LanRole.client, h), isTrue);
      expect(await verifyHello(k, LanRole.server, h), isFalse);
      expect(
        await verifyHello(
          await LanKeys.derive('work', proof),
          LanRole.client,
          h,
        ),
        isFalse,
      );
      final n = randomBytes(32);
      final s = await makeHello(
        keys: k,
        role: LanRole.server,
        deviceId: 'e',
        staticPublicKey: randomBytes(32),
        ephemeralPublicKey: randomBytes(32),
        peerNonce: n,
      );
      expect(await verifyHello(k, LanRole.server, s, peerNonce: n), isTrue);
      expect(
        await verifyHello(k, LanRole.server, s, peerNonce: randomBytes(32)),
        isFalse,
      );
      expect(
        await verifyHello(k, LanRole.client, h.deepCopy()..version = 2),
        isFalse,
      );
    });

    test('both sides derive the same session keys', () async {
      final k = await LanKeys.derive(ns, proof);
      final sc = randomBytes(32), ec = randomBytes(32);
      final ss = randomBytes(32), es = randomBytes(32);
      final ch = await makeHello(
        keys: k,
        role: LanRole.client,
        deviceId: 'c',
        staticPublicKey: await x25519PublicKey(sc),
        ephemeralPublicKey: await x25519PublicKey(ec),
      );
      final sh = await makeHello(
        keys: k,
        role: LanRole.server,
        deviceId: 's',
        staticPublicKey: await x25519PublicKey(ss),
        ephemeralPublicKey: await x25519PublicKey(es),
        peerNonce: ch.nonce,
      );
      final client = await deriveSessionKeys(
        keys: k,
        client: ch,
        server: sh,
        ee: await x25519(ec, sh.ephemeralPublicKey),
        se: await x25519(sc, sh.ephemeralPublicKey),
        es: await x25519(ec, sh.staticPublicKey),
      );
      final server = await deriveSessionKeys(
        keys: k,
        client: ch,
        server: sh,
        ee: await x25519(es, ch.ephemeralPublicKey),
        se: await x25519(es, ch.staticPublicKey),
        es: await x25519(ss, ch.ephemeralPublicKey),
      );
      expect(client.clientToServer, server.clientToServer);
      expect(client.serverToClient, server.serverToClient);
      expect(client.clientToServer, isNot(client.serverToClient));
      expect(
        await finishMac(client, LanRole.client),
        await finishMac(server, LanRole.client),
      );
      // Frames: counter nonces, no replay / reorder.
      final tx = FrameCipher(client.clientToServer);
      final rx = FrameCipher(server.clientToServer);
      final f1 = await tx.seal([1]);
      final f2 = await tx.seal([2]);
      expect(await rx.open(f1), [1]);
      await expectLater(rx.open(f1), throwsA(anything));
      expect(f2, isNotEmpty);
    });
  });

  group('LAN transport (loopback)', () {
    late Uint8List proof;
    late Node a, b;
    late LanTransport ta, tb;
    final extra = <LanTransport>[];

    setUp(() async {
      proof = randomBytes(32);
      a = await Node.create('dev-a', proof);
      b = await Node.create('dev-b', proof);
      a.members[b.id] = b.pub;
      b.members[a.id] = a.pub;
      final pa = await freeUdpPort();
      final pb = await freeUdpPort();
      ta = LanTransport(options: loopbackLan(pa, [pb]));
      tb = LanTransport(options: loopbackLan(pb, [pa]));
      await ta.start(a.context());
      await tb.start(b.context());
    });
    tearDown(() async {
      await ta.dispose();
      await tb.dispose();
      for (final t in extra) {
        await t.dispose();
      }
      extra.clear();
    });

    test(
      'discovery finds the peer; clip delivered byte-exact with ack',
      () async {
        await until(
          () => ta.peers.any((p) => p.deviceId == b.id),
          what: 'A sees B',
        );
        await until(
          () => tb.peers.any((p) => p.deviceId == a.id),
          what: 'B sees A',
        );
        final clip = fakeClip(a.id);
        expect(await ta.deliver(clip), 1);
        final (from, got) = b.received.single;
        expect(from, a.id);
        expect(got.info, clip.info);
        expect(got.chunks, clip.chunks);
        expect(got.signature, clip.signature);
        expect(tb.acceptedConnections, 1);
        // Duplicate also counts as delivered; rejected does not.
        b.answer = LanAckStatus.LAN_ACK_STATUS_DUPLICATE;
        expect(await ta.deliver(fakeClip(a.id)), 1);
        b.answer = LanAckStatus.LAN_ACK_STATUS_REJECTED;
        expect(await ta.deliver(fakeClip(a.id)), 0);
      },
    );

    test('non-member beacons are ignored', () async {
      final c = await Node.create('dev-c', randomBytes(32)); // other password
      final pc = await freeUdpPort();
      // C beacons to A's discovery port.
      final tc = LanTransport(
        options: loopbackLan(pc, [ta.options.discoveryPort]),
      );
      extra.add(tc);
      await tc.start(c.context());
      await until(() => ta.peers.isNotEmpty, what: 'A sees B');
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(ta.peers.map((p) => p.deviceId), isNot(contains(c.id)));
      expect(tc.peers, isEmpty);
    });

    test('wrong proof_key: handshake rejected, nothing received', () async {
      final c = await Node.create('dev-c', randomBytes(32));
      c.members[b.id] = b.pub;
      final tc = LanTransport(options: loopbackLan(await freeUdpPort(), []));
      extra.add(tc);
      await tc.start(c.context());
      await expectLater(
        tc.sendTo(b.id, lo, tb.port!, fakeClip(c.id)),
        throwsA(anything),
      );
      await until(() => tb.rejectedHandshakes == 1, what: 'rejected');
      expect(b.received, isEmpty);
    });

    test('unknown / revoked device rejected (both directions)', () async {
      b.members.remove(a.id); // B does not know (or revoked) A
      await expectLater(
        ta.sendTo(b.id, lo, tb.port!, fakeClip(a.id)),
        throwsA(anything),
      );
      await until(() => tb.rejectedHandshakes == 1, what: 'rejected');
      expect(b.received, isEmpty);
      // The client also checks the server: A no longer accepts B.
      b.members[a.id] = a.pub;
      a.members.remove(b.id);
      await expectLater(
        ta.sendTo(b.id, lo, tb.port!, fakeClip(a.id)),
        throwsA(isA<LanHandshakeException>()),
      );
      expect(b.received, isEmpty);
    });

    test('a different device at the expected address is refused', () async {
      a.members['dev-x'] = b.pub;
      await expectLater(
        ta.sendTo('dev-x', lo, tb.port!, fakeClip(a.id)),
        throwsA(isA<LanHandshakeException>()),
      );
      expect(b.received, isEmpty);
    });

    test(
      'member impersonating another device (no private key) fails',
      () async {
        // M knows proof_key and A's public key, but not A's private key.
        final (s, r, k, _) = await rawHandshake(
          tb.port!,
          proofKey: proof,
          id: a.id,
          staticPub: a.pub,
          staticPriv: randomBytes(32),
        );
        expect(k, isNotNull); // the server hello still came
        await expectLater(
          r.next(
            maxBytes: maxHandshakeFrame,
            timeout: const Duration(seconds: 2),
          ),
          throwsA(isA<FrameEofException>()),
        );
        await until(() => tb.rejectedHandshakes == 1, what: 'rejected');
        s.destroy();
        expect(b.received, isEmpty);
      },
    );

    test('replayed handshake is rejected', () async {
      final (s1, r1, k1, hello) = await rawHandshake(
        tb.port!,
        proofKey: proof,
        id: a.id,
        staticPub: a.pub,
        staticPriv: a.priv,
      );
      expect(k1, isNotNull);
      final fin = LanFinish.fromBuffer(
        await r1.next(
          maxBytes: maxHandshakeFrame,
          timeout: const Duration(seconds: 2),
        ),
      );
      expect(fin.mac, await finishMac(k1!, LanRole.server));
      s1.destroy();
      // Same hello bytes again: dropped before any server hello.
      final (s2, _, k2, _) = await rawHandshake(
        tb.port!,
        proofKey: proof,
        id: a.id,
        staticPub: a.pub,
        staticPriv: a.priv,
        replayHello: hello,
      );
      expect(k2, isNull);
      s2.destroy();
      await until(() => tb.rejectedHandshakes >= 1, what: 'rejected');
      expect(b.received, isEmpty);
    });

    test('oversized frame after the handshake closes the connection', () async {
      final (s, r, k, _) = await rawHandshake(
        tb.port!,
        proofKey: proof,
        id: a.id,
        staticPub: a.pub,
        staticPriv: a.priv,
      );
      await r.next(
        maxBytes: maxHandshakeFrame,
        timeout: const Duration(seconds: 2),
      );
      expect(k, isNotNull);
      s.add([0x7f, 0xff, 0xff, 0xff]); // 2 GiB frame announced
      await expectLater(
        r.next(maxBytes: 1 << 20, timeout: const Duration(seconds: 2)),
        throwsA(isA<FrameEofException>()),
      );
      s.destroy();
      expect(b.received, isEmpty);
    });

    test(
      'clip of another sender / over the size limit: rejected unread',
      () async {
        await until(() => ta.peers.isNotEmpty, what: 'A sees B');
        expect(await ta.deliver(fakeClip('dev-other')), 0);
        b.maxClip = 30;
        expect(await ta.deliver(fakeClip(a.id, size: 40)), 0);
        expect(b.received, isEmpty);
      },
    );

    test('too many concurrent connections: extra ones closed', () async {
      final c = await Node.create('dev-c', proof);
      final tc = LanTransport(
        options: LanOptions(
          bindAddress: lo,
          discoveryPort: await freeUdpPort(),
          beaconTargets: const [],
          maxConnections: 2,
        ),
      );
      extra.add(tc);
      await tc.start(c.context());
      final idle = [
        for (var i = 0; i < 2; i++) await Socket.connect(lo, tc.port!),
      ];
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final third = await Socket.connect(lo, tc.port!);
      final closed = Completer<void>();
      third.listen((_) {}, onDone: closed.complete, onError: (Object _) {});
      await closed.future.timeout(const Duration(seconds: 2));
      for (final s in [...idle, third]) {
        s.destroy();
      }
    });

    test('stop forgets peers and closes the receiver', () async {
      await until(() => ta.peers.isNotEmpty, what: 'A sees B');
      final port = tb.port!;
      await tb.stop();
      expect(tb.peers, isEmpty);
      expect(tb.isRunning, isFalse);
      await expectLater(Socket.connect(lo, port), throwsA(anything));
      expect(await ta.deliver(fakeClip(a.id)), 0);
    });
  });

  test('UdpLanDiscovery: sighting carries the TCP port and address', () async {
    final proof = randomBytes(32);
    final k = await LanKeys.derive(ns, proof);
    final p1 = await freeUdpPort();
    final p2 = await freeUdpPort();
    final d1 = UdpLanDiscovery(
      port: p1,
      bindAddress: lo,
      targets: [LanEndpoint(lo, p2)],
      interval: const Duration(seconds: 30),
    );
    final d2 = UdpLanDiscovery(
      port: p2,
      bindAddress: lo,
      targets: [LanEndpoint(lo, p1)],
      interval: const Duration(seconds: 30),
    );
    final seen1 = <LanSighting>[];
    final seen2 = <LanSighting>[];
    d1.sightings.listen(seen1.add);
    d2.sightings.listen(seen2.add);
    await d2.start(keys: k, deviceId: 'two', tcpPort: 2222);
    await d1.start(keys: k, deviceId: 'one', tcpPort: 1111);
    // d1's first beacon reaches d2, whose unicast reply reaches d1 at once.
    await until(() => seen1.isNotEmpty && seen2.isNotEmpty, what: 'sightings');
    expect(seen1.first.deviceId, 'two');
    expect(seen1.first.tcpPort, 2222);
    expect(seen1.first.address, lo);
    expect(seen2.first.deviceId, 'one');
    expect(seen2.first.tcpPort, 1111);
    await d1.stop();
    await d2.stop();
  });

  test('UdpLanDiscovery ignores stale (replayed) beacons', () async {
    final proof = randomBytes(32);
    final k = await LanKeys.derive(ns, proof);
    final p1 = await freeUdpPort();
    final d1 = UdpLanDiscovery(port: p1, bindAddress: lo, targets: const []);
    final seen = <LanSighting>[];
    d1.sightings.listen(seen.add);
    await d1.start(keys: k, deviceId: 'one', tcpPort: 1);
    final s = await RawDatagramSocket.bind(lo, 0);
    final old = DateTime.now().subtract(const Duration(minutes: 10));
    s.send(
      await sealBeacon(
        k,
        LanBeacon(
          deviceId: 'old',
          tcpPort: 5,
          sentAtMs: Int64(old.millisecondsSinceEpoch),
        ),
      ),
      lo,
      p1,
    );
    s.send(
      await sealBeacon(
        k,
        LanBeacon(
          deviceId: 'fresh',
          tcpPort: 5,
          sentAtMs: Int64(DateTime.now().millisecondsSinceEpoch),
        ),
      ),
      lo,
      p1,
    );
    await until(() => seen.isNotEmpty, what: 'fresh beacon');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(seen.map((e) => e.deviceId), ['fresh']);
    s.close();
    await d1.stop();
  });
}
