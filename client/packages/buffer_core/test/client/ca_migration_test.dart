// BufferClient side of the CA migration: a namespace pinned to an old
// (self-signed) certificate whose server now presents a CA-valid one for
// its DNS name drops the pin for good; links without `#fp` to a CA-valid
// server never pin. Test CA / DNS override as in test/api/ca_mode_test.dart.
import 'dart:async';

import 'package:buffer_core/buffer_core.dart';
import 'package:test/test.dart';

import '../support/ca.dart';
import '../support/fake/fake_server.dart';

Future<void> until(bool Function() c, {String what = 'condition'}) async {
  final sw = Stopwatch()..start();
  while (!c()) {
    if (sw.elapsed > const Duration(seconds: 5)) fail('timeout: $what');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  late FakeBufferServer server;
  final clients = <BufferClient>[];
  late InMemoryKvStore kv;
  late InMemorySecureStore sec;

  setUp(() {
    kv = InMemoryKvStore();
    sec = InMemorySecureStore();
  });
  tearDown(() async {
    for (final c in clients) {
      await c.dispose();
    }
    clients.clear();
    await server.stop();
  });

  Future<void> startServer({bool ca = true}) async {
    server = FakeBufferServer();
    await server.addNamespace('family', 'pw');
    if (ca) {
      await server.start(
          tls: true, tlsChain: 'ca_leaf.crt', tlsKey: 'ca_leaf.key');
    } else {
      await server.start(tls: true);
    }
  }

  Future<BufferClient> client() async {
    final c = BufferClient(
      kv: kv,
      secure: sec,
      device: DeviceDescriptor(
          displayName: 'Mac', platform: Platform.PLATFORM_MACOS),
      minArgon2Params: testArgonFloor,
      channels: caFactory(),
      delay: (_) async {},
    );
    clients.add(c);
    await c.init();
    return c;
  }

  ServerAddress at(String host) => ServerAddress(host, server.port);

  /// Adds `family` pinned to the leaf the server presents now, then
  /// replaces the stored pin with [stalePin] (a device that pinned the
  /// server's previous certificate) and reopens the session.
  Future<(BufferClient, NamespaceConfig)> pinnedTo(String host, String stalePin,
      {required String currentPin}) async {
    final c = await client();
    final check =
        await c.checkServer(at(host), 'family', pinSha256Hex: currentPin);
    expect(check.pinSha256Hex, currentPin);
    final cfg = await c.addNamespace(check: check, password: 'pw');
    await until(() => c.state.connection == ConnectionStatus.online,
        what: 'online');
    await c.updateNamespace(cfg.copyWith(pinnedCertSha256: stalePin));
    await c.switchTo(cfg.id);
    return (c, cfg);
  }

  test('pinned + mismatching + CA-valid DNS host → migrated, persisted, '
      'no certificateChanged; survives restart', () async {
    await startServer();
    final (c, cfg) = await pinnedTo('buffer.test', selfSignedPin,
        currentPin: fixturePin('ca_leaf.crt'));
    await until(() => c.state.connection == ConnectionStatus.online,
        what: 'online after migration');
    await until(() => c.state.active?.pinnedCertSha256 == null,
        what: 'pin cleared');
    expect(c.state.certificateChanged, isFalse);
    expect(c.repo.byId(cfg.id)!.pinnedCertSha256, isNull);
    expect(await c.push(ClipPayload.text('after')), PushResult.sent);

    // Restart on the same stores: CA mode, no pin, online.
    await c.dispose();
    clients.remove(c);
    final c2 = await client();
    expect(c2.state.active!.id, cfg.id);
    expect(c2.state.active!.pinnedCertSha256, isNull);
    expect(c2.session!.pin, isNull);
    await until(() => c2.state.connection == ConnectionStatus.online,
        what: 'online after restart');
    expect(c2.state.certificateChanged, isFalse);
  });

  test('pinned + mismatching + not CA-valid → certificateChanged, pin kept',
      () async {
    await startServer(ca: false);
    final (c, cfg) =
        await pinnedTo('buffer.test', '11' * 32, currentPin: selfSignedPin);
    await until(() => c.state.certificateChanged, what: 'cert changed');
    expect(c.state.connection, isNot(ConnectionStatus.online));
    expect(c.repo.byId(cfg.id)!.pinnedCertSha256, '11' * 32);
  });

  test('CA-valid but wrong hostname → certificateChanged, pin kept', () async {
    await startServer();
    final (c, cfg) = await pinnedTo('other.test', selfSignedPin,
        currentPin: fixturePin('ca_leaf.crt'));
    await until(() => c.state.certificateChanged, what: 'cert changed');
    expect(c.repo.byId(cfg.id)!.pinnedCertSha256, selfSignedPin);
  });

  test('IP host never migrates (even with a cert CA-valid for the IP)',
      () async {
    await startServer();
    final (c, cfg) = await pinnedTo('127.0.0.1', selfSignedPin,
        currentPin: fixturePin('ca_leaf.crt'));
    await until(() => c.state.certificateChanged, what: 'cert changed');
    expect(c.repo.byId(cfg.id)!.pinnedCertSha256, selfSignedPin);
  });

  test('link without #fp to a CA-valid server → no TOFU, nothing pinned',
      () async {
    await startServer();
    final c = await client();
    final link = ConnectLink.parse('buffer://buffer.test:${server.port}/family');
    expect(link.certSha256Hex, isNull);
    final check = await c.checkLink(link);
    expect(check.needsTrust, isFalse);
    expect(check.pinSha256Hex, isNull);
    final cfg = await c.addNamespace(check: check, password: 'pw');
    expect(cfg.pinnedCertSha256, isNull);
    expect(c.session!.pin, isNull);
    await until(() => c.state.connection == ConnectionStatus.online,
        what: 'online');
  });

  test('stale #fp link to a CA-valid DNS server → CA mode, nothing pinned',
      () async {
    await startServer();
    final c = await client();
    final link = ConnectLink.parse(
        'buffer://buffer.test:${server.port}/family#fp=$selfSignedPin');
    final check = await c.checkLink(link);
    expect(check.needsTrust, isFalse);
    expect(check.pin, isFalse);
    expect(check.certSha256Hex, fixturePin('ca_leaf.crt'));
    final cfg = await c.addNamespace(check: check, password: 'pw');
    expect(cfg.pinnedCertSha256, isNull);
    await until(() => c.state.connection == ConnectionStatus.online,
        what: 'online');
  });

  test('stale #fp link to an IP host → mismatch as before', () async {
    await startServer();
    final c = await client();
    await expectLater(
        c.checkLink(ConnectLink.parse(
            'buffer://127.0.0.1:${server.port}/family#fp=$selfSignedPin')),
        throwsA(isA<CertificateMismatchException>()));
  });

  test('no #fp to a self-signed DNS server → TOFU, then pinned', () async {
    await startServer(ca: false);
    final c = await client();
    final check = await c.checkServer(at('buffer.test'), 'family');
    expect(check.needsTrust, isTrue);
    expect(check.certSha256Hex, selfSignedPin);
    final trusted = await c.trustServer(check);
    expect(trusted.pinSha256Hex, selfSignedPin);
    final cfg = await c.addNamespace(check: trusted, password: 'pw');
    expect(cfg.pinnedCertSha256, selfSignedPin);
    await until(() => c.state.connection == ConnectionStatus.online,
        what: 'online');
  });

  test('NamespaceConfig.copyWith(clearPin) drops the pin', () {
    const cfg = NamespaceConfig(
        id: 'x',
        address: ServerAddress('h.example', 443),
        name: 'family',
        label: 'f',
        color: NamespaceColor.teal,
        pinnedCertSha256: 'ab');
    expect(cfg.copyWith(label: 'g').pinnedCertSha256, 'ab');
    expect(cfg.copyWith(clearPin: true).pinnedCertSha256, isNull);
    expect(cfg.copyWith(clearPin: true).toJson().containsKey('pin'), isFalse);
  });
}
