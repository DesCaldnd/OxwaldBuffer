import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:buffer_core/api.dart';
import 'package:buffer_core/crypto.dart';
import 'package:buffer_core/src/client/session_cache.dart';
import 'package:buffer_core/src/files/file_io.dart';
import 'package:buffer_core/src/files/upload_journal.dart';
import 'package:buffer_core/src/files/models.dart';
import 'package:buffer_core/src/lan/lan_peers.dart';
import 'package:buffer_core/src/lan/lan_transport.dart';
import 'package:buffer_core/src/lan/peer_transport.dart';
import 'package:buffer_core/src/storage/local_cache.dart';
import 'package:buffer_core/src/storage/namespace_cache.dart';
import 'package:buffer_core/src/sync/sync_engine.dart';
import 'package:fixnum/fixnum.dart';
import 'package:test/test.dart';

import '../support/blackhole_proxy.dart';
import '../support/fake/fake_server.dart';
import '../support/harness.dart';
import '../support/lan.dart';

Future<void> until(bool Function() c, {String what = 'condition'}) async {
  final sw = Stopwatch()..start();
  while (!c()) {
    if (sw.elapsed > const Duration(seconds: 8)) fail('timeout: $what');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

bool listEq(List<int> x, List<int> y) =>
    x.length == y.length &&
    Iterable<int>.generate(x.length).every((i) => x[i] == y[i]);

Uint8List bytes(int n, [int seed = 1]) =>
    Uint8List.fromList([for (var i = 0; i < n; i++) (i * 31 + seed) & 0xff]);

/// Content can change between reads; optionally blocks the [gateRead]th
/// read after [gateAfter] bytes until [gate] completes.
class TestSource implements FileSource {
  TestSource(this.bytes, {this.gateRead, this.gateAfter = 0});
  Uint8List bytes;
  final int? gateRead;
  final int gateAfter;
  final gate = Completer<void>();
  int reads = 0;
  @override
  String get name => 'report.pdf';
  @override
  String get mime => 'application/pdf';
  @override
  int get mtimeMs => 0;
  @override
  int get size => bytes.length;
  @override
  Stream<List<int>> openRead() async* {
    reads++;
    final gated = gateRead != null && reads >= gateRead!;
    for (var i = 0; i < bytes.length; i += 16) {
      if (gated && i == gateAfter) await gate.future;
      yield bytes.sublist(i, i + 16 > bytes.length ? bytes.length : i + 16);
    }
  }
}

/// Records announcements; reaches nobody.
class CaptureLink implements PeerFileLink {
  final announced = <FileInfo>[];
  @override
  bool get isActive => true;
  @override
  Future<int> announceFile(FileInfo info) async {
    announced.add(info);
    return 1;
  }

  @override
  bool canReach(String deviceId) => false;
  @override
  List<String> get nearby => const [];
  @override
  Stream<DownloadResponse> openFile(String d, String f, int from) =>
      Stream.error(const PeerFileUnavailable('none'));
}

/// A malicious peer: the real LAN stream with one chunk / the signature
/// altered.
class TamperLink implements PeerFileLink {
  TamperLink(
    this.inner, {
    this.chunk,
    this.signature = false,
    this.strip = false,
  });
  final PeerFileLink inner;
  final int? chunk;
  final bool signature;
  final bool strip;
  int opens = 0;
  @override
  bool get isActive => inner.isActive;
  @override
  Future<int> announceFile(FileInfo info) => inner.announceFile(info);
  @override
  bool canReach(String deviceId) => inner.canReach(deviceId);
  @override
  List<String> get nearby => inner.nearby;
  @override
  Stream<DownloadResponse> openFile(String d, String f, int from) {
    opens++;
    return inner
        .openFile(d, f, from)
        .where((m) => !strip || !m.hasSignature())
        .map((m) {
          if (m.hasChunk() && m.chunk.index == chunk) {
            final c = m.chunk.deepCopy();
            c.ciphertext = Uint8List.fromList(c.ciphertext)..[0] ^= 1;
            return DownloadResponse(chunk: c);
          }
          if (signature && m.hasSignature()) {
            return DownloadResponse(
              signature: ContentSignature(
                signature: Uint8List.fromList(m.signature.signature)..[5] ^= 1,
              ),
            );
          }
          return m;
        });
  }
}

/// A source whose [gates]`[n]` = (offset, gate) blocks the n-th read
/// (1-based) before [offset] bytes until gate completes; the content can
/// change between (and during) reads.
class GateSource implements FileSource {
  GateSource(this.bytes);
  Uint8List bytes;
  final gates = <int, (int, Completer<void>)>{};
  int reads = 0;
  @override
  String get name => 'report.pdf';
  @override
  String get mime => 'application/pdf';
  @override
  int get mtimeMs => 0;
  @override
  int get size => bytes.length;
  @override
  Stream<List<int>> openRead() async* {
    final g = gates[++reads];
    for (var i = 0; i < bytes.length; i += 16) {
      if (g != null && i == g.$1) await g.$2.future;
      yield bytes.sublist(i, i + 16 > bytes.length ? bytes.length : i + 16);
    }
  }
}

/// Upload journal whose chunk-hash writes can be made to fail.
class FlakyJournal extends MemoryUploadJournal {
  bool failAdds = false;
  @override
  Future<void> addChunkHash(String fileId, int index, List<int> hash) {
    if (failAdds) return Future.error(StateError('disk full'));
    return super.addChunkHash(fileId, index, hash);
  }
}

/// Every chunk ciphertext that left a device, by (nonce_prefix, index):
/// AES-GCM nonce reuse = two different ciphertexts under one key.
void expectSingleCiphertext(Iterable<(List<int>, EncryptedChunk)> all) {
  final seen = <String, List<int>>{};
  for (final (np, c) in all) {
    final k = '${base64.encode(np)}/${c.index}';
    final prev = seen[k];
    if (prev == null) {
      seen[k] = c.ciphertext;
    } else {
      expect(c.ciphertext, prev, reason: 'two ciphertexts for nonce $k');
    }
  }
}

void main() {
  late FakeBufferServer server;
  late BlackholeProxy proxy;
  late TestDevice a, b;
  final extra = <TestDevice>[];
  final lans = <LanPeers>[];
  final gates = <Completer<void>>[];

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
  });
  tearDown(() async {
    for (final g in gates) {
      if (!g.isCompleted) g.complete();
    }
    gates.clear();
    for (final l in lans) {
      await l.dispose();
    }
    lans.clear();
    for (final d in [a, b, ...extra]) {
      await d.close();
    }
    extra.clear();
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

  Future<(LanPeers, LanPeers)> lanPairOf(
    TestDevice x,
    TestDevice y, {
    LanOptions Function(LanOptions)? tweakX,
  }) async {
    final px = await freeUdpPort();
    final py = await freeUdpPort();
    var ox = loopbackLan(px, [py]);
    if (tweakX != null) ox = tweakX(ox);
    final lx = LanPeers.lan(
      auth: x.auth,
      keys: x.keys,
      sync: x.sync,
      files: x.files,
      options: ox,
    );
    final ly = LanPeers.lan(
      auth: y.auth,
      keys: y.keys,
      sync: y.sync,
      files: y.files,
      options: loopbackLan(py, [px]),
    );
    lans.addAll([lx, ly]);
    await lx.setActive(true);
    await ly.setActive(true);
    await until(
      () => lx.status.peers == 1 && ly.status.peers == 1,
      what: 'peers found',
    );
    return (lx, ly);
  }

  List<FileEvent> eventsOf(TestDevice d) {
    final out = <FileEvent>[];
    d.files.events.listen(out.add);
    return out;
  }

  int serverDownloads() => server.calls.where((m) => m == 'Download').length;
  List<int> downloadFrom() => server.namespaces['family']!.downloadFrom;

  FileItem? itemOn(TestDevice d, String id) => d.files.state.byId(id);

  Future<FileItem> uploadOnline(TestDevice d, FileSource src) async {
    await until(() => d.files.state.supported == true, what: 'files listed');
    return d.files.upload(src);
  }

  LanTransport transportOf(LanPeers l) => l.transports.single as LanTransport;

  test('server unreachable: B sees the file A is uploading and downloads it '
      'from A over the LAN (verified, identical, one event)', () async {
    final (la, _) = await lanPairOf(a, b);
    await online(a);
    await online(b);
    await until(() => b.files.state.supported == true, what: 'B listed');
    final events = eventsOf(b);
    await proxy.stop();
    await until(
      () =>
          a.sync.connection != ConnectionStatus.online &&
          b.sync.connection != ConnectionStatus.online,
      what: 'offline',
    );
    final data = bytes(200);
    final src = TestSource(data);
    unawaited(a.files.upload(src).then((_) {}, onError: (Object _) {}));
    await until(
      () => events.whereType<FileAddedEvent>().isNotEmpty,
      what: 'announced on B',
    );
    final item = events.whereType<FileAddedEvent>().single.item;
    expect(item.name, 'report.pdf');
    expect(item.status, FileItemStatus.available);
    expect(item.info.hasReceivedAt(), isFalse);
    expect(item.fromSelf, isFalse);
    expect(item.senderName, 'A');
    expect(item.info.header.chunkCount, 13);
    // A's upload is still waiting for the server.
    expect(a.files.state.byId(item.id)!.status, FileItemStatus.uploading);

    final path = await b.files.download(item.id);
    expect(b.fileStorage.files[path], data);
    final done = itemOn(b, item.id)!;
    expect(done.signature, SignatureStatus.verified);
    expect(done.transfer!.local, isTrue);
    expect(done.digest, isNotNull);
    expect(serverDownloads(), 0);
    expect(a.files.peerChunksServed, 13);
    expect(transportOf(la).fileChunksSent, 13);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(events.whereType<FileAddedEvent>(), hasLength(1));
  });

  test('server online: LAN announcement first, server FileAdded merged '
      'silently; the download prefers the peer', () async {
    final (la, _) = await lanPairOf(a, b);
    await online(a);
    await online(b);
    await until(() => b.files.state.supported == true, what: 'B listed');
    final events = eventsOf(b);
    server.onCall = (m) async {
      if (m == 'Upload') {
        await until(() => b.files.state.items.isNotEmpty, what: 'LAN first');
      }
    };
    final data = bytes(150, 7);
    final up = await uploadOnline(a, TestSource(data));
    server.onCall = null;
    await until(
      () => itemOn(b, up.id)?.info.hasReceivedAt() ?? false,
      what: 'server FileAdded on B',
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(events.whereType<FileAddedEvent>(), hasLength(1));
    expect(itemOn(b, up.id)!.name, 'report.pdf');

    final path = await b.files.download(up.id);
    expect(b.fileStorage.files[path], data);
    expect(serverDownloads(), 0, reason: 'served by A, not the server');
    expect(itemOn(b, up.id)!.signature, SignatureStatus.verified);
    expect(itemOn(b, up.id)!.transfer!.local, isTrue);
    expect(transportOf(la).fileChunksSent, up.info.header.chunkCount);
  });

  test('upload in progress while B downloads from A: the server later gets '
      'the same file id and the very same ciphertext', () async {
    await lanPairOf(a, b);
    await online(a);
    await online(b);
    await until(() => b.files.state.supported == true, what: 'B listed');
    final gate = Completer<void>();
    gates.add(gate);
    server.onCall = (m) async {
      if (m == 'Upload') await gate.future;
    };
    final data = bytes(130, 8);
    final upload = a.files.upload(TestSource(data));
    unawaited(upload.then((_) {}, onError: (Object _) {}));
    await until(() => b.files.state.items.isNotEmpty, what: 'announced');
    final id = b.files.state.items.single.id;
    final path = await b.files.download(id);
    expect(b.fileStorage.files[path], data);
    expect(serverDownloads(), 0);
    gate.complete();
    server.onCall = null;
    final done = await upload;
    expect(done.id, id, reason: 'no restart under a new id');
    await until(
      () => itemOn(b, id)?.info.hasReceivedAt() ?? false,
      what: 'confirmed on B',
    );
    // Served ciphertext == uploaded ciphertext: B's digest matches A's.
    expect(
      itemOn(b, id)!.digest!.chunksHash,
      itemOn(a, id)!.digest!.chunksHash,
    );
    expect(server.namespaces['family']!.fileChunks[id], hasLength(9));
  });

  test('a clips-only peer (older version) refuses file operations', () async {
    final pa = await freeUdpPort();
    final pb = await freeUdpPort();
    final la = LanPeers.lan(
      auth: a.auth,
      keys: a.keys,
      sync: a.sync,
      files: a.files,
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
    await online(a);
    final up = await uploadOnline(a, TestSource(bytes(20)));
    expect(await la.announceFile(up.info), 0);
    await expectLater(
      la.openFile(b.auth.deviceId!, up.id, 0).toList(),
      throwsA(
        isA<PeerFileUnavailable>().having(
          (e) => e.reason,
          'reason',
          contains('REJECTED'),
        ),
      ),
    );
  });

  test('server first, LAN announcement later is a duplicate', () async {
    final link = CaptureLink();
    a.files.peers = link;
    await online(a);
    await online(b);
    await until(() => b.files.state.supported == true, what: 'B listed');
    final events = eventsOf(b);
    final up = await uploadOnline(a, TestSource(bytes(40)));
    await until(() => itemOn(b, up.id) != null, what: 'FileAdded');
    expect(
      await b.files.acceptPeerFile(a.auth.deviceId!, link.announced.single),
      LanAckStatus.LAN_ACK_STATUS_DUPLICATE,
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(events.whereType<FileAddedEvent>(), hasLength(1));
  });

  test('peer disappears mid-transfer: the server continues from the last '
      'verified chunk, bytes identical', () async {
    final (la, _) = await lanPairOf(a, b);
    await online(a);
    await online(b);
    final data = bytes(200, 3);
    // Reads: 1 upload, 2 verification pass, 3 streaming pass (stalls after
    // 5 chunks).
    final src = TestSource(data, gateRead: 3, gateAfter: 5 * 16);
    gates.add(src.gate);
    final up = await uploadOnline(a, src);
    await until(() => itemOn(b, up.id) != null, what: 'B sees it');
    final dl = b.files.download(up.id);
    await until(
      () => (itemOn(b, up.id)?.transfer?.bytesDone ?? 0) >= 5 * 16,
      what: '5 chunks from A',
    );
    expect(itemOn(b, up.id)!.transfer!.local, isTrue);
    await la.setActive(false); // A leaves the network
    final path = await dl;
    expect(b.fileStorage.files[path], data);
    expect(downloadFrom(), [5]);
    final done = itemOn(b, up.id)!;
    expect(done.signature, SignatureStatus.verified);
    expect(done.transfer!.local, isFalse);
    expect(done.status, FileItemStatus.available);
  });

  test('tampered chunk from a peer: rejected, peer not asked again, the '
      'server resumes from that chunk', () async {
    final (_, lb) = await lanPairOf(a, b);
    await online(a);
    await online(b);
    final tamper = TamperLink(lb, chunk: 3);
    b.files.peers = tamper;
    final data = bytes(120, 9);
    final up = await uploadOnline(a, TestSource(data));
    await until(() => itemOn(b, up.id) != null, what: 'B sees it');
    final path = await b.files.download(up.id);
    expect(b.fileStorage.files[path], data);
    expect(tamper.opens, 1);
    expect(downloadFrom(), [3]);
    expect(itemOn(b, up.id)!.status, FileItemStatus.available);
    expect(itemOn(b, up.id)!.signature, SignatureStatus.verified);
  });

  test('forged signature from a peer: last chunk + signature come from the '
      'server', () async {
    final (_, lb) = await lanPairOf(a, b);
    await online(a);
    await online(b);
    final tamper = TamperLink(lb, signature: true);
    b.files.peers = tamper;
    final data = bytes(100, 2);
    final up = await uploadOnline(a, TestSource(data));
    await until(() => itemOn(b, up.id) != null, what: 'B sees it');
    final path = await b.files.download(up.id);
    expect(b.fileStorage.files[path], data);
    expect(downloadFrom(), [up.info.header.chunkCount - 1]);
    expect(itemOn(b, up.id)!.signature, SignatureStatus.verified);
    expect(tamper.opens, 1);
  });

  test('revoked device cannot pull a file', () async {
    final (la, lb) = await lanPairOf(a, b);
    await online(a);
    final up = await uploadOnline(a, TestSource(bytes(64)));
    await a.keys.revokeDevice(b.auth.deviceId!);
    await expectLater(
      lb.openFile(a.auth.deviceId!, up.id, 0).toList(),
      throwsA(anything),
    );
    final ta = transportOf(la);
    await until(() => ta.rejectedHandshakes >= 1, what: 'rejected');
    expect(ta.fileChunksSent, 0);
    expect(a.files.peerChunksServed, 0);
  });

  test(
    'holder busy (serve limit): answered BUSY, the server is used',
    () async {
      final (_, lb) = await lanPairOf(
        a,
        b,
        tweakX: (o) => LanOptions(
          discoveryPort: o.discoveryPort,
          bindAddress: o.bindAddress,
          beaconTargets: o.beaconTargets,
          beaconInterval: o.beaconInterval,
          peerTimeout: o.peerTimeout,
          connectTimeout: o.connectTimeout,
          handshakeTimeout: o.handshakeTimeout,
          transferTimeout: o.transferTimeout,
          maxFileServes: 0,
        ),
      );
      await online(a);
      await online(b);
      final data = bytes(50);
      final up = await uploadOnline(a, TestSource(data));
      await until(() => itemOn(b, up.id) != null, what: 'B sees it');
      await expectLater(
        lb.openFile(a.auth.deviceId!, up.id, 0).toList(),
        throwsA(
          isA<PeerFileUnavailable>().having(
            (e) => e.reason,
            'reason',
            contains('BUSY'),
          ),
        ),
      );
      final path = await b.files.download(up.id);
      expect(b.fileStorage.files[path], data);
      expect(serverDownloads(), 1);
    },
  );

  test('source changed after the upload: refused before any ciphertext is '
      'sent, the server is used', () async {
    final (la, _) = await lanPairOf(a, b);
    await online(a);
    await online(b);
    final data = bytes(90, 4);
    final src = TestSource(Uint8List.fromList(data));
    final up = await uploadOnline(a, src);
    await until(() => itemOn(b, up.id) != null, what: 'B sees it');
    // Same size, one byte different: re-encrypting it would reuse nonces.
    src.bytes = Uint8List.fromList(data)..[70] ^= 0x40;
    final path = await b.files.download(up.id);
    expect(b.fileStorage.files[path], data);
    expect(serverDownloads(), 1);
    expect(downloadFrom(), [0]);
    expect(a.files.peerChunksServed, 0);
    expect(transportOf(la).fileChunksSent, 0);
    expect(itemOn(b, up.id)!.transfer!.local, isFalse);
  });

  group('a downloaded copy is served to a third device', () {
    late TestDevice c;
    final copies = <String, String>{};

    setUp(() async {
      copies.clear();
      await b.close();
      b = TestDevice(server, name: 'B2', port: proxy.port)
        ..wireFiles(resolveLocalCopy: (id) async => copies[id]);
      c = TestDevice(server, name: 'C', port: proxy.port)..wireFiles();
      extra.add(c);
      await b.loginAndKeys();
      await c.loginAndKeys();
      await a.keys.sweep();
      await b.keys.syncEnvelopes();
      await c.keys.syncEnvelopes();
      for (final d in [a, b, c]) {
        await d.keys.refreshDevices();
      }
    });

    Future<(FileItem, Uint8List, String)> downloadedByB() async {
      await online(a);
      await online(b);
      await online(c);
      final data = bytes(170, 5);
      final up = await uploadOnline(a, TestSource(data));
      await until(
        () => itemOn(b, up.id) != null && itemOn(c, up.id) != null,
        what: 'B and C see it',
      );
      final path = await b.files.download(up.id); // from the server
      expect(serverDownloads(), 1);
      expect(itemOn(b, up.id)!.digest, isNotNull);
      return (up, data, path);
    }

    test('server unreachable: C downloads B\'s saved copy; nothing written '
        'on B', () async {
      final (up, data, path) = await downloadedByB();
      // Only "the app" knows the copy now (transfer state forgotten).
      b.files.forgetDownload(up.id);
      copies[up.id] = path;
      final (lb, _) = await lanPairOf(b, c);
      await proxy.stop();
      await until(
        () => c.sync.connection != ConnectionStatus.online,
        what: 'C offline',
      );
      final before = {
        for (final e in b.fileStorage.files.entries)
          e.key: Uint8List.fromList(e.value),
      };
      final got = await c.files.download(up.id);
      expect(c.fileStorage.files[got], data);
      expect(itemOn(c, up.id)!.signature, SignatureStatus.verified);
      expect(itemOn(c, up.id)!.transfer!.local, isTrue);
      expect(serverDownloads(), 1);
      expect(b.files.peerChunksServed, up.info.header.chunkCount);
      expect(transportOf(lb).fileChunksSent, up.info.header.chunkCount);
      // Serving wrote nothing (no ciphertext / plaintext copies).
      expect(b.fileStorage.files.keys.toSet(), before.keys.toSet());
      for (final e in before.entries) {
        expect(b.fileStorage.files[e.key], e.value);
      }
    });

    test(
      'saved copy deleted: not available, C falls back to the server',
      () async {
        final (up, data, path) = await downloadedByB();
        final (lb, _) = await lanPairOf(b, c);
        b.fileStorage.files.remove(path);
        final got = await c.files.download(up.id);
        expect(c.fileStorage.files[got], data);
        expect(serverDownloads(), 2);
        expect(b.files.peerChunksServed, 0);
        expect(transportOf(lb).fileChunksSent, 0);
      },
    );

    test(
      'saved copy modified: refused before any ciphertext is sent',
      () async {
        final (up, data, path) = await downloadedByB();
        final (lb, _) = await lanPairOf(b, c);
        b.fileStorage.files[path] = Uint8List.fromList(data)..[3] ^= 1;
        final got = await c.files.download(up.id);
        expect(c.fileStorage.files[got], data);
        expect(serverDownloads(), 2);
        expect(transportOf(lb).fileChunksSent, 0);
      },
    );
  });

  group('announced files', () {
    late CaptureLink link;
    late String aid;

    setUp(() async {
      link = CaptureLink();
      a.files.peers = link;
      aid = a.auth.deviceId!;
    });

    Future<(FileInfo, Completer<void>, Future<FileItem>)> pending() async {
      final gate = Completer<void>();
      gates.add(gate);
      server.onCall = (m) async {
        if (m == 'Upload') await gate.future;
      };
      await a.files.refresh();
      final up = a.files.upload(TestSource(bytes(60)));
      // Cancelled at tear-down when the gate stays closed.
      unawaited(up.then((_) {}, onError: (Object _) {}));
      await until(() => link.announced.isNotEmpty, what: 'announced');
      return (link.announced.single, gate, up);
    }

    test('not on the server: kept by a listing, never cached; dropped after '
        'the server confirmed and deleted it', () async {
      final (info, gate, up) = await pending();
      final store = InMemoryLocalCache();
      final cache = SessionCache(
        cache: NamespaceCache(store: store, secrets: b.secrets),
        auth: b.auth,
        keys: b.keys,
        sync: b.sync,
        files: b.files,
      );
      int cachedFiles() => store.rows.values.fold(
        0,
        (n, t) => n + (t[CacheTable.files]?.length ?? 0),
      );
      await b.files.refresh();
      expect(
        await b.files.acceptPeerFile(aid, info),
        LanAckStatus.LAN_ACK_STATUS_ACCEPTED,
      );
      final id = info.header.fileId;
      await b.files.refresh();
      expect(itemOn(b, id), isNotNull, reason: 'not on the server yet');
      await cache.flush();
      expect(cachedFiles(), 0, reason: 'unconfirmed peer files not cached');

      gate.complete();
      await up;
      await b.files.refresh();
      expect(itemOn(b, id)!.info.hasReceivedAt(), isTrue);
      await cache.flush();
      expect(cachedFiles(), 1);

      // Deleted on the server while B is not listening (no FileDeleted).
      await a.files.delete(id);
      await b.files.refresh();
      expect(itemOn(b, id), isNull, reason: 'no zombie file');
      await cache.dispose();
    });

    test(
      'validation: sender, freshness, size, header/meta, duplicates',
      () async {
        final (info, _, _) = await pending();
        await b.files.refresh();
        final f = b.files;
        // Announced by another device than its sender.
        expect(
          await f.acceptPeerFile(b.auth.deviceId!, info),
          LanAckStatus.LAN_ACK_STATUS_REJECTED,
        );
        expect(
          await f.acceptPeerFile('someone', info),
          LanAckStatus.LAN_ACK_STATUS_REJECTED,
        );
        // Meta bound to the header: any header change fails to decrypt.
        final h = info.header.deepCopy()..plaintextSize = Int64(61);
        h.chunkCount = 4;
        expect(
          await f.acceptPeerFile(aid, info.deepCopy()..header = h),
          LanAckStatus.LAN_ACK_STATUS_REJECTED,
        );
        final m = info.header.deepCopy()
          ..encryptedMeta = (List<int>.of(info.header.encryptedMeta)..[2] ^= 1);
        expect(
          await f.acceptPeerFile(aid, info.deepCopy()..header = m),
          LanAckStatus.LAN_ACK_STATUS_REJECTED,
        );
        // Old / future announcements (replay).
        b.fakeNow = DateTime.now().add(const Duration(minutes: 30));
        expect(
          await f.acceptPeerFile(aid, info),
          LanAckStatus.LAN_ACK_STATUS_REJECTED,
        );
        b.fakeNow = DateTime.now().subtract(const Duration(minutes: 30));
        expect(
          await f.acceptPeerFile(aid, info),
          LanAckStatus.LAN_ACK_STATUS_REJECTED,
        );
        b.fakeNow = null;
        expect(f.state.items, isEmpty);
        expect(
          await f.acceptPeerFile(aid, info),
          LanAckStatus.LAN_ACK_STATUS_ACCEPTED,
        );
        expect(
          await f.acceptPeerFile(aid, info),
          LanAckStatus.LAN_ACK_STATUS_DUPLICATE,
        );
        // Deleted locally: a re-announcement does not bring it back.
        await f.delete(info.header.fileId);
        expect(itemOn(b, info.header.fileId), isNull);
        expect(
          await f.acceptPeerFile(aid, info),
          LanAckStatus.LAN_ACK_STATUS_DUPLICATE,
        );
      },
    );

    test('larger than max_file_bytes: rejected', () async {
      final (info, _, _) = await pending();
      await b.files.refresh();
      final limits = b.auth.limits!.deepCopy()..maxFileBytes = Int64(10);
      b.auth.limits = limits;
      expect(
        await b.files.acceptPeerFile(aid, info),
        LanAckStatus.LAN_ACK_STATUS_REJECTED,
      );
    });
  });

  group('single ciphertext per chunk (nonce safety)', () {
    late String peer;
    MemoryUploadJournal journalOf(TestDevice d) =>
        d.files.uploadJournal as MemoryUploadJournal;

    setUp(() async {
      peer = b.auth.deviceId!;
      await online(a);
      await until(() => a.files.state.supported == true, what: 'listed');
    });

    /// Starts an upload of [src] whose first read blocks after 3 chunks;
    /// returns its file id, the gate and the upload.
    Future<(String, Completer<void>, Future<FileItem>)> blockedUpload(
      GateSource src,
    ) async {
      final g = Completer<void>();
      gates.add(g);
      src.gates[1] = (48, g);
      final up = a.files.upload(src);
      unawaited(up.then((_) {}, onError: (Object _) {}));
      await until(
        () => journalOf(a).records.values.any((r) => r.chunkHashes.length == 3),
        what: '3 chunks uploaded',
      );
      return (journalOf(a).records.keys.single, g, up);
    }

    Future<List<(List<int>, EncryptedChunk)>> served(String id) async {
      final s = await a.files.servePeerFile(peer, id, 0);
      if (s == null) return const [];
      final out = <(List<int>, EncryptedChunk)>[];
      List<int>? np;
      await for (final m in s) {
        if (m.hasInfo()) np = m.info.header.noncePrefix;
        if (m.hasChunk()) out.add((np!, m.chunk));
      }
      return out;
    }

    List<(List<int>, EncryptedChunk)> uploaded() =>
        server.namespaces['family']!.uploadLog;

    test('a chunk fixed by a peer serve, then changed in the source, is '
        'never uploaded under that nonce: the upload restarts', () async {
      final data = bytes(200, 3);
      final src = GateSource(Uint8List.fromList(data));
      final (id, gate, up) = await blockedUpload(src);
      final out = await served(id);
      expect(out, hasLength(13));
      expect(
        journalOf(a).records[id]!.chunkHashes,
        hasLength(13),
        reason: 'fixed hashes journaled before serving',
      );
      src.bytes = Uint8List.fromList(data)..[5 * 16 + 1] ^= 1;
      gate.complete();
      final done = await up;
      expect(done.id, isNot(id), reason: 'restarted under a new file id');
      expect(
        uploaded().where((e) => e.$2.index >= 5 && listEq(e.$1, out[0].$1)),
        isEmpty,
      );
      expectSingleCiphertext([...uploaded(), ...out]);
    });

    test('a chunk already uploaded and then changed: the serve is refused '
        'before anything is sent', () async {
      final data = bytes(200, 4);
      final src = GateSource(Uint8List.fromList(data));
      final (id, gate, up) = await blockedUpload(src);
      src.bytes = Uint8List.fromList(data)..[16 + 2] ^= 1;
      expect(await a.files.servePeerFile(peer, id, 0), isNull);
      expect(a.files.peerChunksServed, 0);
      gate.complete();
      await up;
      expectSingleCiphertext(uploaded());
    });

    test('two serves reading the source at different times: the later '
        'reader of changed content is refused, the upload restarts', () async {
      final data = bytes(200, 6);
      final src = GateSource(Uint8List.fromList(data));
      final (id, gate, up) = await blockedUpload(src);
      final g2 = Completer<void>();
      gates.add(g2);
      src.gates[2] = (64, g2); // serve 1: stalls after chunk 3
      final first = a.files.servePeerFile(peer, id, 0);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final out = await served(id); // serve 2: whole file now
      expect(out, hasLength(13));
      src.bytes = Uint8List.fromList(data)..[8 * 16] ^= 1;
      g2.complete();
      expect(await first, isNull);
      gate.complete();
      final done = await up;
      expect(done.id, isNot(id));
      expectSingleCiphertext([...uploaded(), ...out]);
    });

    test('hashes fixed by a serve that cannot be journaled: refused '
        '(a resume after a crash could not check against them)', () async {
      final j = FlakyJournal();
      await a.files.dispose();
      a.wireFiles(uploadJournal: j);
      await a.files.refresh();
      final data = bytes(200, 7);
      final src = GateSource(Uint8List.fromList(data));
      final g = Completer<void>();
      gates.add(g);
      src.gates[1] = (48, g);
      final up = a.files.upload(src);
      unawaited(up.then((_) {}, onError: (Object _) {}));
      await until(
        () => j.records.values.any((r) => r.chunkHashes.length == 3),
        what: '3 chunks uploaded',
      );
      final id = j.records.keys.single;
      j.failAdds = true;
      expect(await a.files.servePeerFile(peer, id, 0), isNull);
      expect(a.files.peerChunksServed, 0);
    });

    test('serves are rate limited per device and bounded in total (also '
        'verification passes whose requester gave up)', () async {
      final up = await a.files.upload(TestSource(bytes(64)));
      for (var i = 0; i < a.files.peerServeLimit; i++) {
        expect(await served(up.id), hasLength(4));
      }
      await expectLater(
        a.files.servePeerFile(peer, up.id, 0),
        throwsA(isA<PeerServeBusy>()),
      );
      // Another device has its own budget, but only 2 passes run at once.
      final src = GateSource(bytes(64, 2));
      final g = Completer<void>();
      gates.add(g);
      final up2 = await a.files.upload(src);
      src
        ..gates[2] = (32, g)
        ..gates[3] = (32, g);
      final p1 = a.files.servePeerFile('other', up2.id, 0);
      final p2 = a.files.servePeerFile('other', up2.id, 0);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await expectLater(
        a.files.servePeerFile('third', up2.id, 0),
        throwsA(isA<PeerServeBusy>()),
      );
      g.complete();
      expect(await p1, isNotNull);
      expect(await p2, isNotNull);
    });

    test('a peer stripping the signature of a signed file is not trusted: '
        'the signature comes from the server', () async {
      final (_, lb) = await lanPairOf(a, b);
      await online(b);
      final strip = TamperLink(lb, strip: true);
      b.files.peers = strip;
      final data = bytes(100, 2);
      final up = await uploadOnline(a, TestSource(data));
      await until(() => itemOn(b, up.id) != null, what: 'B sees it');
      expect(itemOn(b, up.id)!.info.signed, isTrue);
      final path = await b.files.download(up.id);
      expect(b.fileStorage.files[path], data);
      expect(downloadFrom(), [up.info.header.chunkCount - 1]);
      expect(itemOn(b, up.id)!.signature, SignatureStatus.verified);
      expect(strip.opens, 1);
    });
  });

  group('content digest in the offline cache', () {
    test('round trip and version 1 rows', () {
      final info = FileInfo(header: FileHeader(fileId: 'f1'));
      final d = FileDigest(
        Uint8List.fromList(List.filled(32, 7)),
        signature: Uint8List.fromList(List.filled(64, 9)),
      );
      final e = SessionCache.decodeFile(
        SessionCache.encodeFile(
          CachedFileEntry(
            info,
            fromSelf: true,
            signature: SignatureStatus.verified,
            digest: d,
          ),
        ),
      );
      expect(e.digest, d);
      expect(e.fromSelf, isTrue);
      expect(e.signature, SignatureStatus.verified);
      final plain = SessionCache.decodeFile(
        SessionCache.encodeFile(CachedFileEntry(info)),
      );
      expect(plain.digest, isNull);
      // A row written by the previous version (no digest).
      final v1 = SessionCache.encodeFile(CachedFileEntry(info))..[0] = 1;
      expect(SessionCache.decodeFile(v1).info.header.fileId, 'f1');
    });
  });
}
