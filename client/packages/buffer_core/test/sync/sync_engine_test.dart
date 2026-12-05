import 'dart:async';
import 'dart:typed_data';

import 'package:buffer_core/api.dart';
import 'package:buffer_core/src/crypto/clip_crypto.dart' show ClipSequenceException;
import 'package:buffer_core/src/auth/session.dart';
import 'package:buffer_core/src/keys/key_state.dart';
import 'package:buffer_core/src/sync/models.dart';
import 'package:fixnum/fixnum.dart';
import 'package:grpc/grpc.dart';
import 'package:test/test.dart';

import '../support/fake/fake_server.dart';
import '../support/harness.dart';

Future<void> until(bool Function() cond, {String what = 'condition'}) async {
  final sw = Stopwatch()..start();
  while (!cond()) {
    if (sw.elapsed > const Duration(seconds: 5)) fail('timeout waiting for $what');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  late FakeBufferServer server;
  late TestDevice a;
  late TestDevice b;
  FakeNamespace ns() => server.namespaces['family']!;

  setUp(() async {
    server = FakeBufferServer();
    await server.addNamespace('family', 'pw');
    await server.start();
    a = TestDevice(server, name: 'A');
    b = TestDevice(server, name: 'B');
    await a.loginAndKeys();
    await b.loginAndKeys();
    await a.keys.sweep();
    await b.keys.syncEnvelopes();
  });
  tearDown(() async {
    await a.close();
    await b.close();
    await server.stop();
  });

  Future<void> online(TestDevice d) async {
    d.sync.start();
    await until(() => d.sync.connection == ConnectionStatus.online, what: 'online');
  }

  test('push from A reaches B via ClipAdded and decrypts (multi-chunk)', () async {
    await online(a);
    await online(b);
    final received = <ClipAddedEvent>[];
    b.sync.events.listen((e) {
      if (e is ClipAddedEvent) received.add(e);
    });
    const text = 'Привет! Это длинный текст, больше одного чанка 🚀';
    expect(await a.sync.push(ClipPayload.text(text)), PushResult.sent);
    expect(ns().clips.single.header.chunkCount, greaterThan(1));
    await until(() => received.isNotEmpty, what: 'ClipAdded');
    expect(received.single.fromSelf, isFalse);
    await until(() => b.sync.history.first.status == ClipItemStatus.ready,
        what: 'prefetch');
    expect(b.sync.history.first.payload!.text, text);
    expect(b.sync.history.first.previewLine, startsWith('Привет'));
    final fetched = await b.sync.fetch();
    expect(fetched.text, text);
    expect(a.sync.history.first.fromSelf, isTrue);
    expect(a.sync.current!.status, ClipItemStatus.ready);
  });

  test('dedup: auto push of the same content is skipped', () async {
    await online(a);
    expect(await a.sync.push(ClipPayload.text('x'), auto: true), PushResult.sent);
    expect(await a.sync.push(ClipPayload.text('x'), auto: true), PushResult.duplicate);
    expect(await a.sync.push(ClipPayload.text('x')), PushResult.sent);
    a.sync.rememberContent(Uint8List.fromList('y'.codeUnits));
    expect(await a.sync.push(ClipPayload.text('y'), auto: true), PushResult.duplicate);
    expect(ns().clips, hasLength(2));
  });

  test('received clip content is not auto-sent back (loop protection)', () async {
    await online(a);
    await online(b);
    await a.sync.push(ClipPayload.text('loop'));
    await until(() => b.sync.history.isNotEmpty && b.sync.history.first.payload != null);
    final p = await b.sync.fetch();
    b.sync.rememberContent(p.bytes);
    expect(await b.sync.push(ClipPayload.text('loop'), auto: true), PushResult.duplicate);
  });

  test('limits, empty and missing key', () async {
    // The checks are local, so nobody is online: an online device would
    // answer C's KeyRequested at once (no jitter in tests) and race C's
    // envelope sync, and C must stay keyless.
    ns().limits.maxTextBytes = Int64(3);
    a.sync.limits = ns().limits;
    await expectLater(a.sync.push(ClipPayload.text('toolong')),
        throwsA(isA<ClipTooLargeException>()));
    await expectLater(a.sync.push(ClipPayload.text('')),
        throwsA(isA<EmptyClipException>()));
    final c = TestDevice(server, name: 'C');
    await c.loginAndKeys();
    expect(c.keys.state.status, KeyStatus.waiting);
    await expectLater(c.sync.push(ClipPayload.text('a')),
        throwsA(isA<MissingKeyException>()));
    await c.close();
    expect(ClipTooLargeException(2, 1).toString(), contains('2'));
    expect(MissingKeyException(3).toString(), contains('3'));
    expect(EmptyClipException().toString(), isNotEmpty);
  });

  test('offline queue keeps only the last clip and flushes on reconnect', () async {
    final gate = Completer<void>();
    a.gate = gate.future;
    server.failNext['Subscribe'] = [const GrpcError.unavailable('down')];
    a.sync.start();
    await until(() => a.sync.connection == ConnectionStatus.reconnecting);
    expect(await a.sync.push(ClipPayload.text('one')), PushResult.queued);
    expect(await a.sync.push(ClipPayload.text('two')), PushResult.queued);
    expect(a.sync.queued!.text, 'two');
    final sent = <QueuedPushSentEvent>[];
    a.sync.events.listen((e) {
      if (e is QueuedPushSentEvent) sent.add(e);
    });
    gate.complete();
    await until(() => sent.isNotEmpty, what: 'flush');
    expect(ns().clips.single.header.plaintextSize.toInt(), 3);
    expect(a.sync.queued, isNull);
  });

  test('reconnect resumes with seq and generation; backoff on errors', () async {
    await online(b);
    await a.sync.push(ClipPayload.text('1')).catchError((_) => PushResult.queued);
    await until(() => b.sync.history.isNotEmpty);
    final lastSeq = b.sync.lastSeq;
    expect(lastSeq, greaterThan(0));
    server.failNext['Subscribe'] = [const GrpcError.unavailable('x')];
    ns().closeStreamsOf(b.auth.deviceId!, const GrpcError.unavailable('bye'));
    await until(() => b.sync.connection == ConnectionStatus.reconnecting);
    await until(() => b.sync.connection == ConnectionStatus.online);
    expect(b.delays, isNotEmpty);
    expect(b.sync.lastSubscribe!.resumeAfterSeq.toInt(), greaterThanOrEqualTo(lastSeq));
    expect(b.sync.lastSubscribe!.resumeGeneration, 'gen-1');
    expect(b.sync.lastWelcome!.resumed, isTrue);
  });

  test('token expiry on the stream → refresh and immediate resubscribe', () async {
    await online(b);
    final before = b.delays.length;
    ns().closeStreamsOf(b.auth.deviceId!,
        apiError(StatusCode.unauthenticated, ErrorReason.ERROR_REASON_TOKEN_EXPIRED));
    await until(() => server.calls.where((c) => c == 'Subscribe').length >= 2);
    await until(() => b.sync.connection == ConnectionStatus.online);
    expect(server.calls, contains('Refresh'));
    expect(b.delays.length, before);
  });

  test('password change → SessionInvalidated → stops, needs password', () async {
    await online(b);
    await server.changePassword('family', 'new');
    await until(() => b.sync.connection == ConnectionStatus.idle);
    expect(b.auth.state.status, SessionStatus.needsPassword);
    expect(b.auth.state.reason, SessionEndReason.passwordChanged);
  });

  test('revoked device stream closes and device wipes', () async {
    await online(b);
    await a.keys.revokeDevice(b.auth.deviceId!);
    await until(() => b.sync.connection == ConnectionStatus.idle);
    expect(b.auth.state.status, SessionStatus.revoked);
  });

  test('watchdog reconnects when no heartbeat arrives', () async {
    b.sync.watchdogOverride = const Duration(milliseconds: 150);
    await online(b);
    await until(() => server.calls.where((c) => c == 'Subscribe').length >= 2,
        what: 'resubscribe');
  });

  test('fresh welcome resyncs history; delete removes everywhere', () async {
    await online(a);
    await a.sync.push(ClipPayload.text('h1'));
    await a.sync.push(ClipPayload.image(Uint8List.fromList([1, 2, 3])));
    await online(b);
    await until(() => b.sync.history.length == 2);
    await until(() => b.sync.history.every((h) => h.status == ClipItemStatus.ready));
    expect(b.sync.history.first.payload!.isImage, isTrue);
    final deleted = <ClipDeletedEvent>[];
    a.sync.events.listen((e) {
      if (e is ClipDeletedEvent) deleted.add(e);
    });
    final deletedId = b.sync.history.first.id;
    await b.sync.deleteClip(deletedId);
    await b.sync.deleteClip(deletedId);
    expect(b.sync.history, hasLength(1));
    await until(() => deleted.isNotEmpty);
    expect(a.sync.history, hasLength(1));
  });

  test('makeCurrent re-sends an older clip', () async {
    await online(a);
    await a.sync.push(ClipPayload.text('old'));
    await a.sync.push(ClipPayload.text('new'));
    final old = a.sync.history.last;
    await a.sync.makeCurrent(old.id);
    expect(ns().clips.first.header.plaintextSize.toInt(), 3);
    await until(() => a.sync.history.first.payload?.text == 'old');
  });

  test('stale epoch on push → picks up new key and re-encrypts', () async {
    await online(a);
    // b is not subscribed, so it still believes epoch 1 is current.
    await a.keys.rotate(EpochReason.EPOCH_REASON_MANUAL);
    expect(b.keys.currentEpoch, 1);
    expect(await b.sync.push(ClipPayload.text('after rotation')), PushResult.sent);
    expect(ns().clips.first.header.epoch, 2);
  });

  group('round trips after a non-resumed Welcome', () {
    test('listing, envelopes and revision probe are requested together',
        () async {
      await online(a);
      await a.sync.push(ClipPayload.text('listed'));
      server.calls.clear();
      final hold = Completer<void>();
      server.holdListHistory = hold.future;
      b.sync.start();
      // While ListHistory is held, the other two requests are already out
      // (sequentially they would wait for the listing).
      await until(
          () =>
              server.listHistorySnapshots >= 1 &&
              server.calls.contains('GetEnvelopes') &&
              server.calls.contains('GetNamespaceParams'),
          what: 'concurrent requests');
      expect(b.sync.history, isEmpty, reason: 'applied only after the list');
      hold.complete();
      await until(
          () =>
              b.sync.history.length == 1 &&
              b.sync.history.single.status == ClipItemStatus.ready,
          what: 'listed + prefetched');
      expect(b.sync.history.single.payload!.text, 'listed');
    });

    test('a clip deleted while the probe runs is not brought back', () async {
      await online(a);
      await a.sync.push(ClipPayload.text('gone'));
      final id = ns().clips.single.header.clipId;
      final hold = Completer<void>();
      server.holdListHistory = hold.future;
      server.calls.clear();
      b.sync.start();
      await until(() => server.listHistorySnapshots >= 1, what: 'snapshot');
      await until(() => b.sync.connection == ConnectionStatus.online);
      await a.sync.deleteClip(id);
      await until(() => server.calls.where((c) => c == 'DeleteClip').isNotEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      hold.complete();
      // keys.sweep (ListDevices) follows the applied resync.
      await until(() => server.calls.contains('ListDevices'),
          what: 'resync done');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(b.sync.history.map((h) => h.id), isNot(contains(id)));
    });

    test('a failed listing leaves no unhandled error; resync works later',
        () async {
      server.failNext['ListHistory'] = [GrpcError.unavailable('down')];
      await online(b);
      await until(() => server.calls.contains('GetEnvelopes'),
          what: 'envelopes requested');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await online(a);
      await a.sync.push(ClipPayload.text('later'));
      await b.sync.resync();
      expect(b.sync.history.map((h) => h.id),
          contains(ns().clips.single.header.clipId));
    });
  });

  group('resync listing in flight (stale on arrival)', () {
    test('a clip announced meanwhile is kept', () async {
      await online(b);
      await until(() => server.listHistorySnapshots == 1, what: 'first resync');
      final hold = Completer<void>();
      server.holdListHistory = hold.future;
      final resync = b.sync.resync();
      await until(() => server.listHistorySnapshots == 2, what: 'snapshot');
      await online(a);
      await a.sync.push(ClipPayload.text('meanwhile'));
      final id = ns().clips.single.header.clipId;
      await until(() => b.sync.history.any((h) => h.id == id), what: 'ClipAdded');
      hold.complete();
      await resync;
      expect(b.sync.history.map((h) => h.id), [id]);
      await until(() => b.sync.history.single.status == ClipItemStatus.ready,
          what: 'prefetch');
      expect(b.sync.history.single.payload!.text, 'meanwhile');
    });

    test('a clip deleted meanwhile is not brought back', () async {
      await online(a);
      await a.sync.push(ClipPayload.text('gone'));
      final id = ns().clips.single.header.clipId;
      await online(b);
      await until(() => b.sync.history.any((h) => h.id == id), what: 'resync');
      final hold = Completer<void>();
      server.holdListHistory = hold.future;
      final snapshots = server.listHistorySnapshots;
      final resync = b.sync.resync();
      await until(() => server.listHistorySnapshots == snapshots + 1,
          what: 'snapshot');
      await a.sync.deleteClip(id);
      await until(() => b.sync.history.isEmpty, what: 'ClipDeleted');
      hold.complete();
      await resync;
      expect(b.sync.history, isEmpty);
    });

    test('a prefetch in flight does not bring back a clip deleted meanwhile',
        () async {
      await online(a);
      await a.sync.push(ClipPayload.text('gone'));
      final id = ns().clips.single.header.clipId;
      // B's post-Welcome resync lists the clip and prefetches it; the
      // Fetch snapshot is taken before the delete, the response arrives
      // after the ClipDeleted.
      final hold = Completer<void>();
      server.holdFetch = hold.future;
      final fetches = server.fetchSnapshots;
      await online(b);
      await until(() => server.fetchSnapshots == fetches + 1,
          what: 'prefetch snapshot');
      expect(b.sync.history.single.status, ClipItemStatus.loading);
      await a.sync.deleteClip(id);
      await until(() => b.sync.history.isEmpty, what: 'ClipDeleted');
      final download = b.sync.fetch(id); // joins the in-flight prefetch
      hold.complete();
      expect((await download).text, 'gone');
      expect(b.sync.history, isEmpty);
    });

    test('clips missing from the listing are dropped', () async {
      await online(a);
      await a.sync.push(ClipPayload.text('x'));
      await until(() => a.sync.history.isNotEmpty);
      ns().clips.clear();
      await a.sync.resync();
      expect(a.sync.history, isEmpty);
    });
  });

  test('fetch errors: tampered clip marks decryptFailed', () async {
    await online(a);
    await a.sync.push(ClipPayload.text('secret'));
    final id = ns().clips.first.header.clipId;
    final ch = ns().clipChunks[id]!;
    ch[0] = ch[0].deepCopy()..ciphertext = List.filled(ch[0].ciphertext.length, 0);
    // B comes online only after the tampering, so it can't fetch the intact clip first.
    await online(b);
    await until(() => b.sync.history.isNotEmpty &&
        b.sync.history.first.status == ClipItemStatus.decryptFailed);
    await expectLater(b.sync.fetch(id), throwsA(anything));
  });

  group('replay / substitution by the server (audit)', () {
    late String oldId;
    late String newId;

    /// A pushes an hour-old clip, then a fresh one; B is online with both
    /// decrypted.
    Future<void> twoClips() async {
      await online(a);
      a.fakeNow = DateTime.now().subtract(const Duration(hours: 1));
      await a.sync.push(ClipPayload.text('old'));
      oldId = ns().clips.first.header.clipId;
      a.fakeNow = null;
      await a.sync.push(ClipPayload.text('new'));
      newId = ns().clips.first.header.clipId;
      await online(b);
      await until(
          () =>
              b.sync.history.length == 2 &&
              b.sync.history.every((h) => h.status == ClipItemStatus.ready),
          what: 'B decrypted both');
      expect(b.sync.history.every((h) => !h.isReplay), isTrue);
    }

    ClipInfo infoOf(String id) =>
        ns().clips.firstWhere((c) => c.header.clipId == id);

    test('fetch of a clip id refuses another clip served for it', () async {
      await online(a);
      await a.sync.push(ClipPayload.text('one'));
      final one = ns().clips.first.header.clipId;
      await a.sync.push(ClipPayload.text('two'));
      final two = ns().clips.first.header.clipId;
      server.fetchSubstitute[two] = one;
      await expectLater(b.sync.fetch(two),
          throwsA(isA<ClipSequenceException>()));
      server.fetchSubstitute.clear();
      expect((await b.sync.fetch(two)).text, 'two');
    });

    test('an old clip re-announced as new is flagged isReplay', () async {
      await twoClips();
      final events = <ClipAddedEvent>[];
      b.sync.events.listen((e) {
        if (e is ClipAddedEvent) events.add(e);
      });
      ns().emit(Event(clipAdded: ClipAdded(clip: infoOf(oldId))));
      await until(() => events.isNotEmpty, what: 'replayed ClipAdded');
      expect(events.single.item.id, oldId);
      expect(events.single.isReplay, isTrue);
      expect(events.single.item.payload!.text, 'old');

      // A genuinely new clip is not.
      events.clear();
      await a.sync.push(ClipPayload.text('fresh'));
      await until(() => events.isNotEmpty, what: 'fresh ClipAdded');
      expect(events.single.isReplay, isFalse);
    });

    test('announced header with a forged fresh created_at is not trusted',
        () async {
      await twoClips();
      final events = <ClipAddedEvent>[];
      b.sync.events.listen((e) {
        if (e is ClipAddedEvent) events.add(e);
      });
      final forged = infoOf(oldId).deepCopy()
        ..header.createdAt = Timestamp.fromDateTime(DateTime.now().toUtc());
      ns().emit(Event(clipAdded: ClipAdded(clip: forged)));
      await until(() => events.isNotEmpty, what: 'forged ClipAdded');
      expect(events.single.isReplay, isTrue);
      // The authenticated header is kept.
      final h = b.sync.history.firstWhere((h) => h.id == oldId);
      expect(h.info.header.createdAt, infoOf(oldId).header.createdAt);
    });

    test('forged header for an unseen clip fails on fetch', () async {
      await online(a);
      await a.sync.push(ClipPayload.text('x'));
      final id = ns().clips.first.header.clipId;
      final real = ns().clips.first;
      // B learns a header with a different created_at, the server then
      // serves the authentic clip for it.
      ns().clips[0] = real.deepCopy()
        ..header.createdAt = Timestamp.fromDateTime(
            DateTime.now().toUtc().add(const Duration(seconds: 1)));
      await b.sync.resync();
      ns().clips[0] = real;
      await expectLater(
          b.sync.fetch(id), throwsA(isA<ClipSequenceException>()));
    });

    test('"latest" older than the newest seen is not treated as new',
        () async {
      await twoClips();
      // Server orders the old clip first (receivedAt is not authenticated).
      ns().clips.firstWhere((c) => c.header.clipId == oldId).receivedAt =
          Timestamp.fromDateTime(
              DateTime.now().toUtc().add(const Duration(minutes: 1)));
      await b.sync.resync();
      expect(b.sync.current!.id, oldId);
      expect((await b.sync.fetch()).text, 'new');

      // Nothing cached: the old clip served as latest is downloaded but
      // flagged.
      for (final id in [oldId, newId]) {
        ns().emit(Event(
            clipDeleted: ClipDeleted(
                clipId: id,
                reason: ClipDeletedReason.CLIP_DELETED_REASON_USER)));
      }
      await until(() => b.sync.history.isEmpty, what: 'history cleared');
      server.fetchSubstitute[''] = oldId;
      expect((await b.sync.fetch()).text, 'old');
      expect(b.sync.history.single.isReplay, isTrue);
    });
  });

  test('pull offline uses cache; stop sets idle', () async {
    await online(a);
    await a.sync.push(ClipPayload.text('cached'));
    await a.sync.stop();
    expect(a.sync.connection, ConnectionStatus.idle);
    expect((await a.sync.fetch()).text, 'cached');
  });
}
