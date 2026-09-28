/// Dart ⇄ Go interop against the real buffer-server (README §10.3 item 2).
///
///   dart test -t integration          (or: make it-dart)
///
/// The steps of the group build on each other (one server, one story).
@Tags(['integration'])
@Timeout(Duration(minutes: 5))
library;

import 'package:buffer_core/buffer_core.dart' hide Platform;
import 'package:test/test.dart';

import 'support/dart_device.dart';
import 'support/go_peer.dart';
import 'support/it_server.dart';
import 'support/scenario.dart';

const ns = 'family';
const pw = 'family-interop-passphrase-7Q2x';
const pw2 = 'family-interop-passphrase-changed-4Rz';

void main() {
  late ItBinaries bin;
  late ItServer server;
  final a = DartDevice('Dart A');
  final b = DartDevice('Dart B');
  late GoPeer go;
  var goStarted = false;

  setUpAll(() async {
    bin = await ItBinaries.build();
    server = await ItServer.start(bin, [nsPlain(ns, pw)]);
  });

  tearDownAll(() async {
    await a.dispose();
    await b.dispose();
    if (goStarted) await go.close();
    await server.stop();
    await bin.dispose();
  });

  void dumpOnFailure() => addTearDown(() {
        // Printed only by the runner when the test failed.
        printOnFailure('server logs:\n${server.logs}');
        if (goStarted) printOnFailure('goclient stderr:\n${go.stderrLog}');
      });

  test('connect link carries the pinned fingerprint; pin mismatch is rejected', () async {
    dumpOnFailure();
    final link = ConnectLink.parse(server.connectLink(ns)!);
    expect(link.address, server.address);
    expect(link.namespace, ns);
    expect(link.certSha256Hex, server.fingerprintHex);

    await expectLater(
        a.client.checkServer(server.address, ns, pinSha256Hex: '00' * 32),
        throwsA(isA<CertificateMismatchException>()
            .having((e) => e.actual, 'actual', server.fingerprintHex)));

    final check = await a.client.checkLink(link);
    expect(check.needsTrust, isFalse);
    expect(check.pinSha256Hex, server.fingerprintHex);
  });

  test('wrong password → INVALID_CREDENTIALS, nothing saved', () async {
    dumpOnFailure();
    final check = await a.client.checkLink(ConnectLink.parse(server.connectLink(ns)!));
    await expectLater(
        retryRateLimited(() => a.client.addNamespace(check: check, password: 'wrong-password')),
        throwsA(apiError(ErrorReason.ERROR_REASON_INVALID_CREDENTIALS)));
    expect(a.state.hasNamespaces, isFalse);
  });

  test('first device logs in and creates epoch 1', () async {
    dumpOnFailure();
    await addViaLink(a, server, ns, pw);
    expect(a.state.active!.name, ns);
    expect(a.state.active!.pinnedCertSha256, server.fingerprintHex);
    expect(a.state.session.status, SessionStatus.active);
    await a.keyReady(1);
    await a.online();
  });

  test('second Dart device receives K_ns through an envelope', () async {
    dumpOnFailure();
    await addViaLink(b, server, ns, pw);
    await b.keyReady(1);
    await b.online();
    await a.until((s) => s.devices.length == 2, 'A sees 2 devices');
  });

  test('Go device joins and gets the key from a Dart device', () async {
    dumpOnFailure();
    go = await GoPeer.start(server, ns, pw, name: 'Go peer');
    goStarted = true;
    expect(await retryGo(go.login), 1);
    await go.subscribe();
    await go.waitKey(1);
    await a.until((s) => s.devices.length == 3, 'A sees the Go device');
  });

  test('text Dart → Go and Dart', () async {
    dumpOnFailure();
    const text = 'Привет из Dart 👋\nвторая строка';
    final id = await pushFrom(a, ClipPayload.text(text));
    final got = await go.waitClip();
    expect(got.clipId, id);
    expect(got.text, text);
    expect(got.mime, textMime);
    expect(got.sender, a.deviceId);
    expect((await b.clip(id)).payload!.text, text);
  });

  test('text Go → Dart devices, delivered live by Subscribe', () async {
    dumpOnFailure();
    const text = 'hello from Go ✓';
    final id = await go.pushText(text);
    final itemA = await a.clip(id);
    expect(itemA.payload!.text, text);
    expect(itemA.fromSelf, isFalse);
    expect((await b.clip(id)).payload!.text, text);
    expect(a.received.whereType<ClipAddedEvent>().map((e) => e.item.id), contains(id));
    expect(b.received.whereType<ClipAddedEvent>().map((e) => e.item.id), contains(id));
  });

  test('image Dart → Go (multi-chunk)', () async {
    dumpOnFailure();
    final png = fakePng(3 * 1024 * 1024 + 123, 7);
    final id = await pushFrom(b, ClipPayload.image(png));
    final got = await go.waitClip(timeoutMs: 40000);
    expect(got.clipId, id);
    expect(got.kind, 2);
    expect(got.mime, 'image/png');
    expect(got.data, png);
    expect((await a.clip(id)).payload!.bytes, png);
  });

  test('image Go → Dart', () async {
    dumpOnFailure();
    final png = fakePng(2 * 1024 * 1024 + 5, 9);
    final id = await go.push(2, 'image/png', png);
    final item = await a.clip(id);
    expect(item.payload!.isImage, isTrue);
    expect(item.payload!.mime, 'image/png');
    expect(item.payload!.bytes, png);
    expect((await b.clip(id)).payload!.bytes, png);
    // Explicit Fetch of the latest clip (history cache or network).
    expect((await a.client.pull()).bytes, png);
  });

  test('revoking the Go device rotates the key; Dart peers follow', () async {
    dumpOnFailure();
    await a.client.revokeDevice(go.deviceId);
    await a.keyReady(2);
    await b.keyReady(2);
    await expectLater(go.pushText('after revoke'),
        throwsA(isA<GoPeerException>().having((e) => e.reason, 'reason', 'ERROR_REASON_DEVICE_REVOKED')));
    final id = await pushFrom(b, ClipPayload.text('epoch two'));
    final item = await a.clip(id);
    expect(item.epoch, 2);
    expect(item.payload!.text, 'epoch two');
    expect(a.state.devices.map((d) => d.info.deviceId), isNot(contains(go.deviceId)));
  });

  test('password change in config.json → session invalidated → relogin', () async {
    dumpOnFailure();
    await server.editConfig((cfg) {
      final n = (cfg['namespaces'] as List).cast<Map<String, Object?>>().firstWhere((n) => n['name'] == ns);
      n
        ..remove('password_hash')
        ..['password'] = pw2
        ..['argon2'] = {'memory_kib': 64, 'iterations': 1, 'parallelism': 1};
    });
    bool invalidated(ClientState s) =>
        s.session.status == SessionStatus.needsPassword &&
        s.session.reason == SessionEndReason.passwordChanged;
    await a.until(invalidated, 'A: password changed', timeout: const Duration(seconds: 20));
    await b.until(invalidated, 'B: password changed', timeout: const Duration(seconds: 20));
    expect(a.state.needsLogin, contains(a.state.active!.id));

    // The rewrite changed the salt: the client refuses until the user
    // confirms the password change on the server.
    await expectLater(a.client.relogin(pw2),
        throwsA(isA<NamespaceParamsChangedException>()));
    await expectLater(
        retryRateLimited(
            () => a.client.relogin(pw, acceptParamsChange: true)),
        throwsA(apiError(ErrorReason.ERROR_REASON_INVALID_CREDENTIALS)));
    await retryRateLimited(
        () => a.client.relogin(pw2, acceptParamsChange: true));
    await retryRateLimited(
        () => b.client.relogin(pw2, acceptParamsChange: true));
    expect(a.state.session.status, SessionStatus.active);
    expect(a.state.needsLogin, isEmpty);
    await a.online();
    await b.online();
    // rotation_required after a password change: a key holder rotates (2–10 s).
    await a.keyReady(3);
    await b.keyReady(3);
    final id = await pushFrom(a, ClipPayload.text('after password change'));
    expect((await b.clip(id)).epoch, 3);
  });
}

/// Go logins can also hit the per-IP failure delay.
Future<T> retryGo<T>(Future<T> Function() op) async {
  for (var i = 0;; i++) {
    try {
      return await op();
    } on GoPeerException catch (e) {
      if (e.reason != 'ERROR_REASON_RATE_LIMITED' || i > 10) rethrow;
      await Future<void>.delayed(const Duration(seconds: 2));
    }
  }
}
