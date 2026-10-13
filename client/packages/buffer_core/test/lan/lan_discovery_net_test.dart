import 'dart:convert';
import 'dart:io';

import 'package:buffer_core/crypto.dart';
import 'package:buffer_core/src/lan/lan_address_book.dart';
import 'package:buffer_core/src/lan/lan_discovery.dart';
import 'package:buffer_core/src/lan/lan_transport.dart';
import 'package:buffer_core/src/lan/net_interfaces.dart';
import 'package:buffer_core/src/lan/peer_transport.dart';
import 'package:buffer_core/src/storage/stores.dart';
import 'package:test/test.dart';

import '../support/lan.dart';
import '../support/peer_nodes.dart';

final lo = InternetAddress.loopbackIPv4;

Ipv4Interface iface(
  String name,
  String addr,
  int? prefix, {
  bool p2p = false,
  bool loopback = false,
}) => Ipv4Interface(
  name: name,
  address: InternetAddress(addr).rawAddress,
  prefixLength: prefix,
  pointToPoint: p2p,
  loopback: loopback,
);

/// Loopback LAN without broadcast: beacons go only to remembered peers.
LanOptions unicastOnly(int port) => LanOptions(
  discoveryPort: port,
  bindAddress: lo,
  beaconTargets: const [],
  beaconInterval: const Duration(milliseconds: 100),
  peerTimeout: const Duration(seconds: 3),
  connectTimeout: const Duration(seconds: 2),
  handshakeTimeout: const Duration(seconds: 2),
  transferTimeout: const Duration(seconds: 5),
);

void main() {
  group('directed broadcast', () {
    test('from address and prefix', () {
      List<int>? b(String a, int p) =>
          ipv4Broadcast(InternetAddress(a).rawAddress, p);
      expect(b('172.20.10.2', 28), [172, 20, 10, 15]); // iPhone hotspot
      expect(b('192.168.1.37', 24), [192, 168, 1, 255]);
      expect(b('10.1.2.3', 8), [10, 255, 255, 255]);
      expect(b('172.29.37.33', 21), [172, 29, 39, 255]);
      expect(b('192.168.43.100', 23), [192, 168, 43, 255]);
      expect(b('10.0.0.1', 30), [10, 0, 0, 3]);
      expect(b('10.0.0.1', 31), isNull);
      expect(b('10.0.0.1', 32), isNull);
    });

    test('prefix from netmask', () {
      expect(prefixFromNetmask([255, 255, 255, 240]), 28);
      expect(prefixFromNetmask([255, 255, 255, 0]), 24);
      expect(prefixFromNetmask([255, 255, 248, 0]), 21);
      expect(prefixFromNetmask([0, 0, 0, 0]), 0);
      expect(prefixFromNetmask([255, 255, 255, 255]), 32);
      expect(prefixFromNetmask([255, 0, 255, 0]), isNull);
    });

    test('interface filtering: no loopback, link-local, tunnels, p2p', () {
      final ifs = [
        iface('lo0', '127.0.0.1', 8, loopback: true),
        iface('en0', '172.20.10.2', 28),
        iface('utun3', '10.8.0.2', 24), // VPN (named)
        iface('tun0', '10.9.0.2', 24),
        iface('wg0', '10.10.0.2', 24),
        iface('ppp0', '10.11.0.2', 24),
        iface('vpn-x', '10.12.0.2', 32, p2p: true), // VPN (flag)
        iface('en5', '169.254.3.4', 16), // link-local
        iface('eth1', '192.168.1.37', null), // unknown netmask: /24
        iface('wlan0', '192.168.1.40', 24), // same subnet: once
      ];
      expect(isBroadcastCandidate(ifs[1]), isTrue);
      for (final i in [0, 2, 3, 4, 5, 6, 7]) {
        expect(isBroadcastCandidate(ifs[i]), isFalse, reason: ifs[i].name);
      }
      expect(directedBroadcasts(ifs), [
        [172, 20, 10, 15],
        [192, 168, 1, 255],
      ]);
    });

    test('this host: getifaddrs works and targets are sane', () async {
      final ifs = await listIpv4Interfaces();
      if (Platform.isMacOS || Platform.isLinux) {
        expect(ifs.where((i) => i.loopback), isNotEmpty);
        expect(ifs.every((i) => i.prefixLength != null), isTrue);
      }
      final t = await broadcastTargets(47390);
      expect(t.first.address.address, '255.255.255.255');
      for (final e in t) {
        expect(e.address.rawAddress.first, isNot(127));
      }
    });
  });

  group('LanAddressBook', () {
    test('bounded, newest first, expiring, persisted per key', () async {
      var now = DateTime(2026, 10, 1);
      final store = InMemorySecureStore();
      final book = LanAddressBook(
        store: store,
        storeKey: 'lan.peers.ns1',
        maxEntries: 3,
        clock: () => now,
      );
      await book.load();
      for (var i = 0; i < 5; i++) {
        now = now.add(const Duration(minutes: 1));
        book.remember(
          'dev-$i',
          LanEndpoint(InternetAddress('10.0.0.$i'), 47390),
        );
      }
      expect(book.deviceIds.toSet(), {'dev-2', 'dev-3', 'dev-4'});
      expect(book.endpoints.first.address.address, '10.0.0.4');
      // IPv6 and junk are ignored.
      book.remember('dev-6', LanEndpoint(InternetAddress('::1'), 47390));
      expect(book.deviceIds, isNot(contains('dev-6')));
      await book.flush();
      final raw = jsonDecode((await store.read('lan.peers.ns1'))!) as List;
      expect(raw, hasLength(3));

      final again = LanAddressBook(
        store: store,
        storeKey: 'lan.peers.ns1',
        clock: () => now,
      );
      await again.load();
      expect(again.endpoints.map((e) => e.address.address).toSet(), {
        '10.0.0.2',
        '10.0.0.3',
        '10.0.0.4',
      });
      // A week later they are gone.
      now = now.add(const Duration(days: 7, minutes: 1));
      expect(again.endpoints, isEmpty);
      // Other namespace key: separate.
      final other = LanAddressBook(store: store, storeKey: 'lan.peers.ns2');
      await other.load();
      expect(other.endpoints, isEmpty);
    });

    test('corrupt stored value: starts empty', () async {
      final store = InMemorySecureStore();
      await store.write('k', '{not json');
      final book = LanAddressBook(store: store, storeKey: 'k');
      await book.load();
      expect(book.endpoints, isEmpty);
    });
  });

  group('unicast beacons to remembered peers', () {
    late PeerNode a, b;
    final transports = <LanTransport>[];
    setUp(() async {
      final pk = randomBytes(32);
      a = await PeerNode.create('dev-a', pk);
      b = await PeerNode.create('dev-b', pk);
      PeerNode.link([a, b]);
    });
    tearDown(() async {
      for (final t in transports) {
        await t.dispose();
      }
      transports.clear();
    });

    test('no broadcast reaches anyone, a remembered address does', () async {
      final pa = await freeUdpPort();
      final pb = await freeUdpPort();
      // Without memory: nobody is found (broadcast "dropped by the VPN").
      final ta = LanTransport(options: unicastOnly(pa));
      final tb = LanTransport(options: unicastOnly(pb));
      transports.addAll([ta, tb]);
      await ta.start(a.context());
      await tb.start(b.context());
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(ta.peers, isEmpty);
      expect(tb.peers, isEmpty);
      await ta.stop();

      // A remembers where B was: its unicast beacon reaches B, B replies.
      final book = LanAddressBook()..remember(b.id, LanEndpoint(lo, pb));
      final ta2 = LanTransport(options: unicastOnly(pa), addressBook: book);
      transports.add(ta2);
      await ta2.start(a.context());
      await until(
        () => ta2.knows(b.id) && tb.knows(a.id),
        what: 'found by unicast',
      );
      expect(
        await ta2.sendClip(b.id, fakePeerClip(a.id)),
        LanAckStatus.LAN_ACK_STATUS_ACCEPTED,
      );
      // After the authenticated session B remembers A's beacon endpoint
      // too.
      await until(
        () => tb.addressBook.deviceIds.contains(a.id),
        what: 'B learned A',
      );
      expect(tb.addressBook.endpoints.single, LanEndpoint(lo, pa));
    });

    test('an endpoint is remembered only after a handshake', () async {
      final pa = await freeUdpPort();
      final pb = await freeUdpPort();
      final ta = LanTransport(options: loopbackLan(pa, [pb]));
      final tb = LanTransport(options: loopbackLan(pb, [pa]));
      transports.addAll([ta, tb]);
      await ta.start(a.context());
      await tb.start(b.context());
      await until(() => ta.knows(b.id), what: 'found');
      expect(ta.addressBook.endpoints, isEmpty); // beacon alone: no
      await ta.sendClip(b.id, fakePeerClip(a.id));
      expect(ta.addressBook.endpoints.single, LanEndpoint(lo, pb));
    });
  });
}
