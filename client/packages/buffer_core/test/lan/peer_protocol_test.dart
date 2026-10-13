import 'dart:async';
import 'dart:typed_data';

import 'package:buffer_core/crypto.dart';
import 'package:buffer_core/src/bt/ble_carrier.dart';
import 'package:buffer_core/src/crypto/bytes.dart' show u32;
import 'package:buffer_core/src/gen/buffer/v1/lan.pb.dart';
import 'package:buffer_core/src/lan/framing.dart';
import 'package:buffer_core/src/lan/lan_crypto.dart';
import 'package:buffer_core/src/lan/peer_protocol.dart';
import 'package:buffer_core/src/lan/peer_transport.dart';
import 'package:test/test.dart';

import '../support/fake_ble.dart';
import '../support/peer_nodes.dart';

/// The session protocol is carrier independent: the same tests run over an
/// in-memory byte pipe and over the Bluetooth link layer (fake GATT).
typedef CarrierPair =
    Future<(PeerCarrier client, PeerCarrier server)> Function();

Future<(PeerCarrier, PeerCarrier)> memoryPair() async => MemoryCarrier.pair();

CarrierPair blePair({int mtuA = 185, int mtuB = 185}) => () async {
  final net = FakeBleNetwork();
  final a = net.radio('A', mtu: mtuA);
  final b = net.radio('B', mtu: mtuB);
  await b.startAdvertising(Uint8List(16));
  final incoming = b.incoming.first;
  final central = await a.connect('B', timeout: const Duration(seconds: 1));
  final peripheral = await incoming;
  return (
    BleCarrier(central) as PeerCarrier,
    BleCarrier(peripheral) as PeerCarrier,
  );
};

/// Serves one session on [s] and closes it afterwards (as transports do).
Future<void> serve(PeerProtocol p, PeerCarrier s) =>
    p.serve(s).whenComplete(s.destroy);

void main() {
  late PeerNode a, b;
  late PeerProtocol pa, pb;

  setUp(() async {
    final pk = randomBytes(32);
    a = await PeerNode.create('dev-a', pk);
    b = await PeerNode.create('dev-b', pk);
    PeerNode.link([a, b]);
    pa = PeerProtocol();
    pb = PeerProtocol();
    pa.attach(a.context(), await LanKeys.derive(peerNs, a.proofKey));
    pb.attach(b.context(), await LanKeys.derive(peerNs, b.proofKey));
  });

  final carriers = <String, CarrierPair>{
    'memory': memoryPair,
    'ble mtu 23': blePair(mtuA: 23, mtuB: 23),
    'ble mtu 185/517': blePair(mtuA: 185, mtuB: 517),
    'ble mtu 517': blePair(mtuA: 517, mtuB: 517),
  };

  group('sealed hellos (Bluetooth)', () {
    bool contains(List<int> hay, List<int> needle) {
      outer:
      for (var i = 0; i + needle.length <= hay.length; i++) {
        for (var j = 0; j < needle.length; j++) {
          if (hay[i + j] != needle[j]) continue outer;
        }
        return true;
      }
      return false;
    }

    Future<(LanAckStatus?, List<int>)> run(bool sealA, bool sealB) async {
      final qa = PeerProtocol(options: PeerProtocolOptions(sealHellos: sealA));
      final qb = PeerProtocol(options: PeerProtocolOptions(sealHellos: sealB));
      qa.attach(a.context(), await LanKeys.derive(peerNs, a.proofKey));
      qb.attach(b.context(), await LanKeys.derive(peerNs, b.proofKey));
      final (c, s) = MemoryCarrier.pair();
      final wire = <int>[];
      List<int> tap(List<int> x) {
        wire.addAll(x);
        return x;
      }

      c.tamper = tap;
      s.tamper = tap;
      final served = serve(qb, s);
      LanAckStatus? ack;
      try {
        ack = await qa.request(
          () async => c,
          b.id,
          PeerProtocol.clipFrames(fakePeerClip(a.id, size: 100)),
        );
      } on Object {
        ack = null;
      }
      await served;
      return (ack, wire);
    }

    test('identities are not on the wire; the clip is delivered', () async {
      final (ack, wire) = await run(true, true);
      expect(ack, LanAckStatus.LAN_ACK_STATUS_ACCEPTED);
      for (final secret in [
        a.pub,
        b.pub,
        Uint8List.fromList(a.id.codeUnits),
        Uint8List.fromList(b.id.codeUnits),
      ]) {
        expect(contains(wire, secret), isFalse);
      }
      // Plain hellos (LAN) do carry them.
      final (ack2, plain) = await run(false, false);
      expect(ack2, LanAckStatus.LAN_ACK_STATUS_ACCEPTED);
      expect(contains(plain, a.pub), isTrue);
    });

    test('a sealed and a plain side do not talk', () async {
      expect((await run(true, false)).$1, isNull);
      expect((await run(false, true)).$1, isNull);
    });

    test('a non-member cannot open a sealed hello', () async {
      final keys = await LanKeys.derive(peerNs, a.proofKey);
      final other = await LanKeys.derive(peerNs, randomBytes(32));
      final hello = LanHello(deviceId: 'dev-a', staticPublicKey: a.pub);
      final sealed = await sealHello(
          await helloSealKey(keys), LanRole.client, hello);
      expect(
        (await openSealedHello(await helloSealKey(keys), LanRole.client,
                sealed))
            .deviceId,
        'dev-a',
      );
      await expectLater(
        openSealedHello(await helloSealKey(other), LanRole.client, sealed),
        throwsA(isA<LanHandshakeException>()),
      );
      // Bound to the role: a client hello is no server hello.
      await expectLater(
        openSealedHello(await helloSealKey(keys), LanRole.server, sealed),
        throwsA(isA<LanHandshakeException>()),
      );
    });
  });

  for (final MapEntry(key: name, value: pair) in carriers.entries) {
    group('over $name', () {
      test('handshake + clip: delivered intact, acked', () async {
        final (c, s) = await pair();
        final served = serve(pb, s);
        final clip = fakePeerClip(a.id, size: 3000, chunkSize: 1000);
        final ack = await pa.request(
          () async => c,
          b.id,
          PeerProtocol.clipFrames(clip),
        );
        await served;
        expect(ack, LanAckStatus.LAN_ACK_STATUS_ACCEPTED);
        expect(b.received, hasLength(1));
        final (from, got) = b.received.single;
        expect(from, a.id);
        expect(got.header, clip.header);
        expect(
          [for (final x in got.chunks) x.ciphertext],
          [for (final x in clip.chunks) x.ciphertext],
        );
        expect(got.signature, clip.signature);
        expect(pb.acceptedConnections, 1);
      });

      test('file announce and file download (from a chunk)', () async {
        final file = fakeFile(b.id, size: 10000, chunkSize: 4096);
        final id = file.first.info.header.fileId;
        b.files[id] = file;
        var (c, s) = await pair();
        unawaited(serve(pb, s));
        final ack = await pa.request(
          () async => c,
          b.id,
          PeerProtocol.announceFrames(file.first.info),
        );
        // b answers the announcement of a file whose sender is b itself as
        // REJECTED (sender ≠ authenticated peer a).
        expect(ack, LanAckStatus.LAN_ACK_STATUS_REJECTED);

        (c, s) = await pair();
        unawaited(serve(pb, s));
        final got = await pa.openFile(() async => c, b.id, id, 1).toList();
        expect(got.first.info.header, file.first.info.header);
        expect(
          [
            for (final m in got.skip(1))
              if (m.hasChunk()) m.chunk.index,
          ],
          [1, 2],
        );
        expect(got.last.hasSignature(), isTrue);
        expect(pb.fileChunksSent, 2);
      });
    });
  }

  test(
    'file over the carrier cap: requester refuses, holder refuses',
    () async {
      final file = fakeFile(b.id, size: 5000);
      final id = file.first.info.header.fileId;
      b.files[id] = file;
      // Requester-side cap.
      final capped = PeerProtocol(
        options: const PeerProtocolOptions(maxFileBytes: 4000),
      )..attach(a.context(), await LanKeys.derive(peerNs, a.proofKey));
      var (c, s) = MemoryCarrier.pair();
      unawaited(serve(pb, s));
      await expectLater(
        capped.openFile(() async => c, b.id, id, 0).toList(),
        throwsA(isA<PeerFileUnavailable>()),
      );
      // Holder-side cap: answers REJECTED before sending any chunk.
      final cappedB = PeerProtocol(
        options: const PeerProtocolOptions(maxFileBytes: 4000),
      )..attach(b.context(), await LanKeys.derive(peerNs, b.proofKey));
      (c, s) = MemoryCarrier.pair();
      unawaited(serve(cappedB, s));
      await expectLater(
        pa.openFile(() async => c, b.id, id, 0).toList(),
        throwsA(
          isA<PeerFileUnavailable>().having(
            (e) => e.reason,
            'reason',
            'LAN_ACK_STATUS_REJECTED',
          ),
        ),
      );
      expect(cappedB.fileChunksSent, 0);
    },
  );

  test('non-member (other proof key) cannot complete the handshake', () async {
    final x = await PeerNode.create('dev-x', randomBytes(32));
    x.members[b.id] = b.pub;
    b.members[x.id] = x.pub; // even if listed: no namespace key, no hello
    final px = PeerProtocol()
      ..attach(x.context(), await LanKeys.derive(peerNs, x.proofKey));
    final (c, s) = MemoryCarrier.pair();
    final served = serve(pb, s);
    await expectLater(
      px.request(
        () async => c,
        b.id,
        PeerProtocol.clipFrames(fakePeerClip(x.id)),
      ),
      throwsA(anything),
    );
    await served;
    expect(pb.rejectedHandshakes, 1);
    expect(b.received, isEmpty);
  });

  test(
    'member device not authorized (revoked / unknown) is rejected',
    () async {
      b.members.remove(a.id);
      final (c, s) = MemoryCarrier.pair();
      final served = serve(pb, s);
      await expectLater(
        pa.request(
          () async => c,
          b.id,
          PeerProtocol.clipFrames(fakePeerClip(a.id)),
        ),
        throwsA(anything),
      );
      await served;
      expect(pb.rejectedHandshakes, 1);
    },
  );

  test('client expecting another device aborts', () async {
    final (c, s) = MemoryCarrier.pair();
    unawaited(serve(pb, s));
    await expectLater(
      pa.request(
        () async => c,
        'dev-other',
        PeerProtocol.clipFrames(fakePeerClip(a.id)),
      ),
      throwsA(isA<LanHandshakeException>()),
    );
  });

  test('tampered hello is rejected', () async {
    final (c, s) = MemoryCarrier.pair();
    var n = 0;
    c.tamper = (bytes) {
      n++;
      if (n != 1) return bytes;
      final t = Uint8List.fromList(bytes);
      t[t.length - 1] ^= 1; // inside the MAC
      return t;
    };
    final served = serve(pb, s);
    await expectLater(
      pa.request(
        () async => c,
        b.id,
        PeerProtocol.clipFrames(fakePeerClip(a.id)),
      ),
      throwsA(anything),
    );
    await served;
    expect(pb.rejectedHandshakes, 1);
  });

  test('tampered frame after the handshake drops the session', () async {
    final (c, s) = MemoryCarrier.pair();
    var n = 0;
    c.tamper = (bytes) {
      n++;
      if (n != 4) return bytes; // hello, finish, info, first chunk ←
      final t = Uint8List.fromList(bytes);
      t[t.length - 3] ^= 0x40;
      return t;
    };
    final served = serve(pb, s);
    await expectLater(
      pa.request(
        () async => c,
        b.id,
        PeerProtocol.clipFrames(fakePeerClip(a.id, size: 100)),
      ),
      throwsA(anything),
    );
    await served;
    expect(pb.acceptedConnections, 1); // handshake was fine
    expect(b.received, isEmpty);
  });

  test('replayed client hello is rejected', () async {
    final (c1, s1) = MemoryCarrier.pair();
    final hellos = <List<int>>[];
    c1.tamper = (bytes) {
      hellos.add(bytes);
      return bytes;
    };
    unawaited(serve(pb, s1));
    await pa.request(
      () async => c1,
      b.id,
      PeerProtocol.clipFrames(fakePeerClip(a.id)),
    );
    // Replay the first hello on a new session.
    final (c2, s2) = MemoryCarrier.pair();
    final served = serve(pb, s2);
    c2.add(hellos.first);
    final r = FrameReader(c2.input);
    await expectLater(
      r.next(maxBytes: maxHandshakeFrame, timeout: const Duration(seconds: 2)),
      throwsA(isA<FrameEofException>()),
    );
    await served;
    expect(pb.rejectedHandshakes, 1);
  });

  test('clip over the size limit is REJECTED; oversized frame drops', () async {
    b.maxClip = 50;
    var (c, s) = MemoryCarrier.pair();
    unawaited(serve(pb, s));
    expect(
      await pa.request(
        () async => c,
        b.id,
        PeerProtocol.clipFrames(fakePeerClip(a.id, size: 51)),
      ),
      LanAckStatus.LAN_ACK_STATUS_REJECTED,
    );
    expect(b.received, isEmpty);

    // A length prefix above the limit closes before the body is read.
    (c, s) = MemoryCarrier.pair();
    final served = serve(pb, s);
    final conn = await pa.connect(c, b.id);
    c.add(u32(64 << 20));
    await expectLater(
      conn.receive(maxBytes: maxMetaFrame, timeout: const Duration(seconds: 2)),
      throwsA(isA<FrameEofException>()),
    );
    await served;
    await conn.close();
  });
}
