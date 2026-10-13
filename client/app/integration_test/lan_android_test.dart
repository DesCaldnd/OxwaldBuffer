// LAN peer delivery (spec/lan.md) on a real device runtime (Android
// emulator / phone, also desktop): two buffer_core clients in this process
// join the same namespace on the real buffer-server and talk to each other
// over the device's loopback — UDP beacons, TCP listener + connect,
// authenticated handshake, clip delivery, file announce + peer download —
// plus the Android Wi-Fi multicast lock channel (`app.buffer/lan`).
//
// Emulators cannot broadcast to another device, so discovery targets the
// other client's loopback port instead of the broadcast address. Start it
// with the wrapper (server + --dart-define links; adb reverse on Android):
//
//   client/app/tool/run_integration.sh -d emulator-5554 integration_test/lan_android_test.dart
//
// Without the defines the test is skipped.
import 'dart:async';
import 'dart:io' as io;
import 'dart:math';
import 'dart:typed_data';

import 'package:buffer_app/state/providers.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';

const linkLan = String.fromEnvironment('BUFFER_IT_LINK_LAN');
const pwLan = String.fromEnvironment('BUFFER_IT_PASSWORD_LAN');

final _lo = io.InternetAddress.loopbackIPv4;

Future<void> until(bool Function() c,
    {String what = 'condition', Duration timeout = const Duration(seconds: 30)}) async {
  final sw = Stopwatch()..start();
  while (!c()) {
    if (sw.elapsed > timeout) throw TimeoutException('timeout: $what');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

/// A loopback UDP port that is free now (probe bound and closed).
Future<int> freeUdpPort() async {
  final rnd = Random.secure();
  for (var i = 0; i < 200; i++) {
    final p = 20000 + rnd.nextInt(10000);
    try {
      final s = await io.RawDatagramSocket.bind(_lo, p, reuseAddress: false);
      final closed = Completer<void>();
      s.listen((_) {}, onDone: closed.complete, onError: (Object _) {});
      s.close();
      await closed.future;
      return p;
    } on io.SocketException {
      continue;
    }
  }
  throw StateError('no free loopback UDP port');
}

LanOptions loopbackLan(int port, int peer) => LanOptions(
      discoveryPort: port,
      bindAddress: _lo,
      beaconTargets: [LanEndpoint(_lo, peer)],
      beaconInterval: const Duration(milliseconds: 300),
      peerTimeout: const Duration(seconds: 10),
    );

/// TCP proxy in front of the server that can cut a client off: [block]
/// silently drops the bytes of open connections and refuses new ones.
class GateProxy {
  GateProxy(this.target);
  final int target;
  late io.ServerSocket _server;
  final _links = <(io.Socket, io.Socket)>[];
  bool blocked = false;

  int get port => _server.port;

  Future<void> start() async {
    _server = await io.ServerSocket.bind(_lo, 0);
    _server.listen((c) async {
      if (blocked) {
        c.destroy();
        return;
      }
      final io.Socket up;
      try {
        up = await io.Socket.connect(_lo, target);
      } on io.SocketException {
        c.destroy();
        return;
      }
      final link = (c, up);
      _links.add(link);
      void close() {
        c.destroy();
        up.destroy();
        _links.remove(link);
      }

      c.listen((d) {
        if (!blocked) up.add(d);
      }, onDone: close, onError: (Object _) => close());
      up.listen((d) {
        if (!blocked) c.add(d);
      }, onDone: close, onError: (Object _) => close());
    });
  }

  void block() => blocked = true;

  /// Unblocks; the half-dead connections are reset so the client reconnects.
  void unblock() {
    blocked = false;
    for (final (c, up) in List.of(_links)) {
      c.destroy();
      up.destroy();
    }
    _links.clear();
  }

  Future<void> stop() async {
    unblock();
    await _server.close();
  }
}

BufferClient newClient(String name, LanOptions lan) => BufferClient(
      minArgon2Params: const Argon2idParams(memoryKib: 8, iterations: 1, parallelism: 1),
      kv: InMemoryKvStore(),
      secure: InMemorySecureStore(),
      device: DeviceDescriptor(
          displayName: name, platform: Platform.PLATFORM_ANDROID, clientVersion: 'it'),
      lanOptions: lan,
    );

LanTransport lanOf(BufferClient c) => c.session!.lan!.transports.single as LanTransport;

bool sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final configured = linkLan.isNotEmpty;

  testWidgets('multicast lock channel: acquire / release', (tester) async {
    final container = ProviderContainer(overrides: [
      if (io.Platform.isAndroid) multicastLockProvider.overrideWithValue(androidMulticastLock),
    ]);
    addTearDown(container.dispose);
    final lock = container.read(multicastLockProvider);
    await lock(true);
    await lock(true); // idempotent
    await lock(false);
    await lock(false);
  });

  testWidgets('two devices over loopback: discovery, clip, file announce + peer download',
      (tester) async {
    final link = ConnectLink.parse(linkLan);
    final proxy = GateProxy(link.port);
    await proxy.start();
    final pa = await freeUdpPort();
    final pb = await freeUdpPort();
    final a = newClient('Pixel A', loopbackLan(pa, pb));
    final b = newClient('Pixel B', loopbackLan(pb, pa));
    final tmp = await (await getTemporaryDirectory()).createTemp('lan-it');
    // Held for the whole scenario, as the app does while LAN runs.
    final lock = io.Platform.isAndroid ? androidMulticastLock : (bool _) async {};
    addTearDown(() async {
      await lock(false);
      await b.dispose();
      await a.dispose();
      await proxy.stop();
      await tmp.delete(recursive: true);
    });
    await lock(true);
    await a.init();
    await b.init();

    // A straight to the server; B through the proxy (same pinned cert).
    await a.addNamespace(check: await a.checkLink(link), password: pwLan, label: 'lan');
    await b.addNamespace(
        check: await b.checkServer(ServerAddress(link.host, proxy.port), link.namespace,
            pinSha256Hex: link.certSha256Hex),
        password: pwLan,
        label: 'lan');
    await until(
        () =>
            a.state.connection == ConnectionStatus.online &&
            b.state.connection == ConnectionStatus.online,
        what: 'online');
    await until(() => a.state.devices.length == 2 && b.state.devices.length == 2,
        what: 'device lists');
    await until(() => b.state.keys.status == KeyStatus.ready, what: 'B got the key');

    // Discovery: UDP beacons both ways.
    expect(a.localDeliveryEnabled, isTrue);
    await until(() => a.state.lan.peers == 1 && b.state.lan.peers == 1, what: 'LAN peers');
    expect(a.state.lan.active && b.state.lan.active, isTrue);
    final lanA = lanOf(a), lanB = lanOf(b);
    expect(lanA.port, isNotNull);
    expect(lanB.port, isNotNull);

    // Clip: B is cut off from the server, so it can only arrive over LAN.
    final clips = <ClipAddedEvent>[];
    final sub = b.events.listen((e) {
      if (e is ClipAddedEvent) clips.add(e);
    });
    addTearDown(sub.cancel);
    final accepted = lanB.acceptedConnections;
    proxy.block();
    const text = 'hello over the LAN from Android';
    final out = await a.pushClip(ClipPayload.text(text));
    expect(out.result, PushResult.sent);
    await until(() => clips.any((e) => e.item.id == out.clipId),
        what: 'clip on B over LAN');
    await until(
        () => b.state.history.any((h) => h.id == out.clipId && h.payload?.text == text),
        what: 'clip content on B');
    expect(lanB.acceptedConnections, greaterThan(accepted));
    expect(lanB.rejectedHandshakes, 0);
    expect(lanA.rejectedHandshakes, 0);

    // File: announced over LAN and downloaded from A while B still has no
    // server; identical bytes.
    final rnd = Random(7);
    final data = Uint8List.fromList(List.generate(3 * 1024 * 1024 + 123, (_) => rnd.nextInt(256)));
    final srcFile = io.File('${tmp.path}/report.bin');
    await srcFile.writeAsBytes(data, flush: true);
    final uploaded = await a.files.upload(await LocalFileSource.open(srcFile.path));
    await until(() => b.files.state.items.any((i) => i.id == uploaded.id && i.canDownload),
        what: 'file announced to B');
    final sentBefore = lanA.fileChunksSent;
    final dir = await io.Directory('${tmp.path}/dl').create();
    final path = await b.files.download(uploaded.id, directory: dir.path);
    // (BufferClient.files.state follows the engine's state stream.)
    FileItem item() => b.files.state.items.firstWhere((i) => i.id == uploaded.id);
    await until(() => item().transfer?.phase == TransferPhase.completed, what: 'download state');
    expect(item().transfer?.local, isTrue, reason: 'downloaded from the nearby device');
    expect(lanA.fileChunksSent, greaterThan(sentBefore));
    expect(sameBytes(await io.File(path).readAsBytes(), data), isTrue);

    // Back online: B catches up with the server (the clip is not doubled).
    proxy.unblock();
    await until(() => b.state.connection == ConnectionStatus.online, what: 'B online again');
    await until(
        () => b.state.history.any((h) => h.id == out.clipId && h.info.hasReceivedAt()),
        what: 'server copy merged');
    expect(clips.where((e) => e.item.id == out.clipId), hasLength(1));
    expect(b.state.history.where((h) => h.id == out.clipId), hasLength(1));
  }, skip: !configured, timeout: const Timeout(Duration(minutes: 3)));
}
