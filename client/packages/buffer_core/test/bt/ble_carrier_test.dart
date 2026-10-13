import 'dart:async';
import 'dart:typed_data';

import 'package:buffer_core/crypto.dart';
import 'package:buffer_core/src/bt/ble_carrier.dart';
import 'package:test/test.dart';

import '../support/fake_ble.dart';
import '../support/peer_nodes.dart';

/// A connected pair of fake GATT links (central, peripheral).
Future<(FakeBleLink, FakeBleLink)> linkPair({
  int mtuA = 185,
  int mtuB = 185,
  int? dropAfter,
}) async {
  final net = FakeBleNetwork();
  final a = net.radio('A', mtu: mtuA)..dropLinksAfterPackets = dropAfter;
  final b = net.radio('B', mtu: mtuB);
  await b.startAdvertising(Uint8List(16));
  final incoming = b.incoming.first;
  final central = await a.connect('B', timeout: const Duration(seconds: 1));
  return (central as FakeBleLink, await incoming as FakeBleLink);
}

Future<List<int>> readAll(Stream<List<int>> s) async {
  final out = <int>[];
  await for (final c in s) {
    out.addAll(c);
  }
  return out;
}

void main() {
  for (final (ma, mb) in [
    (23, 23),
    (23, 517),
    (185, 185),
    (247, 517),
    (517, 517),
  ]) {
    test('MTU $ma/$mb: both directions intact, packets within MTU', () async {
      final (la, lb) = await linkPair(mtuA: ma, mtuB: mb);
      final ca = BleCarrier(la);
      final cb = BleCarrier(lb);
      final x = randomBytes(40000);
      final y = randomBytes(17001);
      final gotB = <int>[];
      final gotA = <int>[];
      final subB = cb.input.listen(gotB.addAll);
      final subA = ca.input.listen(gotA.addAll);
      // Several writes of odd sizes.
      for (var o = 0; o < x.length; o += 7777) {
        ca.add(x.sublist(o, o + 7777 > x.length ? x.length : o + 7777));
      }
      cb.add(y);
      await Future.wait([ca.flush(), cb.flush()]);
      await until(() => gotB.length == x.length && gotA.length == y.length);
      expect(gotB, x);
      expect(gotA, y);
      final payload = (ma < mb ? ma : mb) - 3;
      expect(la.maxPacket, payload);
      expect(la.largestPacket, lessThanOrEqualTo(payload));
      expect(lb.largestPacket, lessThanOrEqualTo(payload));
      // Full packets: header byte + payload − 1 data bytes.
      expect(ca.packetsSent, (x.length / (payload - 1)).ceil());
      expect(la.overlappingSends + lb.overlappingSends, 0);
      await subA.cancel();
      await subB.cancel();
      ca.destroy();
      cb.destroy();
    });
  }

  test('flow control: a reader that does not read bounds the buffer', () async {
    final (la, lb) = await linkPair(mtuA: 23, mtuB: 23);
    final ca = BleCarrier(la, window: 8);
    final cb = BleCarrier(lb, window: 8);
    final x = randomBytes(5000); // ~250 packets
    ca.add(x);
    final flushed = ca.flush();
    // Nobody listens on cb.input yet: only the window crosses the link.
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(cb.packetsReceived, 8);
    expect(cb.maxBuffered, lessThanOrEqualTo(8));
    // A paused reader: still bounded.
    final got = <int>[];
    final sub = cb.input.listen(got.addAll)..pause();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(cb.packetsReceived, lessThanOrEqualTo(16));
    sub.resume();
    await flushed;
    await until(() => got.length == x.length);
    expect(got, x);
    expect(cb.maxBuffered, lessThanOrEqualTo(8));
    await sub.cancel();
  });

  test('disconnect mid-transfer: sender fails, receiver sees EOF', () async {
    final (la, lb) = await linkPair(dropAfter: 20);
    final ca = BleCarrier(la);
    final cb = BleCarrier(lb);
    final got = readAll(cb.input);
    ca.add(randomBytes(50000));
    await expectLater(ca.flush(), throwsA(anything));
    final data = await got;
    expect(data.length, lessThan(50000));
    expect(la.isClosed && lb.isClosed, isTrue);
    expect(ca.isClosed && cb.isClosed, isTrue);
  });

  test('link dropped while the reader is paused: buffered data still '
      'delivered, then EOF', () async {
    final (la, lb) = await linkPair(mtuA: 23, mtuB: 23);
    final ca = BleCarrier(la, window: 8);
    final cb = BleCarrier(lb, window: 8);
    final got = <int>[];
    final done = Completer<void>();
    final sub = cb.input.listen(got.addAll, onDone: done.complete)..pause();
    final x = randomBytes(100); // 6 packets: within the window
    ca.add(x);
    await ca.flush();
    await until(() => cb.packetsReceived == ca.packetsSent, what: 'received');
    // The sender disconnects without CLOSE (e.g. after its linger).
    await la.close();
    await until(() => cb.isClosed, what: 'link closed');
    sub.resume();
    await done.future.timeout(const Duration(seconds: 2));
    expect(got, x);
    ca.destroy();
  });

  group('link-layer abuse closes the link', () {
    Future<void> abuse(Uint8List packet) async {
      final (la, lb) = await linkPair();
      final cb = BleCarrier(lb, window: 4);
      final events = <Object>[];
      final done = Completer<void>();
      cb.input.listen((_) {}, onError: events.add, onDone: done.complete);
      // The "central" injects raw packets.
      lb.inject(packet);
      await done.future.timeout(const Duration(seconds: 2));
      expect(events.single, isA<BleLinkProtocolException>());
      await until(() => lb.isClosed && la.isClosed, what: 'link closed');
    }

    test('unknown packet type', () => abuse(Uint8List.fromList([0x7f, 1])));
    test('empty data packet', () => abuse(Uint8List.fromList([0x01])));
    test('oversize packet', () => abuse(Uint8List(maxBlePacket + 1)..[0] = 1));
    test(
      'credit beyond the window',
      () => abuse(Uint8List.fromList([BlePacket.credit, 0, 9])),
    );

    test('data beyond credit', () async {
      final (la, lb) = await linkPair();
      final cb = BleCarrier(lb, window: 4);
      final events = <Object>[];
      final done = Completer<void>();
      // Paused reader: grants nothing back.
      final sub = cb.input.listen(
        (_) {},
        onError: events.add,
        onDone: done.complete,
      )..pause();
      for (var i = 0; i < 5; i++) {
        lb.inject(Uint8List.fromList([BlePacket.data, i]));
      }
      await until(() => la.isClosed, what: 'closed');
      sub.resume();
      await done.future.timeout(const Duration(seconds: 2));
      expect(events.single, isA<BleLinkProtocolException>());
    });
  });

  test('destroy tells the other side (CLOSE): EOF after the data', () async {
    final (la, lb) = await linkPair();
    final ca = BleCarrier(la);
    final cb = BleCarrier(lb);
    final got = readAll(cb.input);
    ca.add([1, 2, 3]);
    await ca.flush();
    ca.closeGracefully();
    expect(await got.timeout(const Duration(seconds: 2)), [1, 2, 3]);
    ca.destroy();
    await until(() => lb.isClosed);
  });
}
