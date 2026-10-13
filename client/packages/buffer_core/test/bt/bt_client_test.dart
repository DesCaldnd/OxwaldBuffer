import 'dart:async';

import 'package:buffer_core/buffer_core.dart';
import 'package:test/test.dart';

import '../support/fake/fake_server.dart';
import '../support/fake_ble.dart';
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

const btTest = BtOptions(
  peerTimeout: Duration(seconds: 2),
  connectTimeout: Duration(seconds: 1),
  handshakeTimeout: Duration(seconds: 2),
  transferTimeout: Duration(seconds: 5),
);

/// BufferClient wiring of the Bluetooth transport: setting, lifecycle,
/// independence from the network, status for the UI.
void main() {
  late FakeBufferServer server;
  late ServerAddress addr;
  late FakeBleNetwork air;
  final clients = <BufferClient>[];

  setUp(() async {
    server = FakeBufferServer();
    await server.addNamespace('family', 'pw');
    await server.start(tls: true);
    addr = ServerAddress('127.0.0.1', server.port);
    air = FakeBleNetwork();
  });
  tearDown(() async {
    for (final c in clients) {
      await c.dispose();
    }
    clients.clear();
    await server.stop();
  });

  Future<BufferClient> client(
    String name, {
    LanOptions? lan,
    BleRadio? radio,
  }) async {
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
      bleRadio: radio,
      btOptions: btTest,
    );
    clients.add(c);
    await c.init();
    return c;
  }

  Future<void> join(BufferClient c) async {
    final check = await c.checkServer(addr, 'family', pinSha256Hex: fixturePin);
    await c.addNamespace(check: check, password: 'pw', label: 'family');
  }

  /// Two signed-in clients with Bluetooth (and optionally LAN), each
  /// listing the other.
  Future<(BufferClient, BufferClient)> pair({bool lan = false}) async {
    final pa = await freeUdpPort();
    final pb = await freeUdpPort();
    final c1 = await client(
      'One',
      lan: lan ? loopbackLan(pa, [pb]) : null,
      radio: air.radio('11'),
    );
    final c2 = await client(
      'Two',
      lan: lan ? loopbackLan(pb, [pa]) : null,
      radio: air.radio('22'),
    );
    await join(c1);
    await join(c2);
    await c1.session!.keys.refreshDevices();
    await c2.session!.keys.refreshDevices();
    return (c1, c2);
  }

  test('Bluetooth only (iOS-like): runs, finds the peer, shows it', () async {
    final (c1, c2) = await pair();
    await until(
      () =>
          c1.state.lan.bluetoothActive &&
          c1.state.lan.bluetoothPeers == 1 &&
          c2.state.lan.bluetoothPeers == 1,
      what: 'found over BT',
    );
    expect(c1.state.lan.active, isTrue);
    expect(c1.state.lan.lanActive, isFalse);
    expect(c1.state.lan.lanPeers, 0);
    expect(c1.state.lan.peers, 1);
    expect(c1.state.lan.bluetoothState, BleRadioState.ready);
  });

  test(
    'network loss stops the LAN, not Bluetooth; settings are independent',
    () async {
      final (c1, _) = await pair(lan: true);
      await until(
        () => c1.state.lan.lanPeers == 1 && c1.state.lan.bluetoothPeers == 1,
        what: 'both',
      );
      c1.onNetworkChanged(false);
      await until(() => !c1.state.lan.lanActive, what: 'LAN stopped');
      expect(c1.state.lan.bluetoothActive, isTrue);
      expect(c1.state.lan.bluetoothPeers, 1);
      c1.onNetworkChanged(true);
      await until(() => c1.state.lan.lanPeers == 1, what: 'LAN back');

      c1.setBluetoothDelivery(false);
      await until(
        () =>
            !c1.state.lan.bluetoothActive &&
            c1.state.lan.bluetoothState == null,
        what: 'BT off',
      );
      expect(c1.bluetoothDeliveryEnabled, isFalse);
      expect(c1.state.lan.lanActive, isTrue);
      expect(air.radios['11']!.advertising, isNull);
      c1.setLocalDelivery(false);
      await until(() => !c1.state.lan.active, what: 'all off');
      c1.setBluetoothDelivery(true);
      await until(
        () => c1.state.lan.bluetoothPeers == 1 && !c1.state.lan.lanActive,
        what: 'BT only again',
      );
    },
  );

  test('pause stops Bluetooth; resume restarts it', () async {
    final (c1, _) = await pair();
    await until(() => c1.state.lan.bluetoothActive, what: 'on');
    c1.onAppPaused();
    await until(() => !c1.state.lan.active, what: 'paused');
    expect(air.radios['11']!.scanning, isFalse);
    c1.onAppResumed();
    await until(() => c1.state.lan.bluetoothPeers == 1, what: 'resumed');
  });

  test('permission denied: status says so, nothing runs', () async {
    final r = air.radio('33', state: BleRadioState.unauthorized)
      ..grantPermission = false;
    final c = await client('Denied', radio: r);
    await join(c);
    await until(
      () => c.state.lan.bluetoothState == BleRadioState.unauthorized,
      what: 'unauthorized shown',
    );
    expect(c.state.lan.bluetoothActive, isFalse);
    expect(r.authorizeCalls, 1);
    expect(r.advertising, isNull);
  });

  test('no radio: no Bluetooth transport', () async {
    final c = await client('Plain', lan: loopbackLan(await freeUdpPort(), []));
    await join(c);
    expect(c.session!.lan!.transports.map((t) => t.name), ['lan']);
    expect(c.state.lan.bluetoothState, isNull);
  });
}
