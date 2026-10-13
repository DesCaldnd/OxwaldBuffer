import 'dart:async';

import 'package:buffer_core/buffer_core.dart';
import 'package:test/test.dart';

import '../support/fake/fake_server.dart';
import '../support/lan.dart';

const fixturePin =
    'c9716255d3eaae05f292966fcbf7d4e4a34474abe05418347c63bea94702d613';

Future<void> until(bool Function() c, {String what = 'condition'}) async {
  final sw = Stopwatch()..start();
  while (!c()) {
    if (sw.elapsed > const Duration(seconds: 5)) fail('timeout: $what');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  late FakeBufferServer server;
  late ServerAddress addr;
  final clients = <BufferClient>[];

  setUp(() async {
    server = FakeBufferServer();
    await server.addNamespace('family', 'pw');
    await server.addNamespace('work', 'pw2');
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

  Future<BufferClient> client(String name, LanOptions? lan) async {
    final c = BufferClient(
      kv: InMemoryKvStore(),
      secure: InMemorySecureStore(),
      device: DeviceDescriptor(
        displayName: name,
        platform: Platform.PLATFORM_MACOS,
      ),
      minArgon2Params: testArgonFloor,
      delay: (_) async {},
      lanOptions: lan,
    );
    clients.add(c);
    await c.init();
    return c;
  }

  Future<void> join(BufferClient c, String ns, String pw) async {
    final check = await c.checkServer(addr, ns, pinSha256Hex: fixturePin);
    await c.addNamespace(check: check, password: pw, label: ns);
  }

  Future<(BufferClient, BufferClient)> pair() async {
    final p1 = await freeUdpPort();
    final p2 = await freeUdpPort();
    final c1 = await client('Mac', loopbackLan(p1, [p2]));
    final c2 = await client('Phone', loopbackLan(p2, [p1]));
    await join(c1, 'family', 'pw');
    await join(c2, 'family', 'pw');
    // c1 learns about c2 (DeviceJoined) once online.
    await until(
      () =>
          c1.state.connection == ConnectionStatus.online &&
          c2.state.connection == ConnectionStatus.online,
    );
    await until(() => c1.state.devices.length == 2, what: 'devices');
    // c2 got K_ns from c1 (key envelope) — content is readable.
    await until(() => c2.state.keys.status == KeyStatus.ready, what: 'key');
    return (c1, c2);
  }

  test('LAN starts with the session; peers counted in the state', () async {
    final (c1, c2) = await pair();
    expect(c1.localDeliveryEnabled, isTrue);
    await until(
      () => c1.state.lan.peers == 1 && c2.state.lan.peers == 1,
      what: 'peers',
    );
    expect(c1.state.lan.active, isTrue);
    final events = <ClipAddedEvent>[];
    c2.events.listen((e) {
      if (e is ClipAddedEvent) events.add(e);
    });
    await c1.pushClip(ClipPayload.text('hello nearby'));
    await until(() => events.isNotEmpty, what: 'clip on c2');
    await until(
      () => c2.state.history.any((h) => h.info.hasReceivedAt()),
      what: 'server copy merged',
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
    // Announced once, whichever path (LAN or server) won the race.
    expect(events, hasLength(1));
    await until(
      () => c2.state.history.first.payload?.text == 'hello nearby',
      what: 'content',
    );
    final lan = c2.session!.lan!.transports.single as LanTransport;
    await until(() => lan.acceptedConnections == 1, what: 'LAN delivery');
  });

  test(
    'setting off/on, pause/resume, network loss stop and start LAN',
    () async {
      final (c1, c2) = await pair();
      await until(() => c1.state.lan.peers == 1, what: 'peers');
      c1.setLocalDelivery(false);
      expect(c1.localDeliveryEnabled, isFalse);
      await until(() => !c1.state.lan.active, what: 'off');
      expect(c1.state.lan.peers, 0);
      await until(() => c2.state.lan.peers == 0, what: 'c2 forgets c1');
      c1.setLocalDelivery(true);
      await until(
        () => c1.state.lan.active && c1.state.lan.peers == 1,
        what: 'on',
      );
      c1.onAppPaused();
      await until(() => !c1.state.lan.active, what: 'paused');
      c1.onAppResumed();
      await until(() => c1.state.lan.active, what: 'resumed');
      c1.onNetworkChanged(false);
      await until(() => !c1.state.lan.active, what: 'no network');
      c1.onNetworkChanged(true);
      await until(
        () => c1.state.lan.active && c1.state.lan.peers == 1,
        what: 'network back',
      );
    },
  );

  test(
    'logout and namespace switch stop LAN; disabled before login stays off',
    () async {
      final (c1, _) = await pair();
      await until(() => c1.state.lan.active, what: 'active');
      final lan = c1.session!.lan!;
      await c1.logout();
      await until(() => !lan.isActive, what: 'stopped on logout');
      expect(c1.state.lan.active, isFalse);

      final c3 = await client(
        'Other',
        loopbackLan(await freeUdpPort(), const []),
      );
      c3.setLocalDelivery(false);
      await join(c3, 'family', 'pw');
      expect(c3.session!.lan!.isActive, isFalse);
      await join(c3, 'work', 'pw2'); // switches to the new namespace
      expect(c3.state.lan.active, isFalse);
      c3.setLocalDelivery(true);
      await until(() => c3.state.lan.active, what: 'on for work');
      final work = c3.session!.lan!;
      final family = c3.repo.state.namespaces.firstWhere(
        (n) => n.name == 'family',
      );
      await c3.switchTo(family.id);
      expect(work.isActive, isFalse);
      await until(() => c3.state.lan.active, what: 'on for family');
    },
  );

  test('no LanOptions: no LAN at all', () async {
    final c = await client('Plain', null);
    await join(c, 'family', 'pw');
    expect(c.session!.lan, isNull);
    c.setLocalDelivery(true);
    expect(c.state.lan, const LanStatus());
  });
}
