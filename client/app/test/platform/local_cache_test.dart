import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:buffer_app/platform/stores.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('buffer_app_cache'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('opens a SQLite cache file in the support directory, kept on reopen',
      () async {
    final support = Directory('${dir.path}/support');
    final c = await openLocalCache(directory: () async => support);
    expect(c, isA<SqliteLocalCache>());
    expect(File('${support.path}/$localCacheFileName').existsSync(), isTrue);
    await c.write('ns', CacheTable.clips,
        put: {'a': Uint8List.fromList(utf8.encode('x'))});
    await c.close();
    final again = await openLocalCache(directory: () async => support);
    expect((await again.read('ns', CacheTable.clips)).keys, ['a']);
    await again.close();
  });

  test('falls back to memory when the directory is unavailable', () async {
    final c = await openLocalCache(
        directory: () async => throw const FileSystemException('denied'));
    expect(c, isA<InMemoryLocalCache>());
  });

  test('rows sealed without the namespace cache key are never readable',
      () async {
    final support = Directory('${dir.path}/support');
    final cache = await openLocalCache(directory: () async => support);
    // The persisted rows are encrypted with a key from the secure store;
    // without it nothing is shown (and leftovers are dropped).
    await cache.write('ns-1', CacheTable.clips,
        put: {'c': Uint8List.fromList(List.filled(40, 1))});
    final secrets = NamespaceSecrets(InMemorySecureStore(), 'ns-1');
    final view = NamespaceCache(store: cache, secrets: secrets);
    expect(await view.read(CacheTable.clips), isEmpty);
    expect(await cache.read('ns-1', CacheTable.clips), isEmpty);
    await cache.close();
  });
}
