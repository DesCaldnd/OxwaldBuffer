import 'dart:typed_data';

import 'package:buffer_app/l10n/gen/app_localizations.dart';
import 'package:buffer_app/platform/native_files.dart';
import 'package:buffer_app/platform/platform_services.dart';
import 'package:buffer_app/state/providers.dart';
import 'package:buffer_app/ui/util/format.dart';
import 'package:buffer_app/ui/widgets/quota_bar.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';
import '../support/golden.dart';

const _gib = 1 << 30;

/// Fake content:// reader: claims any size, hands out one shared 1 MiB
/// buffer (nothing proportional to the file is allocated).
class _FakeReader implements UriReader {
  _FakeReader(this.size);
  final int size;
  static final _buf = Uint8List(1 << 20);
  final pos = <int, int>{};
  int reads = 0;
  final closed = <int>[];
  var _next = 1;

  @override
  Future<int> open(String uri) async {
    pos[_next] = 0;
    return _next++;
  }

  @override
  Future<Uint8List> read(int handle, int max) async {
    reads++;
    final p = pos[handle]!;
    final n = (size - p).clamp(0, max < _buf.length ? max : _buf.length);
    pos[handle] = p + n;
    return Uint8List.sublistView(_buf, 0, n);
  }

  @override
  Future<void> close(int handle) async => closed.add(handle);
}

PickedFile _f(String name, int size) =>
    PickedFile(path: '/src/$name', name: name, size: size);

void main() {
  group('4 GiB limits', () {
    const s = FilesState(
        supported: true,
        maxFileBytes: 4 * _gib,
        quota: FilesQuota(usedBytes: 0, quotaBytes: 20 * _gib));

    test('a 4 GiB file fits, one byte more does not', () {
      final p = planUploads([_f('a.iso', 4 * _gib), _f('b.iso', 4 * _gib + 1)], s);
      expect([for (final i in p.items) i.issue], [null, UploadIssue.tooLarge]);
    });

    test('five 4 GiB files fill the 20 GiB quota exactly; a sixth does not',
        () {
      final p = planUploads(
          [for (var i = 0; i < 6; i++) _f('$i.iso', 4 * _gib)], s);
      expect(p.accepted, hasLength(5));
      expect(p.acceptedBytes, 20 * _gib);
      expect(p.rejected.single.issue, UploadIssue.quota);
    });
  });

  group('ContentUriSource', () {
    test('streams lazily: a 4 GiB source only reads what is consumed',
        () async {
      final r = _FakeReader(4 * _gib);
      final src = ContentUriSource(r, 'content://x/1',
          name: 'big.iso', size: 4 * _gib);
      expect(src.size, 4 * _gib);
      var got = 0;
      await for (final b in src.openRead()) {
        got += b.length;
        if (got >= 3 << 20) break;
      }
      expect(got, 3 << 20);
      expect(r.reads, 3, reason: 'no read-ahead');
      expect(r.closed, [1], reason: 'handle closed on cancel');
    });

    test('reads to the end and closes', () async {
      final r = _FakeReader((2 << 20) + 5);
      final src =
          ContentUriSource(r, 'content://x/2', name: 'a', size: (2 << 20) + 5);
      final total = await src.openRead().fold<int>(0, (a, b) => a + b.length);
      expect(total, (2 << 20) + 5);
      expect(r.closed, [1]);
      expect(isContentUri(src.uri), isTrue);
      expect(isContentUri('/storage/emulated/0/a'), isFalse);
    });
  });

  group('FileActions with large files', () {
    late FakeBufferClient client;
    late MemoryFileSystem fs;
    late ProviderContainer c;

    setUp(() {
      client = FakeBufferClient(Samples.text());
      client.files.emit(client.files.state.copyWith(
          maxFileBytes: 4 * _gib,
          quota: const FilesQuota(usedBytes: 0, quotaBytes: 20 * _gib)));
      fs = MemoryFileSystem(desktop: false);
      c = ProviderContainer(
          overrides:
              fakeOverrides(client: client, fileSystem: fs, desktop: false));
      addTearDown(c.dispose);
      c.read(filesStateProvider);
    });

    test('4 GiB pick is sent without allocating it; STORAGE_FULL is not a '
        'quota error', () async {
      client.files.failNext['upload'] = const FileStorageFullException();
      final r = await c
          .read(fileActionsProvider)
          .uploadFiles([_f('big.iso', 4 * _gib)]);
      expect(r.message, ActionMessage.filesSending);
      await pumpEventQueue();
      expect(client.files.calls, ['upload']);
      expect(fs.calls.where((e) => e.startsWith('release')), isEmpty,
          reason: 'kept for «Повторить»');
    });

    test('temporary source is released after a successful upload', () async {
      fs.files['/src/a.bin'] = Uint8List(10);
      await c.read(fileActionsProvider).uploadFiles([_f('a.bin', 10)]);
      await pumpEventQueue();
      expect(fs.calls, contains('release:/src/a.bin'));
    });
  });

  test('STORAGE_FULL maps to its own message (typed and raw)', () {
    expect(fileFailureOf(const FileStorageFullException()).message,
        ActionMessage.storageFull);
    expect(
        failureOf(BufferApiException(8, null,
                reasonName: 'ERROR_REASON_STORAGE_FULL'))
            .message,
        ActionMessage.storageFull);
  });

  test('formatBytes: 4 ГБ, 20 ГБ, no «1024 МБ»', () {
    final l = lookupAppLocalizations(const Locale('ru'));
    expect(formatBytes(l, 4 * _gib), '4 ГБ');
    expect(formatBytes(l, 20 * _gib), '20 ГБ');
    expect(formatBytes(l, 4 * _gib - 1), '4 ГБ');
    expect(formatBytes(l, _gib - 1), '1 ГБ');
    expect(formatBytes(l, (1 << 20) - 1), '1 МБ');
    expect(formatBytes(l, (3 * _gib) ~/ 2), '1,5 ГБ');
    expect(formatBytes(l, 1500), '1,5 КБ');
  });

  testWidgets('QuotaBar with a 20 ГБ quota', (t) async {
    await pumpApp(
        t,
        const QuotaBar(
            quota: FilesQuota(usedBytes: 4 * _gib, quotaBytes: 20 * _gib),
            namespace: 'Семья'));
    expect(find.textContaining('4 ГБ'), findsOneWidget);
    expect(find.textContaining('из 20 ГБ'), findsOneWidget);
  });
}
