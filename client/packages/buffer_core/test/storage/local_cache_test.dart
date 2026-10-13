import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:buffer_core/buffer_core.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

Uint8List b(String s) => Uint8List.fromList(utf8.encode(s));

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

void contract(String name, LocalCache Function() create) {
  group('$name (LocalCache contract)', () {
    late LocalCache c;
    setUp(() => c = create());
    tearDown(() => c.close());

    test('put, read, replace a row, delete', () async {
      expect(await c.read('ns1', CacheTable.clips), isEmpty);
      await c.write('ns1', CacheTable.clips, put: {'a': b('1'), 'b': b('2')});
      await c.write('ns1', CacheTable.clips, put: {'a': b('3')});
      var rows = await c.read('ns1', CacheTable.clips);
      expect(rows.map((k, v) => MapEntry(k, utf8.decode(v))),
          {'a': '3', 'b': '2'});
      await c.write('ns1', CacheTable.clips, delete: ['a', 'missing']);
      rows = await c.read('ns1', CacheTable.clips);
      expect(rows.keys, ['b']);
    });

    test('replace drops the old rows atomically with the new ones', () async {
      await c.write('ns1', CacheTable.devices, put: {'x': b('1'), 'y': b('2')});
      await c.write('ns1', CacheTable.devices,
          put: {'z': b('3')}, replace: true);
      expect((await c.read('ns1', CacheTable.devices)).keys, ['z']);
    });

    test('tables and namespaces are separate; wipe is per namespace',
        () async {
      await c.write('ns1', CacheTable.clips, put: {'a': b('c1')});
      await c.write('ns1', CacheTable.files, put: {'a': b('f1')});
      await c.write('ns1', CacheTable.meta, put: {'epoch': b('m1')});
      await c.write('ns2', CacheTable.clips, put: {'a': b('c2')});
      expect(utf8.decode((await c.read('ns1', CacheTable.files))['a']!), 'f1');
      expect(utf8.decode((await c.read('ns2', CacheTable.clips))['a']!), 'c2');
      await c.wipe('ns1');
      for (final t in CacheTable.values) {
        expect(await c.read('ns1', t), isEmpty);
      }
      expect((await c.read('ns2', CacheTable.clips)).keys, ['a']);
    });

    test('large blobs round-trip', () async {
      final big = Uint8List.fromList(List.generate(3 << 20, (i) => i * 7));
      await c.write('ns', CacheTable.clips, put: {'big': big});
      expect((await c.read('ns', CacheTable.clips))['big'], big);
    });
  });
}

void main() {
  contract('InMemoryLocalCache', InMemoryLocalCache.new);
  contract('SqliteLocalCache', SqliteLocalCache.inMemory);

  group('SqliteLocalCache', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('buffer_cache'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('persists across reopen of the file', () async {
      final path = '${dir.path}/cache.sqlite3';
      final c = SqliteLocalCache.open(path);
      await c.write('ns', CacheTable.clips, put: {'a': b('kept')});
      await c.close();
      final c2 = SqliteLocalCache.open(path);
      expect(utf8.decode((await c2.read('ns', CacheTable.clips))['a']!),
          'kept');
      expect(c2.database.userVersion, SqliteLocalCache.schemaVersion);
      await c2.close();
      await expectLater(c2.read('ns', CacheTable.clips), throwsStateError);
    });

    test('a corrupt file is replaced by an empty cache', () async {
      final path = '${dir.path}/cache.sqlite3';
      File(path).writeAsBytesSync(List.filled(4096, 0x42));
      final c = SqliteLocalCache.open(path);
      expect(await c.read('ns', CacheTable.clips), isEmpty);
      await c.write('ns', CacheTable.clips, put: {'a': b('1')});
      expect((await c.read('ns', CacheTable.clips)).keys, ['a']);
      await c.close();
    });

    test('schema version is recorded; migrations run in order once',
        () async {
      final path = '${dir.path}/cache.sqlite3';
      final c = SqliteLocalCache.open(path);
      await c.write('ns', CacheTable.clips, put: {'a': b('v1 row')});
      await c.close();

      // A later app version adds a step: existing rows survive.
      var ran = 0;
      final v2 = [
        ...SqliteLocalCache.migrations,
        (Database db) {
          ran++;
          db.execute('ALTER TABLE clips ADD COLUMN extra INTEGER');
        },
      ];
      final c2 = SqliteLocalCache.open(path, migrations: v2);
      expect(c2.database.userVersion, 2);
      expect(ran, 1);
      expect((await c2.read('ns', CacheTable.clips)).keys, ['a']);
      await c2.close();
      final c3 = SqliteLocalCache.open(path, migrations: v2);
      expect(ran, 1, reason: 'already at version 2');
      await c3.close();
    });

    test('a failing migration is rolled back', () async {
      final db = sqlite3.openInMemory();
      expect(
          () => SqliteLocalCache.forDatabase(db, migrations: [
                (d) => d.execute('CREATE TABLE t (x)'),
                (d) => throw StateError('boom'),
              ]),
          throwsStateError);
    });

    test('a database from a newer app version is recreated', () async {
      final path = '${dir.path}/cache.sqlite3';
      final raw = sqlite3.open(path);
      raw.execute('CREATE TABLE clips (whatever TEXT)');
      raw.execute("INSERT INTO clips VALUES ('future')");
      raw.userVersion = 99;
      raw.close();
      final c = SqliteLocalCache.open(path);
      expect(c.database.userVersion, SqliteLocalCache.schemaVersion);
      expect(await c.read('ns', CacheTable.clips), isEmpty);
      await c.write('ns', CacheTable.clips, put: {'a': b('1')});
      await c.close();
    });
  });

  group('NamespaceCache (encryption at rest)', () {
    late SqliteLocalCache store;
    late InMemorySecureStore secure;
    late NamespaceSecrets secrets;
    late NamespaceCache cache;
    setUp(() {
      store = SqliteLocalCache.inMemory();
      secure = InMemorySecureStore();
      secrets = NamespaceSecrets(secure, 'ns-1');
      cache = NamespaceCache(store: store, secrets: secrets);
    });
    tearDown(() => store.close());

    List<Uint8List> raw() => [
          for (final r in store.database.select('SELECT data FROM clips'))
            r['data'] as Uint8List
        ];

    test('round trip; the database holds only ciphertext', () async {
      await cache.write(CacheTable.clips,
          put: {'c1': b('top secret clipboard'), 'c2': b('second')});
      expect(await secrets.readCacheKey(), hasLength(32));
      final blobs = raw();
      expect(blobs, hasLength(2));
      for (final x in blobs) {
        expect(containsBytes(x, utf8.encode('secret')), isFalse);
        expect(x[0], 1, reason: 'format version');
      }
      final rows = await cache.read(CacheTable.clips);
      expect(utf8.decode(rows['c1']!), 'top secret clipboard');
      expect(utf8.decode(rows['c2']!), 'second');
      // A fresh instance (restart) reads with the stored key.
      final again = NamespaceCache(store: store, secrets: secrets);
      expect((await again.read(CacheTable.clips)).length, 2);
    });

    test('rows are sealed/opened concurrently (async AEAD pipelined)',
        () async {
      final prev = aeadBackend;
      final slow = _SlowAead();
      aeadBackend = slow;
      addTearDown(() => aeadBackend = prev);
      final put = {for (var i = 0; i < 150; i++) 'r$i': b('row $i')};
      await cache.write(CacheTable.clips, put: put);
      expect(slow.maxInFlight, NamespaceCache.batch);
      // One tampered row among them is still dropped alone.
      final rows = await store.read('ns-1', CacheTable.clips);
      await store.write('ns-1', CacheTable.clips,
          put: {'r7': Uint8List.fromList(rows['r7']!)..[20] ^= 1});
      slow.maxInFlight = 0;
      final got = await cache.read(CacheTable.clips);
      expect(slow.maxInFlight, NamespaceCache.batch);
      expect(got.length, 149);
      for (final e in put.entries) {
        if (e.key == 'r7') continue;
        expect(utf8.decode(got[e.key]!), utf8.decode(e.value));
      }
      expect((await store.read('ns-1', CacheTable.clips)).keys,
          isNot(contains('r7')));
    });

    test('same plaintext gives different ciphertexts (random nonces)',
        () async {
      await cache.write(CacheTable.clips, put: {'a': b('x'), 'b': b('x')});
      final r = raw();
      expect(r[0], isNot(equals(r[1])));
    });

    test('rows moved to another id / table / namespace do not open',
        () async {
      await cache.write(CacheTable.clips, put: {'a': b('A'), 'b': b('B')});
      final rows = await store.read('ns-1', CacheTable.clips);
      // Swap a and b; copy a into files and into another namespace.
      await store.write('ns-1', CacheTable.clips,
          put: {'a': rows['b']!, 'b': rows['a']!});
      await store.write('ns-1', CacheTable.files, put: {'a': rows['a']!});
      final other = NamespaceSecrets(secure, 'ns-2');
      await other.writeCacheKey((await secrets.readCacheKey())!);
      await store.write('ns-2', CacheTable.clips, put: {'a': rows['a']!});
      expect(await cache.read(CacheTable.clips), isEmpty);
      expect(await cache.read(CacheTable.files), isEmpty);
      expect(
          await NamespaceCache(store: store, secrets: other)
              .read(CacheTable.clips),
          isEmpty);
      // Unreadable rows are deleted.
      expect(await store.read('ns-1', CacheTable.clips), isEmpty);
    });

    test('tampered or truncated rows are dropped', () async {
      await cache.write(CacheTable.clips,
          put: {'a': b('A'), 'b': b('B'), 'c': b('C')});
      final rows = await store.read('ns-1', CacheTable.clips);
      final t = Uint8List.fromList(rows['a']!)..[20] ^= 1;
      await store.write('ns-1', CacheTable.clips,
          put: {'a': t, 'b': Uint8List.sublistView(rows['b']!, 0, 10)});
      final got = await cache.read(CacheTable.clips);
      expect(got.keys, ['c']);
    });

    test('wrong key fails safely: nothing returned, rows deleted', () async {
      await cache.write(CacheTable.clips, put: {'a': b('A')});
      await secrets.writeCacheKey(List.filled(32, 1));
      final fresh = NamespaceCache(store: store, secrets: secrets);
      expect(await fresh.read(CacheTable.clips), isEmpty);
      expect(await store.read('ns-1', CacheTable.clips), isEmpty);
    });

    test('missing key (secrets wiped) wipes leftover rows', () async {
      await cache.write(CacheTable.clips, put: {'a': b('A')});
      await cache.write(CacheTable.meta, put: {'epoch': b('E')});
      await secrets.wipe();
      final fresh = NamespaceCache(store: store, secrets: secrets);
      expect(await fresh.read(CacheTable.clips), isEmpty);
      expect(await store.read('ns-1', CacheTable.meta), isEmpty);
    });

    test('wipeDeviceState drops the cache key', () async {
      await cache.write(CacheTable.clips, put: {'a': b('A')});
      await secrets.wipeDeviceState();
      expect(await secrets.readCacheKey(), isNull);
    });

    test('wipe deletes rows and key; a new key is used afterwards', () async {
      await cache.write(CacheTable.clips, put: {'a': b('A')});
      final k1 = await secrets.readCacheKey();
      await cache.wipe();
      expect(await secrets.readCacheKey(), isNull);
      expect(await store.read('ns-1', CacheTable.clips), isEmpty);
      await cache.write(CacheTable.clips, put: {'b': b('B')});
      expect(await secrets.readCacheKey(), isNot(equals(k1)));
      expect((await cache.read(CacheTable.clips)).keys, ['b']);
    });
  });
}

/// Asynchronous AEAD (like the Android platform-channel backend): each call
/// yields to the event loop first; records how many overlap.
class _SlowAead implements AeadBackend {
  static const _inner = DartAeadBackend();
  int _inFlight = 0;
  int maxInFlight = 0;

  @override
  String get name => 'slow';

  Future<Uint8List> _run(Future<Uint8List> Function() f) async {
    _inFlight++;
    if (_inFlight > maxInFlight) maxInFlight = _inFlight;
    try {
      await Future<void>.delayed(Duration.zero);
      return await f();
    } finally {
      _inFlight--;
    }
  }

  @override
  Future<Uint8List> aes256GcmEncrypt(Uint8List key, Uint8List nonce,
          Uint8List plaintext, Uint8List aad) =>
      _run(() => _inner.aes256GcmEncrypt(key, nonce, plaintext, aad));

  @override
  Future<Uint8List> aes256GcmDecrypt(
          Uint8List key, Uint8List nonce, Uint8List sealed, Uint8List aad) =>
      _run(() => _inner.aes256GcmDecrypt(key, nonce, sealed, aad));
}
