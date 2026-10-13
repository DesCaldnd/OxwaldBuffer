import 'dart:async';
import 'dart:typed_data';

import 'package:buffer_core/api.dart';
import 'package:buffer_core/crypto.dart';
import 'package:buffer_core/src/lan/lan_peers.dart';
import 'package:buffer_core/src/lan/lan_transport.dart';
import 'package:buffer_core/src/lan/peer_transport.dart';
import 'package:buffer_core/src/sync/sync_engine.dart';
import 'package:fixnum/fixnum.dart';
import 'package:grpc/grpc.dart';
import 'package:test/test.dart';

import '../support/blackhole_proxy.dart';
import '../support/fake/fake_server.dart';
import '../support/harness.dart';
import '../support/lan.dart';

Future<void> until(bool Function() c, {String what = 'condition'}) async {
  final sw = Stopwatch()..start();
  while (!c()) {
    if (sw.elapsed > const Duration(seconds: 5)) fail('timeout: $what');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

/// Records sealed clips instead of sending them anywhere.
class CaptureSink implements PeerClipSink {
  final clips = <PeerClip>[];
  Future<void> Function(PeerClip)? onDeliver;
  @override
  bool get isActive => true;
  @override
  Future<int> deliver(PeerClip clip) async {
    clips.add(clip);
    await onDeliver?.call(clip);
    return 1;
  }
}

/// Manually fired timer (sensitive expiry).
class FakeTimer implements Timer {
  FakeTimer(this.duration, this.callback);
  final Duration duration;
  final void Function() callback;
  bool cancelled = false, fired = false;
  void fire() {
    if (cancelled || fired) return;
    fired = true;
    callback();
  }

  @override
  void cancel() => cancelled = true;
  @override
  bool get isActive => !cancelled && !fired;
  @override
  int get tick => fired ? 1 : 0;
}

PeerClip copyClip(
  PeerClip c, {
  List<EncryptedChunk>? chunks,
  ContentSignature? signature,
  bool dropSignature = false,
  ClipHeader? header,
}) => PeerClip(
  info: c.info.deepCopy()..header = header ?? c.header,
  chunks: chunks ?? [for (final x in c.chunks) x.deepCopy()],
  signature: dropSignature ? null : (signature ?? c.signature),
);

void main() {
  late FakeBufferServer server;
  late BlackholeProxy proxy;
  late TestDevice a, b;
  late List<FakeTimer> timersB;
  final lans = <LanPeers>[];

  setUp(() async {
    server = FakeBufferServer();
    await server.addNamespace('family', 'pw');
    await server.start();
    // Clients reach the server through a proxy that can "take it down".
    proxy = BlackholeProxy(server.port);
    await proxy.start();
    timersB = [];
    a = TestDevice(server, name: 'A', port: proxy.port);
    b = TestDevice(server, name: 'B', port: proxy.port)
      ..syncTimer = (d, f) {
        final t = FakeTimer(d, f);
        timersB.add(t);
        return t;
      };
    await a.loginAndKeys();
    await b.loginAndKeys();
    await a.keys.sweep();
    await b.keys.syncEnvelopes();
    // Both know each other (device list cached for offline checks).
    await a.keys.refreshDevices();
    await b.keys.refreshDevices();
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

  /// LAN on both devices (loopback, beacons to each other) until each sees
  /// the other.
  Future<(LanPeers, LanPeers)> lanPair() async {
    final pa = await freeUdpPort();
    final pb = await freeUdpPort();
    final la = LanPeers.lan(
      auth: a.auth,
      keys: a.keys,
      sync: a.sync,
      options: loopbackLan(pa, [pb]),
    );
    final lb = LanPeers.lan(
      auth: b.auth,
      keys: b.keys,
      sync: b.sync,
      options: loopbackLan(pb, [pa]),
    );
    lans.addAll([la, lb]);
    await la.setActive(true);
    await lb.setActive(true);
    await until(
      () => la.status.peers == 1 && lb.status.peers == 1,
      what: 'peers found',
    );
    expect(la.status.active, isTrue);
    return (la, lb);
  }

  List<ClipAddedEvent> addedOn(TestDevice d) {
    final out = <ClipAddedEvent>[];
    d.sync.events.listen((e) {
      if (e is ClipAddedEvent) out.add(e);
    });
    return out;
  }

  HistoryItem? itemOn(TestDevice d, String id) {
    for (final h in d.sync.history) {
      if (h.id == id) return h;
    }
    return null;
  }

  test(
    'server unreachable: push on A reaches B over the LAN, verified, announced once',
    () async {
      await lanPair();
      await online(a);
      await online(b);
      final added = addedOn(b);
      // The server goes away (connections dropped, new ones refused).
      await proxy.stop();
      await until(
        () => a.sync.connection != ConnectionStatus.online,
        what: 'A offline',
      );
      expect(a.sync.signsContent, isTrue);
      final out = await a.sync.pushClip(
        ClipPayload.text('über LAN 🚀 multi-chunk'),
      );
      expect(out.result, PushResult.queued);
      expect(a.sync.queued, isNotNull);
      await until(() => added.isNotEmpty, what: 'ClipAdded on B');
      final item = added.single.item;
      expect(item.status, ClipItemStatus.ready);
      expect(item.payload!.text, 'über LAN 🚀 multi-chunk');
      expect(item.signature, SignatureStatus.verified);
      expect(item.signed, isTrue);
      expect(item.fromSelf, isFalse);
      expect(item.isReplay, isFalse);
      expect(item.canAutoCopy, isTrue);
      expect(item.senderName, 'A');
      expect(item.info.hasReceivedAt(), isFalse);
      expect(item.time, item.info.header.createdAt.toDateTime());
      expect(item.info.header.chunkCount, greaterThan(1));
      expect(b.sync.current!.id, item.id);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(added, hasLength(1));
    },
  );

  test('a device that comes into range later gets the recent clip once',
      () async {
    final (la, lb) = await lanPair();
    await online(a);
    await online(b);
    final added = addedOn(b);
    // B leaves (a phone app in the background), then the server goes away.
    await lb.setActive(false);
    await until(() => la.status.peers == 0, what: 'B gone');
    await proxy.stop();
    await until(
      () => a.sync.connection != ConnectionStatus.online,
      what: 'A offline',
    );
    final out = await a.sync.pushClip(ClipPayload.text('while away'));
    expect(out.result, PushResult.queued);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(added, isEmpty);
    // B is back in range: A catches it up.
    await lb.setActive(true);
    await until(() => added.isNotEmpty, what: 'caught up');
    expect(added.single.item.payload!.text, 'while away');
    expect(added.single.item.signature, SignatureStatus.verified);
    // Acknowledged: not sent again when B reappears.
    await lb.setActive(false);
    await until(() => la.status.peers == 0, what: 'B gone again');
    final tb = lb.transports.single as LanTransport;
    final before = tb.acceptedConnections;
    await lb.setActive(true);
    await until(() => la.status.peers == 1, what: 'B back');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(tb.acceptedConnections, before);
    expect(added, hasLength(1));
  });

  test('queued clip keeps its id: the server later gets the same clip, '
      'B announces it once', () async {
    final sink = CaptureSink();
    a.sync.peers = sink;
    // A offline (Subscribe failing), B online.
    final gate = Completer<void>();
    a.gate = gate.future;
    server.failNext['Subscribe'] = [const GrpcError.unavailable('down')];
    a.sync.start();
    await until(() => a.sync.connection == ConnectionStatus.reconnecting);
    await online(b);
    final added = addedOn(b);
    final out = await a.sync.pushClip(ClipPayload.text('later'));
    expect(out.result, PushResult.queued);
    final sealed = sink.clips.single;
    expect(
      await b.sync.acceptPeerClip(a.auth.deviceId!, sealed),
      LanAckStatus.LAN_ACK_STATUS_ACCEPTED,
    );
    await until(() => added.length == 1, what: 'announced');
    // A comes back: the queued push sends the very same clip id.
    final sent = <SyncEvent>[];
    a.sync.events.listen(sent.add);
    gate.complete();
    await until(
      () => sent.whereType<QueuedPushSentEvent>().isNotEmpty,
      what: 'queued push sent',
    );
    final ns = server.namespaces['family']!;
    expect(ns.clips.single.header.clipId, sealed.id);
    expect(sink.clips, hasLength(1)); // not delivered twice
    // B gets the server's ClipAdded: metadata merged, no second event.
    await until(
      () => itemOn(b, sealed.id)?.info.hasReceivedAt() ?? false,
      what: 'server metadata on B',
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(added, hasLength(1));
    expect(itemOn(b, sealed.id)!.payload!.text, 'later');
  });

  test('server online: LAN first, then server ClipAdded → one event', () async {
    final sink = CaptureSink();
    a.sync.peers = sink;
    await online(a);
    await online(b);
    final added = addedOn(b);
    final lanDone = Completer<void>();
    sink.onDeliver = (c) async {
      await b.sync.acceptPeerClip(a.auth.deviceId!, c);
      lanDone.complete();
    };
    server.onCall = (m) async {
      if (m == 'Push') await lanDone.future;
    };
    final out = await a.sync.pushClip(ClipPayload.text('both ways'));
    expect(out.result, PushResult.sent);
    await until(
      () => itemOn(b, out.clipId!)?.info.hasReceivedAt() ?? false,
      what: 'server ClipAdded merged',
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(added, hasLength(1));
    expect(added.single.item.payload!.text, 'both ways');
    final item = itemOn(b, out.clipId!)!;
    expect(item.status, ClipItemStatus.ready);
    expect(item.signature, SignatureStatus.verified);
  });

  test('server online: server first, LAN later is a duplicate', () async {
    final sink = CaptureSink();
    a.sync.peers = sink;
    await online(a);
    await online(b);
    final added = addedOn(b);
    final out = await a.sync.pushClip(ClipPayload.text('server first'));
    await until(
      () => itemOn(b, out.clipId!)?.status == ClipItemStatus.ready,
      what: 'fetched on B',
    );
    expect(
      await b.sync.acceptPeerClip(a.auth.deviceId!, sink.clips.single),
      LanAckStatus.LAN_ACK_STATUS_DUPLICATE,
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(added, hasLength(1));
  });

  test(
    'server online with real LAN: B gets exactly one ClipAddedEvent',
    () async {
      final (la, lb) = await lanPair();
      await online(a);
      await online(b);
      final added = addedOn(b);
      for (var i = 0; i < 3; i++) {
        final out = await a.sync.pushClip(ClipPayload.text('clip $i'));
        await until(
          () => itemOn(b, out.clipId!)?.info.hasReceivedAt() ?? false,
          what: 'server ClipAdded $i',
        );
        await until(
          () => added.any((e) => e.item.id == out.clipId),
          what: 'event $i',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(added, hasLength(3));
      expect(added.map((e) => e.item.id).toSet(), hasLength(3));
      final tb = lb.transports.single as LanTransport;
      expect(tb.acceptedConnections, 3);
      expect(la.status.peers, 1);
    },
  );

  test('resync drops a peer clip the server confirmed and later deleted, '
      'keeps one not on the server yet', () async {
    final sink = CaptureSink();
    a.sync.peers = sink;
    await online(a);
    final out = await a.sync.pushClip(ClipPayload.text('short-lived'));
    expect(out.result, PushResult.sent);
    final sealed = sink.clips.single;
    expect(
      await b.sync.acceptPeerClip(a.auth.deviceId!, sealed),
      LanAckStatus.LAN_ACK_STATUS_ACCEPTED,
    );
    // B is not subscribed: the server's metadata arrives with a listing.
    await b.sync.resync();
    expect(itemOn(b, sealed.id)!.info.hasReceivedAt(), isTrue);
    // Deleted on the server while B's stream was down (no ClipDeleted).
    await a.sync.deleteClip(sealed.id);
    await b.sync.resync();
    expect(itemOn(b, sealed.id), isNull, reason: 'no zombie clip');

    // A peer clip the server has never seen survives a listing.
    final local = CaptureSink();
    a.sync.peers = local;
    final gate = Completer<void>();
    server.onCall = (m) async {
      if (m == 'Push') await gate.future;
    };
    final pending = a.sync.pushClip(ClipPayload.text('LAN only'));
    await until(() => local.clips.isNotEmpty, what: 'sealed');
    final only = local.clips.single;
    expect(
      await b.sync.acceptPeerClip(a.auth.deviceId!, only),
      LanAckStatus.LAN_ACK_STATUS_ACCEPTED,
    );
    await b.sync.resync();
    expect(itemOn(b, only.id)?.payload?.text, 'LAN only');
    gate.complete();
    await pending;
  });

  group('peer clip validation', () {
    late CaptureSink sink;
    late PeerClip sealed;
    late String aid;

    setUp(() async {
      sink = CaptureSink();
      a.sync.peers = sink;
      aid = a.auth.deviceId!;
      await a.sync.pushClip(ClipPayload.text('validated content, two chunks+'));
      sealed = sink.clips.single;
      // B is not syncing: only the peer path delivers.
    });

    test(
      'tampered chunk is rejected (direct and over the transport)',
      () async {
        final chunks = [for (final c in sealed.chunks) c.deepCopy()];
        chunks.last.ciphertext = Uint8List.fromList(chunks.last.ciphertext)
          ..[0] ^= 1;
        final bad = copyClip(sealed, chunks: chunks);
        final added = addedOn(b);
        expect(
          await b.sync.acceptPeerClip(aid, bad),
          LanAckStatus.LAN_ACK_STATUS_REJECTED,
        );
        final (la, _) = await lanPair();
        expect(await la.deliver(bad), 0);
        expect(itemOn(b, sealed.id), isNull);
        expect(added, isEmpty);
        // The genuine clip is still accepted afterwards.
        expect(await la.deliver(sealed), 1);
        expect(
          itemOn(b, sealed.id)!.payload!.text,
          'validated content, two chunks+',
        );
        await until(() => added.length == 1, what: 'announced');
      },
    );

    test(
      'changed header (AAD) / missing chunk / reordered: rejected',
      () async {
        final h = sealed.header.deepCopy()..mime = 'text/plain; charset=utf-8 ';
        expect(
          await b.sync.acceptPeerClip(aid, copyClip(sealed, header: h)),
          LanAckStatus.LAN_ACK_STATUS_REJECTED,
        );
        expect(
          await b.sync.acceptPeerClip(
            aid,
            copyClip(sealed, chunks: sealed.chunks.sublist(1)),
          ),
          LanAckStatus.LAN_ACK_STATUS_REJECTED,
        );
        expect(
          await b.sync.acceptPeerClip(
            aid,
            copyClip(sealed, chunks: sealed.chunks.reversed.toList()),
          ),
          LanAckStatus.LAN_ACK_STATUS_REJECTED,
        );
        expect(b.sync.history, isEmpty);
      },
    );

    test('delivered by another device than the sender: rejected', () async {
      expect(
        await b.sync.acceptPeerClip(b.auth.deviceId!, sealed),
        LanAckStatus.LAN_ACK_STATUS_REJECTED,
      );
      expect(
        await b.sync.acceptPeerClip('someone-else', sealed),
        LanAckStatus.LAN_ACK_STATUS_REJECTED,
      );
      expect(b.sync.history, isEmpty);
    });

    test('stale or future created_at (replay) rejected', () async {
      b.fakeNow = DateTime.now().add(const Duration(minutes: 30));
      expect(
        await b.sync.acceptPeerClip(aid, sealed),
        LanAckStatus.LAN_ACK_STATUS_REJECTED,
      );
      b.fakeNow = DateTime.now().subtract(const Duration(minutes: 30));
      expect(
        await b.sync.acceptPeerClip(aid, sealed),
        LanAckStatus.LAN_ACK_STATUS_REJECTED,
      );
      b.fakeNow = null;
      expect(
        await b.sync.acceptPeerClip(aid, sealed),
        LanAckStatus.LAN_ACK_STATUS_ACCEPTED,
      );
      expect(
        await b.sync.acceptPeerClip(aid, sealed),
        LanAckStatus.LAN_ACK_STATUS_DUPLICATE,
      );
    });

    test(
      'stripped signature from a signing device: kept but untrusted',
      () async {
        final added = addedOn(b);
        expect(
          await b.sync.acceptPeerClip(
            aid,
            copyClip(sealed, dropSignature: true),
          ),
          LanAckStatus.LAN_ACK_STATUS_ACCEPTED,
        );
        final item = itemOn(b, sealed.id)!;
        expect(item.signature, SignatureStatus.missing);
        expect(item.canAutoCopy, isFalse);
        await until(() => added.isNotEmpty, what: 'announced');
        expect(added.single.item.canAutoCopy, isFalse);
      },
    );

    test('forged signature: untrusted', () async {
      final sig = ContentSignature(
        signature: Uint8List.fromList(sealed.signature!.signature)..[3] ^= 1,
      );
      expect(
        await b.sync.acceptPeerClip(aid, copyClip(sealed, signature: sig)),
        LanAckStatus.LAN_ACK_STATUS_ACCEPTED,
      );
      expect(itemOn(b, sealed.id)!.signature, SignatureStatus.invalid);
      expect(itemOn(b, sealed.id)!.canAutoCopy, isFalse);
    });

    test('larger than the namespace limit: rejected', () async {
      b.sync.limits = b.sync.limits.deepCopy()..maxTextBytes = Int64(8);
      expect(
        await b.sync.acceptPeerClip(aid, sealed),
        LanAckStatus.LAN_ACK_STATUS_REJECTED,
      );
    });
  });

  test(
    'sensitive clip over the LAN: TTL from the authenticated header',
    () async {
      final sink = CaptureSink();
      a.sync.peers = sink;
      final out = await a.sync.pushClip(
        ClipPayload.text('secret'),
        sensitiveTtl: const Duration(seconds: 30),
      );
      expect(out.sensitiveDropped, isFalse);
      final sealed = sink.clips.single;
      final deleted = <ClipDeletedEvent>[];
      b.sync.events.listen((e) {
        if (e is ClipDeletedEvent) deleted.add(e);
      });
      final before = b.auth.serverNow();
      expect(
        await b.sync.acceptPeerClip(a.auth.deviceId!, sealed),
        LanAckStatus.LAN_ACK_STATUS_ACCEPTED,
      );
      final item = itemOn(b, sealed.id)!;
      expect(item.isSensitive, isTrue);
      expect(item.sensitiveTtl, const Duration(seconds: 30));
      expect(item.previewLine, isNull);
      expect(
        item.expiresAt!.isAfter(before.add(const Duration(seconds: 29))),
        isTrue,
      );
      expect(
        item.expiresAt!.isBefore(
          DateTime.now().add(const Duration(seconds: 31)),
        ),
        isTrue,
      );
      final t = timersB.singleWhere((t) => t.isActive);
      expect(t.duration, lessThanOrEqualTo(const Duration(seconds: 30)));
      expect(t.duration, greaterThan(const Duration(seconds: 28)));
      t.fire();
      expect(itemOn(b, sealed.id), isNull);
      await Future<void>.delayed(Duration.zero);
      expect(
        deleted.single.reason,
        ClipDeletedReason.CLIP_DELETED_REASON_SENSITIVE_EXPIRED,
      );
      // Expired locally: a re-delivery does not bring it back.
      expect(
        await b.sync.acceptPeerClip(a.auth.deviceId!, sealed),
        LanAckStatus.LAN_ACK_STATUS_DUPLICATE,
      );
      expect(itemOn(b, sealed.id), isNull);
    },
  );

  group('LanPeers', () {
    test('authorize: listed member with its registered key only', () async {
      final (la, _) = await lanPair();
      final bid = b.auth.deviceId!;
      final bpub = b.auth.identity!.publicKey;
      expect(await la.authorize(bid, bpub), isTrue);
      expect(await la.authorize(bid, Uint8List(32)..[0] = 9), isFalse);
      expect(
        await la.authorize(a.auth.deviceId!, a.auth.identity!.publicKey),
        isFalse,
      ); // never ourselves
    });

    test('revoked device rejected; its deliveries fail', () async {
      final (la, lb) = await lanPair();
      final bid = b.auth.deviceId!;
      final sink = CaptureSink();
      b.sync.peers = sink;
      await b.sync.pushClip(ClipPayload.text('from B'));
      final clip = sink.clips.single;
      await a.keys.revokeDevice(bid);
      expect(await la.authorize(bid, b.auth.identity!.publicKey), isFalse);
      expect(await lb.deliver(clip), 0);
      final ta = la.transports.single as LanTransport;
      await until(() => ta.rejectedHandshakes >= 1, what: 'rejected');
      expect(a.sync.history.where((h) => h.id == clip.id), isEmpty);
    });

    test('a device list restored from the local cache: checked with the '
        'server, used as is only while offline since start',
        () async {
      final bid = b.auth.deviceId!;
      final bpub = b.auth.identity!.publicKey;
      final cached = [for (final d in a.keys.devices) d.info];
      expect(cached.map((d) => d.deviceId), contains(bid));
      // A "restarts": fresh managers on the same secure store, device list
      // seeded from the offline cache (SessionCache.restore).
      Future<(TestDevice, LanPeers)> restarted() async {
        final d = TestDevice.withStore(server, a.store, 'A', port: proxy.port);
        await d.auth.restore();
        await d.keys.load();
        await d.keys.seedDevices(cached);
        expect(d.keys.devices.map((v) => v.info.deviceId), contains(bid));
        final l = LanPeers(
          auth: d.auth,
          keys: d.keys,
          sync: d.sync,
          transports: const [],
        );
        lans.add(l);
        return (d, l);
      }

      // Server reachable: the cached entry is checked with the server.
      final (a2, l2) = await restarted();
      expect(await l2.authorize(bid, bpub), isTrue);
      await a2.close();

      // B was revoked while A was not running: the stale cached list
      // still shows it as a member.
      await a.keys.revokeDevice(bid);
      final (a3, l3) = await restarted();
      expect(await l3.authorize(bid, bpub), isFalse);
      await a3.close();

      // Server unreachable since start: the cached list, proofs verified,
      // is all there is (nearby delivery without any network) — its
      // registered key only. (B's revocation is not known offline.)
      await proxy.stop();
      final (a4, l4) = await restarted();
      expect(await l4.authorize(bid, bpub), isTrue);
      expect(await l4.authorize(bid, Uint8List(32)..[0] = 9), isFalse);
      await a4.close();

      // An entry whose device proof does not verify is not used.
      final forged = [
        for (final d in cached)
          d.deviceId == bid ? (d.deepCopy()..deviceProof = Uint8List(32)) : d,
      ];
      final d5 = TestDevice.withStore(server, a.store, 'A', port: proxy.port);
      await d5.auth.restore();
      await d5.keys.load();
      await d5.keys.seedDevices(forged);
      final l5 = LanPeers(
        auth: d5.auth,
        keys: d5.keys,
        sync: d5.sync,
        transports: const [],
      );
      lans.add(l5);
      expect(await l5.authorize(bid, bpub), isFalse);
      await d5.close();
    });

    test('device joined later: looked up once, then rate limited', () async {
      final (la, _) = await lanPair();
      final c = TestDevice(server, name: 'C');
      await c.loginAndKeys();
      final cid = c.auth.deviceId!;
      final cpub = c.auth.identity!.publicKey;
      int lookups() => server.calls.where((m) => m == 'ListDevices').length;
      final before = lookups();
      // Two connections at once: one lookup, shared.
      expect(
        await Future.wait([la.authorize(cid, cpub), la.authorize(cid, cpub)]),
        [isTrue, isTrue],
      );
      expect(lookups(), before + 1);
      expect(a.keys.devices.map((v) => v.info.deviceId), isNot(contains(cid)));
      // Confirmed by the server: its next connections are accepted at once
      // (not locked out until the next lookup), its key only.
      expect(await la.authorize(cid, cpub), isTrue);
      expect(await la.authorize(cid, Uint8List(32)..[0] = 9), isFalse);
      expect(await la.authorize('unknown-1', Uint8List(32)), isFalse);
      // Within the interval no further lookups for unknown ids.
      expect(await la.authorize('unknown-2', Uint8List(32)), isFalse);
      expect(lookups(), before + 1);
      // Revoked: rejected.
      await a.keys.revokeDevice(cid);
      expect(await la.authorize(cid, cpub), isFalse);
      await c.close();
    });

    test('setActive(false) stops discovery and receiver', () async {
      final (la, lb) = await lanPair();
      await lb.setActive(false);
      expect(lb.status, const LanStatus());
      expect(lb.isActive, isFalse);
      final tb = lb.transports.single as LanTransport;
      expect(tb.port, isNull);
      await until(() => la.status.peers == 0, what: 'peer expired');
      // Back on.
      await lb.setActive(true);
      await until(
        () => la.status.peers == 1 && lb.status.peers == 1,
        what: 'found again',
      );
    });

    test('no identity (signed out): stays inactive', () async {
      final c = TestDevice(server, name: 'C');
      final l = LanPeers.lan(
        auth: c.auth,
        keys: c.keys,
        sync: c.sync,
        options: loopbackLan(await freeUdpPort(), const []),
      );
      lans.add(l);
      await l.setActive(true);
      expect(l.isActive, isFalse);
      expect(l.status.active, isFalse);
      await c.close();
    });
  });
}
