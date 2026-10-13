import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:buffer_core/buffer_core.dart';
import 'package:test/test.dart';

import '../support/fake/fake_server.dart';

const fixturePin =
    'c9716255d3eaae05f292966fcbf7d4e4a34474abe05418347c63bea94702d613';

Future<void> until(bool Function() c, {String what = 'condition'}) async {
  final sw = Stopwatch()..start();
  while (!c()) {
    if (sw.elapsed > const Duration(seconds: 5)) fail('timeout: $what');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

/// One installation: stores survive "restarts" (new [BufferClient]s).
class Install {
  Install(this.name);
  final String name;
  final kv = InMemoryKvStore();
  final sec = InMemorySecureStore();
  final cache = SqliteLocalCache.inMemory();
  final fs = MemoryFileStorage();

  BufferClient client({LocalCache? cacheOverride}) => BufferClient(
        kv: kv,
        secure: sec,
        cache: cacheOverride ?? cache,
        fileStorage: fs,
        device: DeviceDescriptor(
            displayName: name, platform: Platform.PLATFORM_MACOS),
        minArgon2Params: testArgonFloor,
        cacheDebounce: const Duration(milliseconds: 20),
        delay: (_) async {},
      );

  /// Every stored blob of the cache (all namespaces/tables).
  List<Uint8List> rawBlobs() => [
        for (final t in ['clips', 'devices', 'files', 'meta'])
          for (final r in cache.database.select('SELECT data FROM $t'))
            r['data'] as Uint8List
      ];

  int rows(String table) => cache.database
      .select('SELECT COUNT(*) AS n FROM $table')
      .first['n'] as int;
}

bool containsBytes(Uint8List hay, List<int> needle) {
  outer:
  for (var i = 0; i + needle.length <= hay.length; i++) {
    for (var j = 0; j < needle.length; j++) {
      if (hay[i + j] != needle[j]) continue outer;
    }
    return true;
  }
  return false;
}

void main() {
  late FakeBufferServer server;
  late ServerAddress addr;
  final clients = <BufferClient>[];

  setUp(() async {
    server = FakeBufferServer();
    await server.addNamespace('family', 'pw');
    await server.start(tls: true);
    addr = ServerAddress('127.0.0.1', server.port);
  });
  tearDown(() async {
    for (final c in clients) {
      await c.dispose();
    }
    clients.clear();
    await server.stop();
  });

  Future<BufferClient> start(Install i) async {
    final c = i.client();
    clients.add(c);
    await c.init();
    return c;
  }

  Future<void> close(BufferClient c) async {
    clients.remove(c);
    await c.dispose();
  }

  Future<BufferClient> join(Install i) async {
    final c = await start(i);
    final check = await c.checkServer(addr, 'family', pinSha256Hex: fixturePin);
    await c.addNamespace(check: check, password: 'pw', label: 'family');
    await until(() => c.state.connection == ConnectionStatus.online,
        what: '${i.name} online');
    await until(() => c.state.keys.status == KeyStatus.ready,
        what: '${i.name} key');
    return c;
  }

  /// A and B in the namespace; A holds a clip from B and its own clip, a
  /// file uploaded by B, two devices.
  Future<(Install, BufferClient, BufferClient)> populated() async {
    final ia = Install('A');
    final a = await join(ia);
    final b = await join(Install('B'));
    await until(() => a.state.devices.length == 2, what: 'A sees B');
    await a.push(ClipPayload.text('from A'));
    await b.push(ClipPayload.text('secret note from B'));
    await until(
        () =>
            a.state.history.length == 2 &&
            a.state.history.every((h) => h.status == ClipItemStatus.ready),
        what: 'A history ready');
    await until(() => a.files.state.supported == true, what: 'files listed');
    final up = await b.files.upload(MemoryFileSource(
        'report.pdf', Uint8List.fromList(List.filled(1000, 7)),
        mime: 'application/pdf'));
    await until(
        () =>
            a.files.state.byId(up.id)?.status == FileItemStatus.available,
        what: 'A sees file');
    await a.flushCache();
    return (ia, a, b);
  }

  test('restart with the server down shows cached history, devices, files',
      () async {
    final (ia, a, b) = await populated();
    final epoch = a.state.epoch;
    expect(epoch, isNotNull);
    await close(a);
    await close(b);
    await server.stop();

    final c = ia.client();
    clients.add(c);
    final events = <SyncEvent>[];
    c.events.listen(events.add);
    await c.init();
    expect(c.state.session.status, SessionStatus.active);
    // Synchronously after init, no network.
    expect(c.state.history.map((h) => h.payload?.text),
        ['secret note from B', 'from A']);
    expect(c.state.history.every((h) => h.status == ClipItemStatus.ready),
        isTrue);
    expect(c.state.history.first.fromSelf, isFalse);
    expect(c.state.history.last.fromSelf, isTrue);
    expect(c.state.history.first.senderName, 'B');
    expect(c.state.devices.map((d) => d.info.displayName).toSet(), {'A', 'B'});
    expect(c.state.devices.firstWhere((d) => d.isSelf).info.displayName, 'A');
    expect(
        c.state.devices
            .where((d) => !d.isSelf)
            .every((d) => !d.info.online && d.proofValid),
        isTrue,
        reason: 'presence unknown offline; proofs re-verified');
    expect(c.state.epoch?.epoch, epoch!.epoch);
    expect(c.files.state.supported, isTrue);
    expect(c.files.state.items.single.name, 'report.pdf');
    expect(c.files.state.items.single.status, FileItemStatus.available);
    expect(c.files.state.quota.usedBytes, 1000);
    // Content served from the cache without the server.
    expect((await c.pull()).text, 'secret note from B');
    expect(c.state.connection, isNot(ConnectionStatus.online));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(events.whereType<ClipAddedEvent>(), isEmpty,
        reason: 'cached clips are not announced again');
    await close(c);
    await server.start(tls: true);
  });

  test('restart online reconciles without fetching cached clips again',
      () async {
    final (ia, a, b) = await populated();
    final keep = a.state.history.last.id; // "from A"
    final gone = a.state.history.first.id; // "secret note from B"
    final fileId = a.files.state.items.single.id;
    await close(a);
    // While A is closed: B's clip is deleted, the other one pinned, B's file
    // deleted and a new clip arrives.
    await b.deleteClip(gone);
    await b.pinClip(keep, true);
    await b.files.delete(fileId);
    await b.push(ClipPayload.text('newer'));
    await close(b);
    server.calls.clear();

    final c = ia.client();
    clients.add(c);
    final events = <SyncEvent>[];
    c.events.listen(events.add);
    await c.init();
    expect(c.state.history.map((h) => h.id), contains(gone),
        reason: 'stale cache shown until the listing arrives');
    expect(c.files.state.items, hasLength(1));
    await until(() => c.state.connection == ConnectionStatus.online);
    await until(
        () =>
            c.state.history.length == 2 &&
            c.state.history.every((h) => h.id != gone) &&
            c.state.history.every((h) => h.status == ClipItemStatus.ready),
        what: 'reconciled');
    expect(c.state.history.map((h) => h.payload!.text), ['newer', 'from A']);
    expect(c.state.history.firstWhere((h) => h.id == keep).pinned, isTrue);
    await until(() => c.files.state.items.isEmpty, what: 'file removed');
    // Only the clip not in the cache was downloaded.
    expect(server.calls.where((m) => m == 'Fetch'), hasLength(1));
    expect(events.whereType<ClipAddedEvent>(), isEmpty);

    // The reconciled state is what the next start shows.
    await close(c);
    await server.stop();
    final d = ia.client();
    clients.add(d);
    await d.init();
    expect(d.state.history.map((h) => h.payload!.text), ['newer', 'from A']);
    expect(d.state.history.firstWhere((h) => h.id == keep).pinned, isTrue);
    expect(d.files.state.items, isEmpty);
    await close(d);
    await server.start(tls: true);
  });

  test('restart: token refresh (and TLS) overlap the cache restore',
      () async {
    final (ia, a, b) = await populated();
    await close(a);
    await close(b);
    server.calls.clear();
    var refreshedBeforeRead = false;
    // Reading the cache waits (up to 2 s) for the Refresh RPC: it only
    // arrives meanwhile if it was started before the restore.
    final gated = _GatedCache(ia.cache, () async {
      final sw = Stopwatch()..start();
      while (!server.calls.contains('Refresh') &&
          sw.elapsed < const Duration(seconds: 2)) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      refreshedBeforeRead = server.calls.contains('Refresh');
    });
    final c = ia.client(cacheOverride: gated);
    clients.add(c);
    await c.init();
    expect(refreshedBeforeRead, isTrue);
    expect(c.state.history, hasLength(2));
    await until(() => c.state.connection == ConnectionStatus.online);
    expect(server.calls.where((m) => m == 'Refresh'), hasLength(1));
  });

  test('second restart online does not fetch at all', () async {
    final (ia, a, b) = await populated();
    await close(a);
    await close(b);
    server.calls.clear();
    final c = await start(ia);
    await until(() => c.state.connection == ConnectionStatus.online);
    await until(() => server.calls.contains('ListHistory'));
    await until(() => server.calls.contains('ListFiles'));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(server.calls, isNot(contains('Fetch')));
    expect(c.state.history, hasLength(2));
  });

  test('the database never holds plaintext', () async {
    final (ia, a, _) = await populated();
    await a.flushCache();
    final blobs = ia.rawBlobs();
    expect(blobs, isNotEmpty);
    for (final needle in [
      'secret note',
      'from A',
      'report.pdf',
      'application/pdf',
      'text/plain',
    ]) {
      final n = utf8.encode(needle);
      expect(blobs.any((b) => containsBytes(b, n)), isFalse, reason: needle);
    }
  });

  test('sensitive clips are never cached', () async {
    final ia = Install('A');
    final a = await join(ia);
    await until(() => a.state.features.richContent, what: 'v1.2 features');
    await a.push(ClipPayload.text('normal'));
    final out = await a.pushClip(ClipPayload.text('pin 1234'),
        sensitiveTtl: const Duration(minutes: 5));
    expect(out.result, PushResult.sent);
    await until(() => a.state.history.length == 2);
    await a.flushCache();
    expect(ia.rows('clips'), 1);
    for (final b in ia.rawBlobs()) {
      expect(containsBytes(b, utf8.encode('pin 1234')), isFalse);
    }
    await close(a);
    await server.stop();
    final c = ia.client();
    clients.add(c);
    await c.init();
    expect(c.state.history.map((h) => h.payload?.text), ['normal']);
    await close(c);
    await server.start(tls: true);
  });

  test('logout and namespace removal wipe the cache', () async {
    final (ia, a, _) = await populated();
    expect(ia.rows('clips'), 2);
    expect(await ia.sec.read(
            'buffer.ns.${a.state.active!.id}.cache_key'),
        isNotNull);
    await a.logout();
    await until(() => ia.rows('clips') == 0, what: 'wiped on logout');
    expect(ia.rows('devices') + ia.rows('files') + ia.rows('meta'), 0);
    expect(await ia.sec.read('buffer.ns.${a.state.active!.id}.cache_key'),
        isNull);
    // Nothing is written while logged out.
    await a.flushCache();
    expect(ia.rows('clips'), 0);

    await a.relogin('pw');
    await until(() => a.state.connection == ConnectionStatus.online);
    await until(() => ia.rows('clips') == 2, what: 'cached again');
    final id = a.state.active!.id;
    await a.removeNamespace(id);
    expect(ia.rows('clips') + ia.rows('devices') + ia.rows('meta'), 0);
    expect(await ia.sec.read('buffer.ns.$id.cache_key'), isNull);
  });

  test('revoked device: cache wiped', () async {
    final (ia, a, b) = await populated();
    expect(ia.rows('clips'), 2);
    final aId = a.session!.auth.deviceId!;
    await b.revokeDevice(aId);
    await until(() => a.state.session.status == SessionStatus.revoked,
        what: 'A revoked');
    await until(() => ia.rows('clips') == 0, what: 'wiped');
    expect(ia.rows('devices') + ia.rows('files') + ia.rows('meta'), 0);
  });

  test('server-side deletion while running is written through', () async {
    final (ia, a, b) = await populated();
    final id = a.state.history.first.id;
    await b.deleteClip(id);
    await until(() => a.state.history.length == 1);
    await until(() => ia.rows('clips') == 1, what: 'row deleted');
    final f = a.files.state.items.single.id;
    await b.files.delete(f);
    await until(() => a.files.state.items.isEmpty);
    await until(() => ia.rows('files') == 0, what: 'file row deleted');
  });

  test('a cache that does not decrypt is dropped, not shown', () async {
    final (ia, a, b) = await populated();
    final nsId = a.state.active!.id;
    await close(a);
    await close(b);
    // Another key (e.g. secure store restored from elsewhere).
    await ia.sec.write('buffer.ns.$nsId.cache_key',
        base64.encode(List.filled(32, 9)));
    await server.stop();
    final c = ia.client();
    clients.add(c);
    await c.init();
    expect(c.state.history, isEmpty);
    expect(c.state.devices, isEmpty);
    expect(ia.rows('clips'), 0);
    await close(c);
    await server.start(tls: true);
  });
}

/// [LocalCache] whose first read waits for [beforeRead].
class _GatedCache implements LocalCache {
  _GatedCache(this._inner, this._beforeRead);
  final LocalCache _inner;
  Future<void> Function()? _beforeRead;

  @override
  Future<Map<String, Uint8List>> read(String ns, CacheTable t) async {
    final gate = _beforeRead;
    _beforeRead = null;
    if (gate != null) await gate();
    return _inner.read(ns, t);
  }

  @override
  Future<void> write(String ns, CacheTable t,
          {Map<String, Uint8List> put = const {},
          Iterable<String> delete = const [],
          bool replace = false}) =>
      _inner.write(ns, t, put: put, delete: delete, replace: replace);

  @override
  Future<void> wipe(String ns) => _inner.wipe(ns);

  @override
  Future<void> close() => _inner.close();
}
