import 'dart:async';
import 'dart:typed_data';

import 'package:buffer_core/src/bt/bt_transport.dart';
import 'package:buffer_core/src/crypto/signing.dart' show SignatureStatus;
import 'package:buffer_core/src/files/file_io.dart';
import 'package:buffer_core/src/files/models.dart';
import 'package:buffer_core/src/lan/lan_peers.dart';
import 'package:buffer_core/src/lan/lan_transport.dart';
import 'package:buffer_core/src/lan/peer_transport.dart';
import 'package:buffer_core/src/storage/stores.dart';
import 'package:buffer_core/src/sync/sync_engine.dart';
import 'package:buffer_core/src/gen/buffer/v1/common.pbenum.dart' show Platform;
import 'package:buffer_core/src/telemetry/instrumentation.dart';
import 'package:buffer_core/src/telemetry/telemetry.dart';
import 'package:test/test.dart';

import '../support/blackhole_proxy.dart';
import '../support/fake/fake_server.dart';
import '../support/fake_ble.dart';
import '../support/harness.dart';
import '../support/lan.dart';

Future<void> until(bool Function() c, {String what = 'condition'}) async {
  final sw = Stopwatch()..start();
  while (!c()) {
    if (sw.elapsed > const Duration(seconds: 8)) fail('timeout: $what');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

Uint8List bytes(int n, [int seed = 1]) =>
    Uint8List.fromList([for (var i = 0; i < n; i++) (i * 31 + seed) & 0xff]);

class MemSource implements FileSource {
  MemSource(this.bytes);
  final Uint8List bytes;
  @override
  String get name => 'note.txt';
  @override
  String get mime => 'text/plain';
  @override
  int get mtimeMs => 0;
  @override
  int get size => bytes.length;
  @override
  Stream<List<int>> openRead() => Stream.value(bytes);
}

/// Records sealed clips instead of delivering them.
class CaptureSink implements PeerClipSink {
  final clips = <PeerClip>[];
  @override
  bool get isActive => true;
  @override
  Future<int> deliver(PeerClip clip) async {
    clips.add(clip);
    return 0;
  }
}

/// Bluetooth cap in these tests (bytes).
const btCap = 150;

BtOptions btOptions() => const BtOptions(
  maxPayloadBytes: btCap,
  peerTimeout: Duration(seconds: 3),
  connectTimeout: Duration(seconds: 1),
  retryDelay: Duration(milliseconds: 10),
  handshakeTimeout: Duration(seconds: 2),
  transferTimeout: Duration(seconds: 5),
  fileIdleTimeout: Duration(seconds: 2),
  fileFirstFrameTimeout: Duration(seconds: 5),
  linger: Duration(milliseconds: 200),
);

void main() {
  late FakeBufferServer server;
  late BlackholeProxy proxy;
  late TestDevice a, b;
  late FakeBleNetwork air;
  final lans = <LanPeers>[];

  setUp(() async {
    server = FakeBufferServer();
    await server.addNamespace('family', 'pw');
    await server.start();
    proxy = BlackholeProxy(server.port);
    await proxy.start();
    a = TestDevice(server, name: 'A', port: proxy.port)..wireFiles();
    b = TestDevice(server, name: 'B', port: proxy.port)..wireFiles();
    await a.loginAndKeys();
    await b.loginAndKeys();
    await a.keys.sweep();
    await b.keys.syncEnvelopes();
    await a.keys.refreshDevices();
    await b.keys.refreshDevices();
    air = FakeBleNetwork();
  });
  tearDown(() async {
    for (final l in lans) {
      await l.dispose();
    }
    lans.clear();
    await a.close();
    await b.close();
    await proxy.stop();
    await server.stop();
  });

  Future<void> online(TestDevice d) async {
    d.sync.start();
    await until(
      () => d.sync.connection == ConnectionStatus.online,
      what: 'online',
    );
  }

  Future<void> offline() async {
    await proxy.stop();
    await until(
      () =>
          a.sync.connection != ConnectionStatus.online &&
          b.sync.connection != ConnectionStatus.online,
      what: 'offline',
    );
  }

  LanTransport lanOf(LanPeers l) =>
      l.transports.whereType<LanTransport>().single;
  BtTransport btOf(LanPeers l) => l.transports.whereType<BtTransport>().single;

  /// LAN + Bluetooth on both devices; [lan] / [bt] false switches that
  /// transport off on both.
  Future<(LanPeers, LanPeers)> pair({bool lan = true, bool bt = true}) async {
    final pa = await freeUdpPort();
    final pb = await freeUdpPort();
    LanPeers make(TestDevice d, int port, int peer, String addr) => LanPeers(
      auth: d.auth,
      keys: d.keys,
      sync: d.sync,
      files: d.files,
      transports: [
        LanTransport(options: loopbackLan(port, [peer])),
        BtTransport(radio: air.radio(addr), options: btOptions()),
      ],
    );
    final la = make(a, pa, pb, 'AA');
    final lb = make(b, pb, pa, 'BB');
    lans.addAll([la, lb]);
    for (final l in [la, lb]) {
      await l.setTransportEnabled('lan', lan);
      await l.setTransportEnabled('bt', bt);
      await l.setActive(true);
    }
    await until(
      () =>
          la.status.lanPeers == (lan ? 1 : 0) &&
          lb.status.lanPeers == (lan ? 1 : 0) &&
          la.status.bluetoothPeers == (bt ? 1 : 0) &&
          lb.status.bluetoothPeers == (bt ? 1 : 0),
      what: 'peers found',
    );
    expect(la.status.peers, lan || bt ? 1 : 0);
    expect(la.status.bluetoothActive, bt);
    return (la, lb);
  }

  List<ClipAddedEvent> addedOn(TestDevice d) {
    final out = <ClipAddedEvent>[];
    d.sync.events.listen((e) {
      if (e is ClipAddedEvent) out.add(e);
    });
    return out;
  }

  test('LAN and Bluetooth reachable: the clip goes over the LAN', () async {
    final (la, lb) = await pair();
    await online(a);
    await online(b);
    final added = addedOn(b);
    await offline();
    await a.sync.pushClip(ClipPayload.text('hi'));
    await until(() => added.isNotEmpty, what: 'on B');
    await until(() => la.lastClipRoute.isNotEmpty, what: 'acked');
    expect(la.lastClipRoute[b.auth.deviceId!], 'lan');
    expect(lanOf(lb).acceptedConnections, 1);
    expect(btOf(lb).acceptedConnections, 0);
    expect(added.single.item.payload!.text, 'hi');
  });

  test('only Bluetooth: the clip goes over Bluetooth; the server copy later '
      'is merged without a second announcement', () async {
    final (la, lb) = await pair(lan: false);
    await online(a);
    final added = addedOn(b);
    // B is not connected to the server yet: only the Bluetooth copy
    // reaches it now.
    await a.sync.pushClip(ClipPayload.text('über BT'));
    await until(() => added.isNotEmpty, what: 'on B');
    await until(() => la.lastClipRoute.isNotEmpty, what: 'acked');
    expect(la.lastClipRoute[b.auth.deviceId!], 'bt');
    expect(btOf(lb).acceptedConnections, 1);
    expect(added.single.item.payload!.text, 'über BT');
    expect(added.single.item.signature, SignatureStatus.verified);
    // B connects: the server's copy (same clip id) is merged silently.
    await online(b);
    await until(
      () => b.sync.history
          .where((h) => h.id == added.single.item.id)
          .any((h) => h.info.hasReceivedAt()),
      what: 'server copy merged on B',
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(added, hasLength(1));
  });

  test('LAN unreachable for the peer: falls back to Bluetooth', () async {
    final (la, lb) = await pair();
    await online(a);
    await online(b);
    final added = addedOn(b);
    await offline();
    // Telemetry counts per carrier: the LAN attempt failed, BT took it.
    final t = Telemetry(
      kv: InMemoryKvStore(),
      info: const TelemetryClientInfo(
        platform: Platform.PLATFORM_LINUX,
        appVersion: '1.6.0',
      ),
    );
    a.sync.peers = CountingPeerClipSink(la, t);
    // B's TCP receiver goes away; A still believes the beacon.
    await lanOf(lb).stop();
    await a.sync.pushClip(ClipPayload.text('fallback'));
    await until(() => added.isNotEmpty, what: 'on B');
    // The route is recorded on A after B's ack, which can trail B's event.
    await until(() => la.lastClipRoute.isNotEmpty, what: 'acked');
    expect(la.lastClipRoute[b.auth.deviceId!], 'bt');
    await until(() => t.counters.length == 2, what: 'counted');
    expect(t.counters, {
      ('lan_delivery', 'failed'): 1,
      ('bt_delivery', 'ok'): 1,
    });
    await t.dispose();
  });

  test('neither transport: the server delivers (once)', () async {
    final (la, _) = await pair(lan: false, bt: false);
    expect(la.isActive, isFalse);
    await online(a);
    await online(b);
    final added = addedOn(b);
    await a.sync.pushClip(ClipPayload.text('server only'));
    await until(() => added.isNotEmpty, what: 'on B');
    expect(la.lastClipRoute, isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(added, hasLength(1));
  });

  test(
    'clip over the Bluetooth cap with only Bluetooth: never over BT',
    () async {
      final (la, lb) = await pair(lan: false);
      await online(a);
      await online(b);
      final added = addedOn(b);
      final text = 'x' * (btCap + 1);
      await a.sync.pushClip(ClipPayload.text(text));
      await until(() => added.isNotEmpty, what: 'on B (server)');
      expect(
        added.single.item.info.header.plaintextSize.toInt(),
        greaterThan(btCap),
      );
      expect(la.lastClipRoute, isEmpty);
      expect(btOf(lb).acceptedConnections, 0);
      expect(air.links, isEmpty);
    },
  );

  test('one ClipAddedEvent for a clip arriving over LAN, Bluetooth and the '
      'server', () async {
    final (la, _) = await pair();
    await online(a);
    // A seals once (as for every delivery) — captured, then sent by hand
    // over each carrier.
    final sink = CaptureSink();
    a.sync.peers = sink;
    final added = addedOn(b);
    await a.sync.pushClip(ClipPayload.text('everywhere'));
    final clip = sink.clips.single;
    expect(
      await lanOf(la).sendClip(b.auth.deviceId!, clip),
      LanAckStatus.LAN_ACK_STATUS_ACCEPTED,
    );
    expect(
      await btOf(la).sendClip(b.auth.deviceId!, clip),
      LanAckStatus.LAN_ACK_STATUS_DUPLICATE,
    );
    await online(b); // the server's copy (listed / ClipAdded)
    await until(
      () =>
          b.sync.history.any((h) => h.id == clip.id && h.info.hasReceivedAt()),
      what: 'server metadata merged',
    );
    expect(
      await btOf(la).sendClip(b.auth.deviceId!, clip),
      LanAckStatus.LAN_ACK_STATUS_DUPLICATE,
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(added, hasLength(1));
    expect(b.sync.history.where((h) => h.id == clip.id), hasLength(1));
  });

  group('files', () {
    Future<FileItem> announcedOnB(Uint8List data) async {
      await until(() => a.files.state.supported == true, what: 'A listed');
      await until(() => b.files.state.supported == true, what: 'B listed');
      final events = <FileEvent>[];
      b.files.events.listen(events.add);
      await offline();
      unawaited(
        a.files.upload(MemSource(data)).then((_) {}, onError: (Object _) {}),
      );
      await until(
        () => events.whereType<FileAddedEvent>().isNotEmpty,
        what: 'announced on B',
      );
      return events.whereType<FileAddedEvent>().single.item;
    }

    test(
      'small file, only Bluetooth: downloaded from A over Bluetooth',
      () async {
        final (la, _) = await pair(lan: false);
        await online(a);
        await online(b);
        final data = bytes(btCap - 10);
        final item = await announcedOnB(data);
        final path = await b.files.download(item.id);
        expect(b.fileStorage.files[path], data);
        final done = b.files.state.byId(item.id)!;
        expect(done.transfer!.local, isTrue);
        expect(done.signature, SignatureStatus.verified);
        expect(btOf(la).fileChunksSent, item.info.header.chunkCount);
      },
    );

    test('file over the Bluetooth cap: never pulled over Bluetooth, the '
        'server serves it', () async {
      final (la, lb) = await pair(lan: false);
      await online(a);
      await online(b);
      final data = bytes(btCap + 50);
      await until(() => a.files.state.supported == true, what: 'A listed');
      final up = await a.files.upload(MemSource(data));
      await until(() => b.files.state.byId(up.id) != null, what: 'listed on B');
      final linksBefore = air.links.length;
      final path = await b.files.download(up.id);
      expect(b.fileStorage.files[path], data);
      expect(b.files.state.byId(up.id)!.transfer!.local, isFalse);
      expect(btOf(la).fileChunksSent, 0);
      expect(btOf(lb).fileChunksSent, 0);
      // No Bluetooth link was opened for the download.
      expect(air.links.length, linksBefore);
      expect(server.calls.where((m) => m == 'Download'), isNotEmpty);
    });

    test(
      'LAN reachable: the file comes over the LAN even when small',
      () async {
        final (la, _) = await pair();
        await online(a);
        await online(b);
        final data = bytes(btCap - 10);
        final item = await announcedOnB(data);
        await b.files.download(item.id);
        expect(lanOf(la).fileChunksSent, item.info.header.chunkCount);
        expect(btOf(la).fileChunksSent, 0);
      },
    );
  });
}
