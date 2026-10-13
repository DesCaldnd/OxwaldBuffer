import 'dart:io' as io;

import 'package:buffer_core/buffer_core.dart';
import 'package:buffer_native_crypto/buffer_native_crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'desktop/desktop_integration.dart';
import 'platform/android_aead.dart';
import 'platform/ble_radio.dart';
import 'platform/desktop_services.dart';
import 'platform/launch_intents.dart';
import 'platform/stores.dart';
import 'state/providers.dart';
import 'ui/buffer_app.dart';
import 'ui/launch_intent_listener.dart';
import 'ui/screens/app_settings/settings_rows.dart' show appVersionProvider;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Native AES-GCM for clips/files (OS crypto: CommonCrypto / CNG / OpenSSL
  // via FFI, javax.crypto on Android), each checked against a known answer;
  // pure Dart off-isolate if none works on this platform.
  aeadBackend = await selectAeadBackend(
      platformBackend: io.Platform.isAndroid ? const AndroidAeadBackend() : null,
      onFallback: (e) => debugPrint('native AES-GCM unavailable: $e'));
  debugPrint('AES-GCM backend: ${aeadBackend.name}');
  final services = createPlatformServices();
  final kv = await PrefsKvStore.open();
  final version = await _appVersion();
  // Loaded before the first frame so the app lock covers cold start.
  final settings = await SettingsNotifier.load(kv);
  final client = BufferClient(
    kv: kv,
    secure: FlutterSecureStore(),
    // History, devices and files of the last session are shown at once
    // (also offline) and not downloaded again.
    cache: await openLocalCache(),
    device: DeviceDescriptor(
      displayName: _deviceName(),
      platform: _platform(),
      clientVersion: version,
    ),
    // Interrupted uploads resume after a restart (contract v1.2): files by
    // path, Android picker documents by their content URI.
    resolveUploadSource: services.fileSystem.resolveUploadSource,
    // Clips also go directly to nearby devices on the same Wi-Fi / LAN
    // (spec/lan.md). Not on iOS: sending UDP broadcast there needs the
    // restricted com.apple.developer.networking.multicast entitlement.
    lanOptions: io.Platform.isIOS ? null : const LanOptions(),
    // And over Bluetooth LE when no shared network is around (spec/bt.md);
    // small payloads only. Everywhere the plugin runs (Linux: central
    // only).
    bleRadio: bluetoothPlatformSupported ? PluginBleRadio() : null,
  );

  if (services.isDesktop) {
    await _safe(services.window.init);
    await _safe(services.tray.init);
  }
  await _safe(services.notifications.init);
  // Before init starts the session: with the setting off, local delivery
  // must not run (beacons, receiver) until the UI applies the setting.
  client.setLocalDelivery(settings?.localNetworkDelivery ?? true);
  client.setBluetoothDelivery(settings?.bluetoothDelivery ?? true);
  await _safe(client.init);

  final container = ProviderContainer(overrides: [
    bufferClientProvider.overrideWithValue(client),
    platformServicesProvider.overrideWithValue(services),
    kvStoreProvider.overrideWithValue(kv),
    appVersionProvider.overrideWithValue(version),
    // Deep links (buffer://…) and the Android tile / widget.
    if (io.Platform.isAndroid || io.Platform.isMacOS)
      launchIntentsProvider.overrideWithValue(ChannelLaunchIntents()),
    if (settings != null) initialSettingsProvider.overrideWithValue(settings),
    // FLAG_SECURE while the app lock is on (MainActivity.kt).
    if (io.Platform.isAndroid)
      secureWindowProvider.overrideWithValue((on) =>
          const MethodChannel('app.buffer/window')
              .invokeMethod<void>('setSecure', {'on': on})),
    // Broadcast datagrams need a Wi-Fi multicast lock (MainActivity.kt).
    if (io.Platform.isAndroid)
      multicastLockProvider.overrideWithValue(androidMulticastLock),
  ]);
  if (services.isDesktop) {
    // Auto-send/receive, global hotkeys, tray menu (README §8, S14/S15).
    container.read(desktopIntegrationProvider);
  }

  runApp(UncontrolledProviderScope(
    container: container,
    child: const BufferApp(),
  ));
}

/// Version from pubspec.yaml (e.g. "1.1.0"), without the build number.
Future<String> _appVersion() async {
  try {
    return (await PackageInfo.fromPlatform()).version;
  } on Object catch (e) {
    debugPrint('package info failed: $e');
    return 'unknown';
  }
}

Future<void> _safe(Future<void> Function() f) async {
  try {
    await f();
  } on Object catch (e, st) {
    debugPrint('init failed: $e\n$st');
  }
}

String _deviceName() {
  try {
    final h = io.Platform.localHostname.replaceAll(RegExp(r'\.local$'), '');
    if (h.isNotEmpty) return h;
  } on Object {
    // fall through
  }
  return io.Platform.operatingSystem;
}

Platform _platform() {
  if (io.Platform.isMacOS) return Platform.PLATFORM_MACOS;
  if (io.Platform.isWindows) return Platform.PLATFORM_WINDOWS;
  if (io.Platform.isLinux) return Platform.PLATFORM_LINUX;
  if (io.Platform.isAndroid) return Platform.PLATFORM_ANDROID;
  if (io.Platform.isIOS) return Platform.PLATFORM_IOS;
  return Platform.PLATFORM_UNSPECIFIED;
}
