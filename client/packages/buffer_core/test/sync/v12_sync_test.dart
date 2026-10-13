import 'dart:async';
import 'dart:convert';

import 'package:buffer_core/api.dart';
import 'package:buffer_core/crypto.dart';
import 'package:buffer_core/src/api/errors.dart';
import 'package:buffer_core/src/sync/sync_engine.dart';
import 'package:fixnum/fixnum.dart';
import 'package:grpc/grpc.dart';
import 'package:test/test.dart';

import '../support/fake/fake_server.dart';
import '../support/harness.dart';

Future<void> until(bool Function() cond, {String what = 'condition'}) async {
  final sw = Stopwatch()..start();
  while (!cond()) {
    if (sw.elapsed > const Duration(seconds: 5)) {
      fail('timeout waiting for $what');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

/// Manually fired timer (sensitive expiry tests).
class FakeTimer implements Timer {
  FakeTimer(this.duration, this.callback);
  final Duration duration;
  final void Function() callback;
  bool cancelled = false;
  bool fired = false;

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

/// Encrypts [plaintext] like a (possibly malicious) member would.
Future<(ClipHeader, List<EncryptedChunk>)> craft(TestDevice d,
    {required ClipKind kind,
    required String mime,
    required List<int> plaintext}) async {
  final h = newClipHeader(
      clipId: uuidV7(),
      epoch: d.keys.currentEpoch,
      senderDeviceId: d.auth.deviceId!,
      kind: kind,
      mime: mime,
      plaintextSize: plaintext.length,
      chunkSize: 64);
  final chunks = await ClipEncryptor(
          namespace: 'family', key: d.keys.currentKey!, header: h)
      .encrypt(plaintext)
      .toList();
  return (h, chunks);
}

/// Stores a clip on the server without announcing it.
ClipInfo inject(FakeNamespace ns, ClipHeader h, List<EncryptedChunk> chunks) {
  final info = ClipInfo(
      header: h, receivedAt: ts(DateTime.now()), senderDisplayName: 'A');
  ns.clips.insert(0, info);
  ns.clipChunks[h.clipId] = chunks;
  return info;
}

void main() {
  late FakeBufferServer server;
  late TestDevice a;
  late TestDevice b;
  late List<FakeTimer> timersA;
  late List<FakeTimer> timersB;
  FakeNamespace ns() => server.namespaces['family']!;

  setUp(() async {
    server = FakeBufferServer();
    await server.addNamespace('family', 'pw');
    await server.start();
    timersA = [];
    timersB = [];
    a = TestDevice(server, name: 'A')
      ..syncTimer = (d, f) {
        final t = FakeTimer(d, f);
        timersA.add(t);
        return t;
      };
    b = TestDevice(server, name: 'B')
      ..syncTimer = (d, f) {
        final t = FakeTimer(d, f);
        timersB.add(t);
        return t;
      };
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
    await until(() => d.sync.connection == ConnectionStatus.online,
        what: 'online');
  }

  Future<HistoryItem> readyOn(TestDevice d, String id) async {
    await until(
        () => d.sync.history
            .any((h) => h.id == id && h.status == ClipItemStatus.ready),
        what: 'clip $id ready');
    return d.sync.history.firstWhere((h) => h.id == id);
  }

  group('signatures (CONTRACT.md §13.3)', () {
    test('push carries a trailer; receiver verifies', () async {
      await online(a);
      await online(b);
      expect(a.sync.signsContent, isTrue);
      final out = await a.sync.pushClip(ClipPayload.text('signed text'));
      expect(out.result, PushResult.sent);
      expect(out.signed, isTrue);
      expect(ns().clipSignatures[out.clipId], hasLength(64));
      expect(ns().clips.first.signed, isTrue);
      final item = await readyOn(b, out.clipId!);
      expect(item.signature, SignatureStatus.verified);
      expect(item.signed, isTrue);
      expect(item.canAutoCopy, isTrue);
      expect(a.sync.history.first.signature, SignatureStatus.verified);
    });

    test('tampered signature → invalid, never auto-copied', () async {
      await online(a);
      await online(b);
      ns().tamperSignature = List.filled(64, 1);
      final out = await a.sync.pushClip(ClipPayload.text('x'));
      final item = await readyOn(b, out.clipId!);
      expect(item.signature, SignatureStatus.invalid);
      expect(item.canAutoCopy, isFalse);
    });

    test('stripped trailer from a signing device → missing, no auto-copy',
        () async {
      await online(a);
      final out = await a.sync.pushClip(ClipPayload.text('x'));
      ns().clipSignatures.clear();
      await b.sync.fetch(out.clipId);
      final item = b.sync.history.firstWhere((h) => h.id == out.clipId);
      expect(item.signature, SignatureStatus.missing);
      expect(item.signature!.untrusted, isTrue);
      expect(item.canAutoCopy, isFalse);
    });

    test('downgrade to pre-v1.2 is sticky: signatures still requested, '
        'unsigned content of a signing device is missing', () async {
      expect(b.auth.v12Seen, isTrue);
      server.contractRevision = 0;
      await a.auth.probeContractRevision();
      await b.auth.probeContractRevision();
      expect(b.auth.supportsV12, isFalse);
      expect(b.auth.downgradeSuspected, isTrue);
      expect(b.auth.signaturesExpected, isTrue);
      final out = await a.sync.pushClip(ClipPayload.text('old'));
      expect(out.signed, isFalse);
      expect(ns().clipSignatures, isEmpty);
      ns().fetchIncludeSignature.clear();
      final p = await b.sync.fetch(out.clipId);
      expect(p.text, 'old');
      expect(ns().fetchIncludeSignature, [true]);
      final item = b.sync.history.first;
      expect(item.signature, SignatureStatus.missing);
      expect(item.canAutoCopy, isFalse);
      // Persisted: a restored session keeps the suspicion.
      final restored = await b.secrets.readV12Seen();
      expect(restored, isTrue);
    });

    test('a signer hidden by the server stays a signer', () async {
      await b.keys.refreshDevices(); // b notes a as a signer
      ns().devices[a.auth.deviceId]!.info
        ..signingPublicKey = []
        ..signingKeyProof = [];
      final (h, chunks) = await craft(a,
          kind: ClipKind.CLIP_KIND_TEXT,
          mime: 'text/plain; charset=utf-8',
          plaintext: utf8.encode('forged'));
      inject(ns(), h, chunks);
      await b.keys.deviceInfo(a.auth.deviceId!, refresh: true);
      await b.sync.fetch(h.clipId);
      final item = b.sync.history.firstWhere((x) => x.id == h.clipId);
      expect(item.signature, SignatureStatus.missing);
      expect(item.canAutoCopy, isFalse);
    });

    test('sender without a signing key (≤ 1.3) stays neutral unverified',
        () async {
      final c = TestDevice(server, name: 'C');
      await c.loginAndKeys();
      await a.keys.sweep();
      await c.keys.syncEnvelopes();
      // c behaves like a 1.3 client: no key on the server, no trailer.
      ns().devices[c.auth.deviceId]!.info
        ..signingPublicKey = []
        ..signingKeyProof = [];
      final (h, chunks) = await craft(c,
          kind: ClipKind.CLIP_KIND_TEXT,
          mime: 'text/plain; charset=utf-8',
          plaintext: utf8.encode('old client'));
      inject(ns(), h, chunks);
      final fresh = TestDevice(server, name: 'D');
      await fresh.loginAndKeys();
      await a.keys.sweep();
      await fresh.keys.syncEnvelopes();
      await fresh.sync.fetch(h.clipId);
      final item = fresh.sync.history.firstWhere((x) => x.id == h.clipId);
      expect(item.signature, SignatureStatus.unverified);
      expect(item.canAutoCopy, isTrue);
      await fresh.close();
      await c.close();
    });

    test('messages after the trailer are a sequence error', () async {
      final out = await a.sync.pushClip(ClipPayload.text('abc'));
      ns().fetchExtra
          .add(FetchResponse(chunk: ns().clipChunks[out.clipId]!.first));
      await expectLater(b.sync.fetch(out.clipId),
          throwsA(isA<ClipSequenceException>()));
      ns().fetchExtra
        ..clear()
        ..add(FetchResponse(info: ns().clips.first));
      ns().clipSignatures.clear();
      await expectLater(b.sync.fetch(out.clipId),
          throwsA(isA<ClipSequenceException>()));
    });

    test('heartbeat server time feeds serverNow', () async {
      await online(b);
      final t = DateTime.now().toUtc().add(const Duration(hours: 5));
      ns().emit(Event(heartbeat: Heartbeat(serverTime: ts(t))));
      await until(
          () => b.auth.serverNow().difference(t).inSeconds.abs() < 2,
          what: 'skew applied');
    });

    test('a signature trailer out of place is a sequence error', () async {
      await online(a);
      final out = await a.sync.pushClip(ClipPayload.text('abc'));
      // Signature before the last chunk: move the chunk list short.
      final chunks = ns().clipChunks[out.clipId]!;
      ns().clipChunks[out.clipId!] = chunks.sublist(0, chunks.length - 1);
      await expectLater(b.sync.fetch(out.clipId),
          throwsA(isA<ClipSequenceException>()));
    });
  });

  group('rich text (CONTRACT.md §13.5)', () {
    test('HTML sent as HTML on a v1.2 server', () async {
      await online(a);
      await online(b);
      expect(a.sync.canSendRichContent, isTrue);
      final out = await a.sync
          .pushClip(ClipPayload.html('<b>bold</b>', plainText: 'bold'));
      expect(out.downgradedToPlainText, isFalse);
      expect(ns().clips.first.header.mime, htmlMime);
      final item = await readyOn(b, out.clipId!);
      expect(item.payload!.isHtml, isTrue);
      expect(item.payload!.isRichText, isTrue);
      expect(item.mime, htmlMime);
      expect(item.payload!.text, '<b>bold</b>');
    });

    test('Markdown is sent as Markdown', () async {
      final out = await a.sync.pushClip(ClipPayload.markdown('# T'));
      expect(ns().clips.first.header.mime, markdownMime);
      expect(out.downgradedToPlainText, isFalse);
      expect(ClipPayload.markdown('x').isMarkdown, isTrue);
    });

    test('client_version of other devices does not matter', () async {
      for (final v in ['1.3.0', '', 'dev']) {
        ns().devices[b.auth.deviceId]!.info.clientVersion = v;
        await a.keys.refreshDevices();
        expect(a.keys.devices.any((d) => d.info.clientVersion == v), isTrue);
        expect(a.sync.canSendRichContent, isTrue);
        var out = await a.sync
            .pushClip(ClipPayload.html('<b>bold</b>', plainText: 'bold'));
        expect(out.downgradedToPlainText, isFalse);
        expect(ns().clips.first.header.mime, htmlMime);
        expect((await b.sync.fetch(out.clipId)).text, '<b>bold</b>');
        out = await a.sync.pushClip(ClipPayload.markdown('**m**'));
        expect(out.downgradedToPlainText, isFalse);
        expect(ns().clips.first.header.mime, markdownMime);
        out = await a.sync.pushClip(ClipPayload.text('s'),
            sensitiveTtl: const Duration(seconds: 30));
        expect(out.sensitiveDropped, isFalse);
        expect(ns().clips.first.header.sensitiveTtlSeconds, 30);
      }
    });

    test('a pre-v1.2 server forces plain text (reported to the caller)',
        () async {
      a.auth.contractRevision = 0;
      expect(a.sync.canSendRichContent, isFalse);
      var out = await a.sync
          .pushClip(ClipPayload.html('<p>a</p><p>b</p>', plainText: 'a\nb'));
      expect(out.downgradedToPlainText, isTrue);
      expect(ns().clips.first.header.mime, textMime);
      expect((await b.sync.fetch(out.clipId)).text, 'a\nb');
      out = await a.sync.pushClip(ClipPayload.html('<p>x &amp; y</p>'));
      expect((await b.sync.fetch(out.clipId)).text, 'x & y');
      out = await a.sync.pushClip(ClipPayload.markdown('**m**'));
      expect(ns().clips.first.header.mime, textMime);
      expect((await b.sync.fetch(out.clipId)).text, '**m**');
      await expectLater(a.sync.pushClip(ClipPayload.html('<br>')),
          throwsA(isA<EmptyClipException>()));
    });

    test('htmlToPlainText strips tags, scripts and entities', () {
      expect(
          htmlToPlainText(
              '<style>p{}</style><p>a&lt;b</p><script>x()</script>c<br/>d&nbsp;e'),
          'a<b\nc\nd e');
      expect(ClipPayload.text('t').toPlainText().text, 't');
    });
  });

  group('sensitive clips (CONTRACT.md §13.2)', () {
    test('fetchItem(latest) returns the fetched item, not state.current',
        () async {
      final out = await a.sync.pushClip(ClipPayload.text('pw'),
          sensitiveTtl: const Duration(seconds: 60));
      expect(b.sync.current, isNull); // not listed yet (cold start)
      final item = await b.sync.fetchItem();
      expect(item.id, out.clipId);
      expect(item.isSensitive, isTrue);
      expect(item.payload!.text, 'pw');
      expect(item.signature, SignatureStatus.verified);
    });

    test('queued secret is dropped, not sent plain, if v1.2 is gone at flush',
        () async {
      final gate = Completer<void>();
      a.gate = gate.future;
      server.failNext['Subscribe'] = [const GrpcError.unavailable('down')];
      a.sync.start();
      await until(() => a.sync.connection == ConnectionStatus.reconnecting);
      final out = await a.sync.pushClip(ClipPayload.text('password'),
          sensitiveTtl: const Duration(seconds: 60));
      expect(out.result, PushResult.queued);
      expect(out.sensitiveDropped, isFalse);
      final events = <SyncEvent>[];
      a.sync.events.listen(events.add);
      server.contractRevision = 0; // rolled back / malicious server
      gate.complete();
      await until(() => events.whereType<QueuedPushDroppedEvent>().isNotEmpty,
          what: 'dropped event');
      final d = events.whereType<QueuedPushDroppedEvent>().single;
      expect(d.payload.text, 'password');
      expect(d.sensitiveTtl, const Duration(seconds: 60));
      expect(events.whereType<QueuedPushSentEvent>(), isEmpty);
      expect(ns().clips, isEmpty);
      expect(a.sync.queued, isNull);
    });

    test('TTL is sent, exposed, and the clip expires on the server',
        () async {
      await online(a);
      await online(b);
      final deleted = <ClipDeletedEvent>[];
      b.sync.events.listen((e) {
        if (e is ClipDeletedEvent) deleted.add(e);
      });
      final out = await a.sync.pushClip(ClipPayload.text('secret'),
          sensitiveTtl: const Duration(seconds: 30));
      expect(out.sensitiveDropped, isFalse);
      expect(ns().clips.first.header.sensitiveTtlSeconds, 30);
      final item = await readyOn(b, out.clipId!);
      expect(item.isSensitive, isTrue);
      expect(item.sensitiveTtl, const Duration(seconds: 30));
      expect(item.previewLine, isNull);
      expect(item.payload!.text, 'secret');
      final rx = ns().clips.first.receivedAt.toDateTime();
      expect(item.expiresAt, rx.add(const Duration(seconds: 30)));
      // Clipboard clearing: min(time left, local setting).
      expect(item.clipboardClearDelay(rx), const Duration(seconds: 30));
      expect(
          item.clipboardClearDelay(rx,
              localSetting: const Duration(seconds: 5)),
          const Duration(seconds: 5));
      expect(item.clipboardClearDelay(rx.add(const Duration(minutes: 1))),
          Duration.zero);
      // A local expiry timer is armed on both devices.
      expect(timersB.where((t) => t.isActive), hasLength(1));
      ns().expireSensitive(rx.add(const Duration(seconds: 31)));
      await until(() => deleted.isNotEmpty, what: 'ClipDeleted');
      expect(deleted.single.reason,
          ClipDeletedReason.CLIP_DELETED_REASON_SENSITIVE_EXPIRED);
      expect(b.sync.history.any((h) => h.id == out.clipId), isFalse);
      expect(timersB.every((t) => !t.isActive), isTrue);
    });

    test('local expiry timer drops the clip once (server event deduped)',
        () async {
      await online(a);
      await online(b);
      final deleted = <ClipDeletedEvent>[];
      b.sync.events.listen((e) {
        if (e is ClipDeletedEvent) deleted.add(e);
      });
      final out = await a.sync.pushClip(ClipPayload.text('s'),
          sensitiveTtl: const Duration(seconds: 10));
      await readyOn(b, out.clipId!);
      final t = timersB.firstWhere((t) => t.isActive);
      // The timer runs against the estimated server clock, which can trail
      // received_at by a few ms on coarse clocks (Windows CI saw +0.5 ms).
      expect(t.duration,
          lessThanOrEqualTo(const Duration(seconds: 10, milliseconds: 50)));
      t.fire();
      expect(b.sync.history.any((h) => h.id == out.clipId), isFalse);
      await Future<void>.delayed(Duration.zero);
      expect(deleted, hasLength(1));
      ns().expireSensitive(DateTime.now().add(const Duration(minutes: 1)));
      await until(() => ns().log.last.hasClipDeleted());
      // Let B process the server event.
      await a.sync.pushClip(ClipPayload.text('after'));
      await readyOn(b, a.sync.history.first.id);
      expect(deleted, hasLength(1));
    });

    test('non-sensitive clips have no clear delay', () {
      final h = HistoryItem(
          info: ClipInfo(header: ClipHeader(clipId: 'x')),
          status: ClipItemStatus.encrypted);
      expect(h.clipboardClearDelay(DateTime.now()), isNull);
      expect(h.expiresAt, isNull);
      expect(h.sensitiveTtl, isNull);
    });

    test('sensitive without known expiry uses the local setting', () {
      final h = HistoryItem(
          info: ClipInfo(header: ClipHeader(sensitiveTtlSeconds: 10)),
          status: ClipItemStatus.encrypted);
      expect(h.clipboardClearDelay(DateTime.now()),
          const Duration(seconds: 60));
    });

    test('a pre-v1.2 server drops sensitivity (reported)', () async {
      a.auth.contractRevision = 0;
      final out = await a.sync.pushClip(ClipPayload.text('s'),
          sensitiveTtl: const Duration(seconds: 30));
      expect(out.sensitiveDropped, isTrue);
      expect(ns().clips.first.header.sensitiveTtlSeconds, 0);
    });

    test('invalid TTL is rejected locally', () async {
      await expectLater(
          a.sync.pushClip(ClipPayload.text('s'),
              sensitiveTtl: const Duration(seconds: 5)),
          throwsA(isA<CryptoFormatException>()));
      await expectLater(
          a.sync.pushClip(ClipPayload.text('s'),
              sensitiveTtl: const Duration(days: 2)),
          throwsA(isA<CryptoFormatException>()));
    });

    test('retryUpload / makeCurrent keep the sensitivity', () async {
      final out = await a.sync.pushClip(ClipPayload.text('s1'),
          sensitiveTtl: const Duration(seconds: 60));
      await a.sync.pushClip(ClipPayload.text('other'));
      await a.sync.makeCurrent(out.clipId!);
      expect(ns().clips.first.header.sensitiveTtlSeconds, 60);
      expect(ns().clips.first.header.clipId, isNot(out.clipId));
    });
  });

  group('hidden metadata / opaque clips (CONTRACT.md §13.4)', () {
    test('NamespaceSettingsChanged enables opaque pushes; B decodes',
        () async {
      await online(a);
      await online(b);
      final evs = <NamespaceSettingsChangedEvent>[];
      a.sync.events.listen((e) {
        if (e is NamespaceSettingsChangedEvent) evs.add(e);
      });
      ns().updateSettings(options: NamespaceOptions(hideMetadata: true));
      await until(() => a.sync.hidesMetadata, what: 'hide_metadata');
      await until(() => evs.isNotEmpty);
      expect(evs.single.options.hideMetadata, isTrue);
      final out = await a.sync.pushClip(ClipPayload.text('hidden'));
      expect(out.opaque, isTrue);
      final h = ns().clips.first.header;
      expect(h.kind, ClipKind.CLIP_KIND_OPAQUE);
      expect(h.mime, opaqueMime);
      expect(h.plaintextSize.toInt(), 256);
      final item = await readyOn(b, out.clipId!);
      expect(item.isOpaque, isTrue);
      expect(item.kind, ClipKind.CLIP_KIND_TEXT);
      expect(item.mime, textMime);
      expect(item.payload!.text, 'hidden');
      expect(item.size, 6);
      final img = await a.sync.pushClip(
          ClipPayload.image(utf8.encode('PNGDATA'), mime: 'image/png'));
      final it2 = await readyOn(b, img.clipId!);
      expect(it2.kind, ClipKind.CLIP_KIND_IMAGE);
      expect(it2.mime, 'image/png');
    });

    test('OPAQUE_REQUIRED (option not known yet) → retried as opaque',
        () async {
      ns().options = NamespaceOptions(hideMetadata: true); // no event
      expect(a.sync.hidesMetadata, isFalse);
      final out = await a.sync.pushClip(ClipPayload.text('x'));
      expect(out.result, PushResult.sent);
      expect(out.opaque, isTrue);
      expect(a.auth.options.hideMetadata, isTrue);
      expect(ns().clips.single.header.kind, ClipKind.CLIP_KIND_OPAQUE);
      expect(server.calls.where((c) => c == 'Push'), hasLength(2));
    });

    test('opaque size limit applies to the padded size', () async {
      await a.auth
          .applySettings(options: NamespaceOptions(hideMetadata: true));
      a.sync.limits = ns().limits.deepCopy()..maxClipBytes = Int64(300);
      await expectLater(a.sync.pushClip(ClipPayload.text('a' * 290)),
          throwsA(isA<ClipTooLargeException>()));
      await expectLater(
          a.sync.pushClip(ClipPayload(
              kind: ClipKind.CLIP_KIND_OPAQUE,
              mime: opaqueMime,
              bytes: utf8.encode('x'))),
          throwsA(isA<CryptoFormatException>()));
    });

    test('damaged inner envelope → decrypt failure', () async {
      final bad = List.filled(256, 0)..[0] = 2; // unknown envelope version
      final (h, chunks) = await craft(a,
          kind: ClipKind.CLIP_KIND_OPAQUE, mime: opaqueMime, plaintext: bad);
      inject(ns(), h, chunks);
      await expectLater(b.sync.fetch(h.clipId), throwsA(anything));
      // Opaque text above max_text_bytes is refused as well.
      b.sync.limits = ns().limits.deepCopy()..maxTextBytes = Int64(4);
      final (h2, c2) = await craft(a,
          kind: ClipKind.CLIP_KIND_OPAQUE,
          mime: opaqueMime,
          plaintext: encodeOpaque(OpaqueContent(
              kind: ClipKind.CLIP_KIND_TEXT,
              mime: textMime,
              content: utf8.encode('too long'))));
      inject(ns(), h2, c2);
      await expectLater(b.sync.fetch(h2.clipId), throwsA(anything));
    });
  });

  group('pinning (CONTRACT.md §13.1)', () {
    test('pin/unpin reaches the other device; fields exposed', () async {
      await online(a);
      await online(b);
      final pins = <ClipPinnedEvent>[];
      b.sync.events.listen((e) {
        if (e is ClipPinnedEvent) pins.add(e);
      });
      final out = await a.sync.pushClip(ClipPayload.text('pin me'));
      await readyOn(b, out.clipId!);
      expect(a.sync.pinningSupported, isTrue);
      final item = await a.sync.pinClip(out.clipId!, true);
      expect(item!.pinned, isTrue);
      expect(item.pinnedByDeviceId, a.auth.deviceId);
      expect(item.pinnedAt, isNotNull);
      expect(item.payload!.text, 'pin me');
      await until(() => pins.isNotEmpty, what: 'ClipPinned');
      expect(pins.single.pinned, isTrue);
      expect(pins.single.byDeviceId, a.auth.deviceId);
      expect(pins.single.item!.pinned, isTrue);
      final onB = b.sync.history.firstWhere((h) => h.id == out.clipId);
      expect(onB.pinned, isTrue);
      expect(onB.payload!.text, 'pin me');
      // Idempotent: no second event.
      await a.sync.pinClip(out.clipId!, true);
      await a.sync.pinClip(out.clipId!, false);
      await until(() => pins.length == 2);
      expect(pins.last.pinned, isFalse);
      expect(b.sync.history.firstWhere((h) => h.id == out.clipId).pinned,
          isFalse);
      expect(b.sync.history.firstWhere((h) => h.id == out.clipId).pinnedAt,
          isNull);
    });

    test('TOO_MANY_PINNED is typed', () async {
      ns().limits.maxPinned = 1;
      final c1 = await a.sync.pushClip(ClipPayload.text('1'));
      final c2 = await a.sync.pushClip(ClipPayload.text('2'));
      await a.sync.pinClip(c1.clipId!, true);
      await expectLater(
          a.sync.pinClip(c2.clipId!, true),
          throwsA(isA<TooManyPinnedException>()
              .having((e) => e.maxPinned, 'max', 1)));
      expect(const TooManyPinnedException(1).toString(), contains('1'));
      await expectLater(a.sync.pinClip('nope', true),
          throwsA(isA<BufferApiException>()));
    });

    test('unsupported: pre-v1.2 server or max_pinned 0', () async {
      a.sync.limits = ns().limits.deepCopy()..maxPinned = 0;
      expect(a.sync.pinningSupported, isFalse);
      await expectLater(a.sync.pinClip('x', true),
          throwsA(isA<PinningUnsupportedException>()));
      a.sync.limits = ns().limits;
      final out = await a.sync.pushClip(ClipPayload.text('x'));
      server.contractRevision = 0;
      // Server downgraded behind our back: UNIMPLEMENTED → unsupported.
      await expectLater(a.sync.pinClip(out.clipId!, true),
          throwsA(isA<PinningUnsupportedException>()));
      expect(const PinningUnsupportedException().toString(), isNotEmpty);
    });

    test('pinned clips survive eviction and resync', () async {
      ns().limits.historySize = 2;
      a.sync.limits = ns().limits;
      final first = await a.sync.pushClip(ClipPayload.text('keep'));
      await a.sync.pinClip(first.clipId!, true);
      for (var i = 0; i < 4; i++) {
        await a.sync.pushClip(ClipPayload.text('n$i'));
      }
      expect(ns().clips.map((c) => c.header.clipId), contains(first.clipId));
      expect(ns().clips.where((c) => !c.pinned), hasLength(2));
      await b.sync.resync();
      final ids = b.sync.history.map((h) => h.id).toList();
      expect(ids, contains(first.clipId));
      expect(b.sync.history.firstWhere((h) => h.id == first.clipId).pinned,
          isTrue);
      // Local cap: all pinned + history_size + 1 others.
      expect(b.sync.history.where((h) => !h.pinned).length,
          lessThanOrEqualTo(3));
      // Unpin → evicted on the server.
      await a.sync.pinClip(first.clipId!, false);
      expect(ns().clips.map((c) => c.header.clipId),
          isNot(contains(first.clipId)));
    });

    test('ClipPinned for an uncached clip shows it', () async {
      await online(b);
      final (h, chunks) = await craft(a,
          kind: ClipKind.CLIP_KIND_TEXT,
          mime: textMime,
          plaintext: utf8.encode('uncached'));
      final info = inject(ns(), h, chunks);
      final pins = <ClipPinnedEvent>[];
      b.sync.events.listen((e) {
        if (e is ClipPinnedEvent) pins.add(e);
      });
      // Unknown clip, unpinned without info: nothing to show.
      ns().emit(Event(
          clipPinned: ClipPinned(
              clipId: h.clipId, pinned: false, byDeviceId: 'x')));
      await until(() => pins.isNotEmpty);
      expect(pins.single.item, isNull);
      info.pinned = true;
      ns().emit(Event(
          clipPinned: ClipPinned(
              clipId: h.clipId,
              pinned: true,
              byDeviceId: a.auth.deviceId,
              clip: info)));
      final item = await readyOn(b, h.clipId);
      expect(item.pinned, isTrue);
      expect(item.payload!.text, 'uncached');
    });

    test('ClipPinned without clip info updates the cached item', () async {
      await online(b);
      final out = await a.sync.pushClip(ClipPayload.text('c'));
      await readyOn(b, out.clipId!);
      ns().emit(Event(
          clipPinned: ClipPinned(
              clipId: out.clipId, pinned: true, byDeviceId: 'dev-x')));
      await until(() =>
          b.sync.history.firstWhere((h) => h.id == out.clipId).pinned);
      expect(
          b.sync.history
              .firstWhere((h) => h.id == out.clipId)
              .pinnedByDeviceId,
          'dev-x');
      ns().emit(Event(
          clipPinned: ClipPinned(
              clipId: out.clipId, pinned: false, byDeviceId: 'dev-x')));
      await until(() =>
          !b.sync.history.firstWhere((h) => h.id == out.clipId).pinned);
      expect(
          b.sync.history
              .firstWhere((h) => h.id == out.clipId)
              .pinnedByDeviceId,
          isNull);
    });
  });

  group('epochs via events', () {
    test('MinLiveEpochChanged drops old keys', () async {
      await online(a);
      await a.sync.pushClip(ClipPayload.text('e1'));
      await a.keys.rotate(EpochReason.EPOCH_REASON_MANUAL);
      expect(a.keys.keyFor(1), isNotNull);
      await a.sync.deleteClip(a.sync.history.last.id);
      await until(() => a.keys.minLiveEpoch == 2, what: 'min_live_epoch');
      expect(a.keys.keyFor(1), isNull);
    });

    test('scheduled rotation after Welcome', () async {
      ns().options = NamespaceOptions(keyRotationDays: 1);
      ns().epochs[1]!.createdAt =
          ts(DateTime.now().toUtc().subtract(const Duration(days: 2)));
      await online(a);
      await until(() => ns().currentEpoch == 2, what: 'scheduled rotation');
      expect(ns().epochs[2]!.reason, EpochReason.EPOCH_REASON_SCHEDULED);
    });

    test('hourly re-check while online', () async {
      a.fakeNow = DateTime(2030);
      await online(a);
      // B must be online before rotation is enabled: otherwise its first
      // Welcome (from the push below) sees a due epoch and B rotates after
      // a random 0–60 s jitter — correct behaviour, but a flaky test.
      await online(b);
      expect(ns().currentEpoch, 1);
      ns().options = NamespaceOptions(keyRotationDays: 1);
      await a.auth
          .applySettings(options: NamespaceOptions(keyRotationDays: 1));
      ns().epochs[1]!.createdAt =
          ts(DateTime.now().toUtc().subtract(const Duration(days: 2)));
      await a.keys.refreshDevices();
      // Events within the hour do not trigger a check …
      a.fakeNow = DateTime(2030).add(const Duration(minutes: 30));
      await b.sync.pushClip(ClipPayload.text('tick'));
      await until(() => a.sync.history.isNotEmpty);
      expect(ns().currentEpoch, 1);
      // … the first event after an hour does.
      a.fakeNow = DateTime(2030).add(const Duration(minutes: 61));
      await b.sync.pushClip(ClipPayload.text('tock'));
      await until(() => ns().currentEpoch == 2, what: 'hourly rotation');
    });
  });
}
