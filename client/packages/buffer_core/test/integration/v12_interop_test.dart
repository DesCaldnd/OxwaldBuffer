/// Contract v1.2 against the real buffer-server: signing keys and signed
/// clips/files, rich text, sensitive clips, pinning, hidden metadata,
/// ListEpochs / min_live_epoch, resumable uploads, and Ed25519 content
/// signatures across languages (Dart signs → Go verifies and vice versa).
///
///   dart test --run-skipped -t integration test/integration/v12_interop_test.dart
@Tags(['integration'])
@Timeout(Duration(minutes: 5))
library;

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:buffer_core/buffer_core.dart' hide Platform;
import 'package:test/test.dart';

import 'support/cut_proxy.dart';
import 'support/dart_device.dart';
import 'support/go_peer.dart';
import 'support/it_server.dart';
import 'support/scenario.dart';

const ns = 'v12';
const nsHidden = 'v12-hidden';
const nsGo = 'v12-go';
const pw = 'v12-interop-passphrase-8Hq3';
const mib = 1 << 20;

Uint8List randomData(int n, int seed) {
  final r = Random(seed);
  return Uint8List.fromList(List.generate(n, (_) => r.nextInt(256)));
}

void main() {
  late ItBinaries bin;
  late ItServer server;
  late CutProxy proxy;
  late Directory tmp;
  final a = DartDevice('Dart A');
  final b = DartDevice('Dart B');
  final c = DartDevice('Dart C');

  GoPeer? go;

  Future<ItServer> startV12() => ItServer.start(
    bin,
    [
      {
        ...nsPlain(ns, pw),
        'limits': {'max_pinned': 1},
      },
      {...nsPlain(nsHidden, pw), 'hide_metadata': true},
      nsPlain(nsGo, pw),
    ],
    extra: {
      'limits': {
        'login_attempts_per_minute': 1000,
        'max_devices_per_namespace': 50,
        'max_file_mb': 4,
        'files_quota_mb': 32,
        'upload_resume_hours': 1,
      },
    },
  );

  setUpAll(() async {
    bin = await ItBinaries.build();
    server = await startV12();
    proxy = CutProxy(server.port);
    await proxy.start();
    tmp = await Directory.systemTemp.createTemp('buffer-it-v12-');
  });

  tearDownAll(() async {
    await a.dispose();
    await b.dispose();
    await c.dispose();
    await go?.close();
    await proxy.stop();
    await server.stop();
    await tmp.delete(recursive: true);
    await bin.dispose();
  });

  setUp(
    () => addTearDown(() => printOnFailure('server logs:\n${server.logs}')),
  );

  Future<String> writeTemp(String name, List<int> bytes) async {
    final f = File('${tmp.path}/$name');
    await f.writeAsBytes(bytes);
    return f.path;
  }

  test('login registers verified signing keys; v1.2 capabilities', () async {
    await addViaLink(a, server, ns, pw);
    await a.keyReady(1);
    await a.online();
    expect(
      a.state.features.v12,
      isTrue,
      reason: 'server contract_revision < 2',
    );
    await addViaLink(b, server, ns, pw);
    await b.keyReady(1);
    await b.online();
    final f = (await a.until((s) => s.features.signing, 'signing')).features;
    expect(f.v12, isTrue);
    expect(f.maxPinned, 1);
    expect(f.uploadResume, isTrue);
    await b.client.session!.keys.refreshDevices();
    final views = b.client.session!.keys.devices;
    expect(views, hasLength(2));
    for (final v in views) {
      expect(
        v.signing,
        DeviceSigningStatus.verified,
        reason: v.info.displayName,
      );
      expect(v.info.clientVersion, '1.6.0');
    }
  });

  test('signed clip A → B is verified', () async {
    final out = await a.client.pushClip(ClipPayload.text('signed hello'));
    expect(out.signed, isTrue);
    final item = await b.clip(out.clipId!);
    expect(item.signed, isTrue);
    expect(item.signature, SignatureStatus.verified);
    expect(item.canAutoCopy, isTrue);
  });

  test('HTML and Markdown are delivered as such', () async {
    final html = await a.client.pushClip(
      ClipPayload.html('<b>x</b>', plainText: 'x'),
    );
    expect(html.downgradedToPlainText, isFalse);
    expect((await b.clip(html.clipId!)).payload!.isHtml, isTrue);
    final md = await a.client.pushClip(ClipPayload.markdown('*y*'));
    expect((await b.clip(md.clipId!)).payload!.isMarkdown, isTrue);
  });

  test(
    'sensitive clip: TTL authenticated, expires_at, dropped on expiry',
    () async {
      final out = await a.client.pushClip(
        ClipPayload.text('pin 1234'),
        sensitiveTtl: const Duration(seconds: 10),
      );
      expect(out.sensitiveDropped, isFalse);
      final item = await b.clip(out.clipId!);
      expect(item.isSensitive, isTrue);
      expect(item.expiresAt, isNotNull);
      expect(item.previewLine, isNull);
      await b.until(
        (s) => !s.history.any((h) => h.id == out.clipId),
        'sensitive clip dropped',
        timeout: const Duration(seconds: 90),
      );
    },
  );

  test('pinning: ClipPinned reaches B; max_pinned enforced', () async {
    final one = await a.client.pushClip(ClipPayload.text('keep me'));
    final two = await a.client.pushClip(ClipPayload.text('and me'));
    final pinned = await a.client.pinClip(one.clipId!, true);
    expect(pinned!.pinned, isTrue);
    await b.until(
      (s) => s.history.any((h) => h.id == one.clipId && h.pinned),
      'pinned',
    );
    await expectLater(
      a.client.pinClip(two.clipId!, true),
      throwsA(isA<TooManyPinnedException>()),
    );
    await a.client.pinClip(one.clipId!, false);
    await b.until(
      (s) => s.history.any((h) => h.id == one.clipId && !h.pinned),
      'unpinned',
    );
  });

  test('rotation, ListEpochs and min_live_epoch', () async {
    await a.client.rotateKey();
    await a.keyReady(2);
    await b.keyReady(2);
    final r = await a.client.session!.keys.listEpochs();
    expect([for (final e in r.epochs) e.epoch], [1, 2]);
    expect(r.currentEpoch, 2);
    expect(r.minLiveEpoch, lessThanOrEqualTo(2));
    // Deleting every epoch-1 clip raises min_live_epoch.
    for (final h in a.state.history.where((h) => h.epoch == 1).toList()) {
      await a.client.deleteClip(h.id);
    }
    // min_live_epoch is not part of ClientState (no state emission), so
    // poll instead of DartDevice.until (which would only succeed via its
    // 30 s timeout re-check). The value is set before the epoch-1 key is
    // dropped (after an await), so wait for both.
    final keys = a.client.session!.keys;
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (keys.minLiveEpoch != 2 || keys.keyFor(1) != null) {
      if (DateTime.now().isAfter(deadline)) {
        fail(
          'Dart A: min_live_epoch ${keys.minLiveEpoch}, want 2 '
          '(epoch-1 key held: ${keys.keyFor(1) != null})',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(keys.keyFor(1), isNull);
  });

  test('signed file upload verified on download', () async {
    final bytes = randomData(mib + 5, 2);
    final src = await LocalFileSource.open(
      await writeTemp('s.bin', bytes),
      name: 's.bin',
    );
    final up = await a.client.files.upload(src);
    expect(up.signature, SignatureStatus.verified);
    await b.client.files.refresh();
    final path = await b.client.files.download(up.id, directory: tmp.path);
    expect(await File(path).readAsBytes(), bytes);
    final item = b.client.files.state.items.firstWhere((i) => i.id == up.id);
    expect(item.signature, SignatureStatus.verified);
  });

  test(
    'upload resumes with the same file id after a connection drop',
    () async {
      final check = await c.client.checkServer(
        ServerAddress('127.0.0.1', proxy.port),
        ns,
        pinSha256Hex: server.fingerprintHex,
      );
      await retryRateLimited(
        () => c.client.addNamespace(
          check: check,
          password: pw,
          deviceName: c.name,
        ),
      );
      await c.keyReady(2);
      await c.online();
      final bytes = randomData(3 * mib + 17, 3);
      final src = await LocalFileSource.open(
        await writeTemp('r.bin', bytes),
        name: 'r.bin',
      );
      var cut = false;
      final uploadingIds = <String>{};
      final sub = c.client.files.states.listen((s) {
        for (final i in s.items) {
          final t = i.transfer;
          if (i.status == FileItemStatus.uploading) uploadingIds.add(i.id);
          if (!cut &&
              t != null &&
              t.direction == TransferDirection.upload &&
              t.phase == TransferPhase.running &&
              t.bytesDone >= mib + mib ~/ 2) {
            cut = true;
            proxy.cutAll();
          }
        }
      });
      final up = await c.client.files.upload(src);
      await sub.cancel();
      expect(cut, isTrue, reason: 'proxy never cut the connection');
      expect(up.status, FileItemStatus.available);
      // Resumed, not restarted: one file id for the whole upload.
      expect(uploadingIds, {up.id});
      await b.client.files.refresh();
      final ids = b.client.files.state.items.map((i) => i.id);
      expect(ids, contains(up.id));
      final path = await b.client.files.download(up.id, directory: tmp.path);
      expect(await File(path).readAsBytes(), bytes);
    },
  );

  test(
    'hide_metadata namespace: clips are opaque, decoded by the peer',
    () async {
      final x = DartDevice('Dart X');
      final y = DartDevice('Dart Y');
      addTearDown(() async {
        await x.dispose();
        await y.dispose();
      });
      await addViaLink(x, server, nsHidden, pw);
      await x.keyReady(1);
      await x.online();
      await addViaLink(y, server, nsHidden, pw);
      await y.keyReady(1);
      await y.online();
      expect(x.state.features.hideMetadata, isTrue);
      final out = await x.client.pushClip(ClipPayload.text('secret kind'));
      expect(out.opaque, isTrue);
      final item = await y.clip(out.clipId!);
      expect(item.isOpaque, isTrue);
      expect(item.kind, ClipKind.CLIP_KIND_TEXT);
      expect(item.payload!.text, 'secret kind');
    },
  );

  test(
    'signatures across languages: Dart signs → Go verifies, Go signs → Dart verifies',
    () async {
      final z = DartDevice('Dart Z');
      addTearDown(() async {
        await z.dispose();
        printOnFailure('goclient stderr:\n${go?.stderrLog}');
      });
      await addViaLink(z, server, nsGo, pw);
      await z.keyReady(1);
      await z.online();
      final g = go = await GoPeer.start(server, nsGo, pw, name: 'Go signer');
      final goKey = await g.enableSigning(); // sent with the login
      expect(goKey, hasLength(32));
      expect(await retryGo(g.login), 1);
      await g.subscribe();
      await g.waitKey(1);
      await z.until((s) => s.devices.length == 2, 'Z sees the Go device');
      await z.client.session!.keys.refreshDevices();
      final goView = z.client.session!.keys.devices.firstWhere(
        (d) => d.info.deviceId == g.deviceId,
      );
      expect(goView.info.signingPublicKey, goKey);
      expect(goView.signing, DeviceSigningStatus.verified);

      // Dart → Go: the Go side checks the key proof and the Ed25519 signature
      // over the Dart-computed clip hash (spec §15.2).
      final out = await z.client.pushClip(ClipPayload.text('signed by Dart'));
      expect(out.signed, isTrue);
      final got = await g.waitClip(verify: true);
      expect(got.clipId, out.clipId);
      expect(got.text, 'signed by Dart');
      expect(got.signed, isTrue);
      expect(got.signature, 'verified');

      // Go → Dart: signed by server/pkg/e2e, verified by buffer_core.
      final id = await g.pushText('signed by Go', sign: true);
      final item = await z.clip(id);
      expect(item.payload!.text, 'signed by Go');
      expect(item.signed, isTrue);
      expect(item.signature, SignatureStatus.verified);

      // An unsigned Go clip is reported as such, not as verified.
      final plain = await g.pushText('not signed');
      final unsigned = await z.clip(plain);
      expect(unsigned.signed, isFalse);
      expect(unsigned.signature, isNot(SignatureStatus.verified));
    },
  );
}
