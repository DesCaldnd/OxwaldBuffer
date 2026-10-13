import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'providers.dart';

/// Non-visual widget (installed by `BufferApp`) that forwards app lifecycle
/// and connectivity changes to the core, so the event stream is not left on
/// a socket the OS killed while the app was in the background:
///
/// * mobile `paused` → [BufferClient.onAppPaused] (stream closed gracefully,
///   pushes queued); desktop keeps syncing in the background (tray,
///   auto-receive), so pause is not forwarded there;
/// * `resumed` → [BufferClient.onAppResumed] (immediate reconnect on a fresh
///   connection unless the stream is demonstrably alive);
/// * connectivity → [BufferClient.onNetworkChanged];
/// * `hidden` → [BufferClient.flushCache] (pending offline-cache writes).
/// * the «Доставка по локальной сети» setting →
///   [BufferClient.setLocalDelivery], and the Android multicast lock held
///   while the LAN transport runs ([multicastLockProvider]);
/// * the «Bluetooth» setting → [BufferClient.setBluetoothDelivery];
/// * the «Отправлять отчёты об ошибках и метрики» setting →
///   [Telemetry.setEnabled] ([telemetryProvider]).
class ConnectionLifecycle extends ConsumerStatefulWidget {
  const ConnectionLifecycle({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<ConnectionLifecycle> createState() =>
      _ConnectionLifecycleState();
}

class _ConnectionLifecycleState extends ConsumerState<ConnectionLifecycle> {
  late final AppLifecycleListener _listener;
  StreamSubscription<bool>? _net;
  ProviderSubscription<bool>? _lanSetting;
  ProviderSubscription<bool>? _lanActive;
  ProviderSubscription<bool>? _telemetrySetting;
  ProviderSubscription<bool>? _btSetting;

  @override
  void initState() {
    super.initState();
    final platform = ref.read(platformServicesProvider);
    final client = ref.read(bufferClientProvider);
    _listener = AppLifecycleListener(
      onPause: platform.isDesktop ? null : client.onAppPaused,
      onResume: client.onAppResumed,
      // The offline cache is written in batches: persist before the app
      // may be killed (mobile) or quit from the tray (desktop).
      onHide: () => unawaited(client.flushCache()),
    );
    _net = platform.connectivity.changes.listen(client.onNetworkChanged);
    _lanSetting = ref.listenManual(
        settingsProvider.select((s) => s.localNetworkDelivery),
        (_, on) => client.setLocalDelivery(on),
        fireImmediately: true);
    _btSetting = ref.listenManual(
        settingsProvider.select((s) => s.bluetoothDelivery),
        (_, on) => client.setBluetoothDelivery(on),
        fireImmediately: true);
    // Only the LAN transport needs the lock (Bluetooth does not).
    _lanActive = ref.listenManual(lanStatusProvider.select((s) => s.lanActive),
        (prev, on) {
      if (prev == null && !on) return;
      unawaited(ref.read(multicastLockProvider)(on).catchError((Object e) {
        debugPrint('multicast lock: $e');
      }));
    }, fireImmediately: true);
    final telemetry = ref.read(telemetryProvider);
    if (telemetry != null) {
      _telemetrySetting = ref.listenManual(
          settingsProvider.select((s) => s.sendTelemetry), (_, on) {
        if (on == telemetry.enabled) return;
        unawaited(telemetry.setEnabled(on).catchError((Object e) {
          debugPrint('telemetry: $e');
        }));
      }, fireImmediately: true);
    }
  }

  @override
  void dispose() {
    _listener.dispose();
    unawaited(_net?.cancel());
    _lanSetting?.close();
    _lanActive?.close();
    _telemetrySetting?.close();
    _btSetting?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
