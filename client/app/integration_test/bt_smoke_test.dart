// Bluetooth LE smoke test (spec/bt.md) on a real device runtime: the
// platform radio (`PluginBleRadio`, bluetooth_low_energy plugin) starts the
// GATT service, advertises a tag, scans and stops again without crashing.
// Two-device delivery cannot be tested here (one device, and emulators have
// no usable Bluetooth): when the radio is unsupported / off / not permitted
// the radio part is skipped with a message (the permission-denied path must
// still not crash).
//
//   cd client/app && flutter test integration_test/bt_smoke_test.dart -d macos
//   cd client/app && flutter test integration_test/bt_smoke_test.dart -d emulator-5554

import 'package:buffer_app/platform/ble_radio.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

Future<BleRadioState> settledState(BleRadio r) async {
  // The plugin reports `unknown` until the OS answered.
  final sw = Stopwatch()..start();
  var s = r.state;
  final sub = r.stateChanges.listen((x) => s = x);
  while (s == BleRadioState.unknown && sw.elapsed < const Duration(seconds: 5)) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    s = r.state;
  }
  await sub.cancel();
  return s;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('BLE radio: advertise + scan start and stop without crashing',
      (t) async {
    if (!bluetoothPlatformSupported) {
      markTestSkipped('Bluetooth not supported on this platform');
      return;
    }
    final radio = PluginBleRadio();
    var state = await settledState(radio);
    if (state == BleRadioState.unauthorized) {
      // Android 12+: the runtime dialog; denial must be graceful.
      // Nobody answers the dialog in CI: unanswered counts as denied.
      final granted = await radio.authorize().timeout(
        const Duration(seconds: 10),
        onTimeout: () => false,
      );
      debugPrint('bluetooth permission granted: $granted');
      state = await settledState(radio);
    }
    if (state != BleRadioState.ready) {
      markTestSkipped(
        'Bluetooth radio not usable here (${state.name}): emulator without '
        'BLE, adapter off or permission denied — radio part skipped',
      );
      return;
    }
    final sightings = <BleSighting>[];
    final sub = radio.sightings.listen(sightings.add);
    if (radio.canAdvertise) {
      final tag = Uint8List.fromList([...btTagPrefix, ...List.filled(10, 7)]);
      try {
        await radio.startAdvertising(tag);
      } on Object catch (e) {
        // Adapters without peripheral support (some Windows / emulators).
        debugPrint('advertising refused: $e');
      }
    }
    await radio.startScan();
    await Future<void>.delayed(const Duration(seconds: 3));
    await radio.stopScan();
    await radio.stopAdvertising();
    await sub.cancel();
    debugPrint('Buffer tags seen nearby: ${sightings.length}');
    // Nothing to assert about the air: only that the radio ran.
    expect(radio.state, isNot(BleRadioState.unknown));
  });

  testWidgets('BtTransport starts and stops on the platform radio',
      (t) async {
    if (!bluetoothPlatformSupported) {
      markTestSkipped('Bluetooth not supported on this platform');
      return;
    }
    final radio = PluginBleRadio();
    final state = await settledState(radio);
    if (state != BleRadioState.ready) {
      markTestSkipped('Bluetooth radio not usable here (${state.name})');
      return;
    }
    final bt = BtTransport(radio: radio);
    final ctx = PeerContext(
      namespace: 'smoke',
      proofKey: Uint8List(32)..[0] = 1,
      deviceId: 'smoke-device',
      staticPrivateKey: Uint8List(32)..[0] = 2,
      staticPublicKey: Uint8List(32)..[0] = 3,
      authorize: (_, _) async => false,
      onClip: (_, _) async => LanAckStatus.LAN_ACK_STATUS_REJECTED,
      maxClipBytes: () => 1 << 20,
      memberDeviceIds: () => const [],
    );
    await bt.start(ctx);
    final sw = Stopwatch()..start();
    while (!bt.isLive && sw.elapsed < const Duration(seconds: 5)) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(bt.isLive, isTrue);
    await Future<void>.delayed(const Duration(seconds: 2));
    expect(bt.peers, isEmpty); // nobody of namespace "smoke" around
    await bt.dispose();
  });
}
