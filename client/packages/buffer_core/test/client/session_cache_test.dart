import 'dart:async';
import 'dart:typed_data';

import 'package:buffer_core/buffer_core.dart';
import 'package:test/test.dart';

import '../support/fake/fake_server.dart';
import '../support/harness.dart';

Future<void> until(bool Function() c, {String what = 'condition'}) async {
  final sw = Stopwatch()..start();
  while (!c()) {
    if (sw.elapsed > const Duration(seconds: 5)) fail('timeout: $what');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

int _n = 0;

HistoryItem item(String text,
    {int ttl = 0,
    Duration age = Duration.zero,
    DateTime? expiresAt,
    bool withPayload = true,
    bool fromSelf = false,
    bool replay = false,
    SignatureStatus? signature,
    bool received = true}) {
  final t = DateTime.now().toUtc().subtract(age);
  final info = ClipInfo(
    header: ClipHeader(
      clipId: 'clip-${_n++}',
      epoch: 1,
      kind: ClipKind.CLIP_KIND_TEXT,
      mime: 'text/plain',
      createdAt: Timestamp.fromDateTime(t),
      sensitiveTtlSeconds: ttl,
      senderDeviceId: 'dev-x',
    ),
    senderDisplayName: 'Phone',
  );
  if (received) info.receivedAt = Timestamp.fromDateTime(t);
  if (expiresAt != null) info.expiresAt = Timestamp.fromDateTime(expiresAt);
  return HistoryItem(
    info: info,
    status: withPayload ? ClipItemStatus.ready : ClipItemStatus.encrypted,
    payload: withPayload ? ClipPayload.text(text) : null,
    fromSelf: fromSelf,
    isReplay: replay,
    signature: signature,
  );
}

void main() {
  group('codecs', () {
    test('clip round trip keeps info, flags, signature and payload', () {
      final h = item('héllo 👋',
          fromSelf: true,
          replay: true,
          signature: SignatureStatus.revokedSender);
      final d = SessionCache.decodeClip(SessionCache.encodeClip(h));
      expect(d.info, h.info);
      expect(d.payload!.text, 'héllo 👋');
      expect(d.payload!.mime, textMime);
      expect(d.status, ClipItemStatus.ready);
      expect(d.fromSelf, isTrue);
      expect(d.isReplay, isTrue);
      expect(d.signature, SignatureStatus.revokedSender);
    });

    test('image payload and metadata-only clip', () {
      final img = HistoryItem(
          info: item('x').info,
          status: ClipItemStatus.ready,
          payload: ClipPayload.image(Uint8List.fromList([1, 2, 3]),
              mime: 'image/jpeg'));
      final d = SessionCache.decodeClip(SessionCache.encodeClip(img));
      expect(d.payload!.kind, ClipKind.CLIP_KIND_IMAGE);
      expect(d.payload!.mime, 'image/jpeg');
      expect(d.payload!.bytes, [1, 2, 3]);
      expect(d.signature, isNull);

      final meta = SessionCache.decodeClip(
          SessionCache.encodeClip(item('y', withPayload: false)));
      expect(meta.payload, isNull);
      expect(meta.status, ClipItemStatus.encrypted);
    });

    test('payloads above the cap are stored without content', () {
      final h = item('0123456789');
      final d = SessionCache.decodeClip(
          SessionCache.encodeClip(h, maxPayloadBytes: 5));
      expect(d.payload, isNull);
      expect(d.status, ClipItemStatus.encrypted);
      expect(d.info, h.info);
    });

    test('malformed records throw FormatException', () {
      final e = SessionCache.encodeClip(item('abc'));
      expect(() => SessionCache.decodeClip(Uint8List.sublistView(e, 0, 7)),
          throwsFormatException);
      expect(() => SessionCache.decodeClip(Uint8List.fromList([...e, 0])),
          throwsFormatException);
      expect(() => SessionCache.decodeClip(Uint8List.fromList([9, ...e])),
          throwsFormatException);
    });

    test('file entry and quota round trip', () {
      final info = FileInfo(
          header: FileHeader(fileId: 'f1', epoch: 2),
          receivedAt: Timestamp.fromDateTime(DateTime.utc(2026)));
      final f = SessionCache.decodeFile(SessionCache.encodeFile(
          CachedFileEntry(info,
              fromSelf: true, signature: SignatureStatus.verified)));
      expect(f.info, info);
      expect(f.fromSelf, isTrue);
      expect(f.signature, SignatureStatus.verified);
      final q = SessionCache.decodeQuota(SessionCache.encodeQuota(
          const FilesQuota(usedBytes: 1 << 40, quotaBytes: 5 << 40)));
      expect(q, const FilesQuota(usedBytes: 1 << 40, quotaBytes: 5 << 40));
    });

    test('what is persisted: no sensitive, pending or failed own clips', () {
      expect(SessionCache.persistable(item('a')), isTrue);
      expect(SessionCache.persistable(item('a', withPayload: false)), isTrue);
      expect(SessionCache.persistable(item('s', ttl: 60)), isFalse);
      expect(SessionCache.persistable(item('p', received: false)), isFalse);
      final up = item('u');
      expect(
          SessionCache.persistable(
              up.copyWith(status: ClipItemStatus.uploadFailed)),
          isFalse);
      expect(
          SessionCache.persistable(up.copyWith(status: ClipItemStatus.uploading)),
          isFalse);
    });
  });

  group('SyncEngine.seed', () {
    late FakeBufferServer server;
    late TestDevice a;

    setUp(() async {
      server = FakeBufferServer();
      await server.addNamespace('family', 'pw');
      await server.start();
      a = TestDevice(server, name: 'A');
      await a.loginAndKeys();
    });
    tearDown(() async {
      await a.close();
      await server.stop();
    });

    test('publishes history without ClipAddedEvent; drops sensitive/expired',
        () async {
      final events = <SyncEvent>[];
      a.sync.events.listen(events.add);
      final published = <List<HistoryItem>>[];
      a.sync.historyChanges.listen(published.add);
      final normal = item('normal', age: const Duration(minutes: 1));
      final meta = item('meta', withPayload: false);
      final secret = item('secret', ttl: 300);
      final expired = item('old',
          age: const Duration(days: 2),
          expiresAt: DateTime.now().subtract(const Duration(hours: 1)));
      a.sync.seed([normal, secret, expired, meta]);
      expect(a.sync.history.map((h) => h.id), [meta.id, normal.id]);
      expect(identical(a.sync.history.last, normal), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(published, hasLength(1));
      expect(events, isEmpty);
      // Cached content is served without the server.
      server.calls.clear();
      expect((await a.sync.fetch(normal.id)).text, 'normal');
      expect(server.calls, isNot(contains('Fetch')));
    });

    test('ignored once the history is known', () async {
      a.sync.seed([item('first')]);
      a.sync.seed([item('second'), item('third')]);
      expect(a.sync.history.map((h) => h.payload!.text), ['first']);
    });

    test('online resync keeps cached payloads and drops deleted clips',
        () async {
      // Real clips on the server, then a fresh device seeded from a cache.
      final b = TestDevice.withStore(server, a.store, 'A2');
      a.sync.start();
      await until(() => a.sync.connection == ConnectionStatus.online);
      await a.sync.push(ClipPayload.text('one'));
      await a.sync.push(ClipPayload.text('two'));
      final cached = [
        for (final h in a.sync.history)
          SessionCache.decodeClip(SessionCache.encodeClip(h))
      ];
      final ghost = item('deleted on the server');
      await a.sync.stop();

      await b.loginAndKeys();
      b.sync.seed([...cached, ghost]);
      expect(b.sync.history, hasLength(3));
      final events = <SyncEvent>[];
      b.sync.events.listen(events.add);
      server.calls.clear();
      b.sync.start();
      await until(() => b.sync.connection == ConnectionStatus.online);
      await until(() => b.sync.history.length == 2, what: 'ghost removed');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(b.sync.history.map((h) => h.payload?.text), ['two', 'one']);
      expect(server.calls, isNot(contains('Fetch')));
      expect(events.whereType<ClipAddedEvent>(), isEmpty);
      await b.close();
    });
  });
}
