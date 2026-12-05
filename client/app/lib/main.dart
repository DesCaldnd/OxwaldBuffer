import 'dart:async';
import 'dart:io' as io;

import 'package:buffer_core/buffer_core.dart';
import 'package:buffer_native_crypto/buffer_native_crypto.dart';
import 'package:flutter/foundation.dart' show kProfileMode, kReleaseMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:oxwald_proto/oxwald_proto.dart' as proto;

import 'desktop/desktop_integration.dart';
import 'ecosystem/buffer_account.dart';
import 'ecosystem/native_pass_login.dart';
import 'platform/android_aead.dart';
import 'platform/crash_reports.dart';
import 'platform/ble_radio.dart';
import 'platform/desktop_services.dart';
import 'platform/error_hooks.dart';
import 'platform/launch_intents.dart';
import 'platform/os_version.dart';
import 'platform/stores.dart';
import 'state/providers.dart';
import 'ui/buffer_app.dart';
import 'ui/launch_intent_listener.dart';
import 'ui/screens/app_settings/settings_rows.dart' show appVersionProvider;

Future<void> main() async {
  final startup = Stopwatch()..start();
  WidgetsFlutterBinding.ensureInitialized();
  // Telemetry first, so the error hooks cover the rest of the start-up.
  final kv = await PrefsKvStore.open();
  final version = await _appVersion();
  // Loaded before the first frame so the app lock covers cold start.
  final settings = await SettingsNotifier.load(kv);
  final telemetry = await _createTelemetry(kv, version, settings);
  installErrorHooks(telemetry);
  // Native AES-GCM for clips/files (OS crypto: CommonCrypto / CNG / OpenSSL
  // via FFI, javax.crypto on Android), each checked against a known answer;
  // pure Dart off-isolate if none works on this platform.
  aeadBackend = await selectAeadBackend(
      platformBackend: io.Platform.isAndroid ? const AndroidAeadBackend() : null,
      onFallback: (e) => debugPrint('native AES-GCM unavailable: $e'));
  debugPrint('AES-GCM backend: ${aeadBackend.name}');
  final services = createPlatformServices();
  final secure = FlutterSecureStore();
  final client = BufferClient(
    kv: kv,
    secure: secure,
    ecosystemOnly: true,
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
    // Error reports and metrics to the user's own server (setting
    // «Отправлять отчёты об ошибках и метрики»).
    telemetry: telemetry,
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
  final account = BufferAccount(client: client, platform: NativePassLogin(),
      storage: BufferPassStorage(secure), deviceName: _deviceName(),
      devicePlatform: _passPlatform());
  unawaited(account.restore());
  unawaited(_safe(rememberLinuxInstall));
  // Crashes / ANRs / hangs of previous runs (Android exit info, MetricKit),
  // in the background; then the first report goes out.
  if (telemetry.enabled) {
    unawaited(_reportNativeCrashes(telemetry, kv));
  }

  final container = ProviderContainer(overrides: [
    bufferClientProvider.overrideWithValue(client),
    bufferAccountProvider.overrideWith((_) => account),
    telemetryProvider.overrideWithValue(telemetry),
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
  // Time from main() to the first frame (after client.init).
  WidgetsBinding.instance.addPostFrameCallback((_) {
    try {
      telemetry.observe('startup_time', startup.elapsed);
    } on Object catch (e) {
      debugPrint('telemetry: $e');
    }
  });
}

proto.DevicePlatform _passPlatform() {
  if (io.Platform.isAndroid) return proto.DevicePlatform.DEVICE_PLATFORM_ANDROID;
  if (io.Platform.isWindows) return proto.DevicePlatform.DEVICE_PLATFORM_WINDOWS;
  if (io.Platform.isLinux) return proto.DevicePlatform.DEVICE_PLATFORM_LINUX;
  return proto.DevicePlatform.DEVICE_PLATFORM_MACOS;
}

/// Telemetry of this device (KV-persisted queue, restored before start-up
/// continues). Never throws.
Future<Telemetry> _createTelemetry(
    KvStore kv, String version, AppSettings? settings) async {
  final telemetry = Telemetry(
    kv: kv,
    info: TelemetryClientInfo(
      platform: _platform(),
      appVersion: version,
      osVersion: io.Platform.isAndroid
          ? await nativeOsVersion()
          : coarseOsVersion(io.Platform.operatingSystemVersion),
      deviceModel: (io.Platform.isAndroid ||
              io.Platform.isIOS ||
              io.Platform.isMacOS)
          ? await nativeDeviceModel()
          : '',
      buildMode: kReleaseMode
          ? 'release'
          : kProfileMode
              ? 'profile'
              : 'debug',
    ),
    enabled: settings?.sendTelemetry ?? true,
  );
  try {
    await telemetry.load();
  } on Object catch (e) {
    debugPrint('telemetry load failed: $e');
  }
  return telemetry;
}

Future<void> _reportNativeCrashes(Telemetry telemetry, KvStore kv) async {
  try {
    final n = await NativeCrashReports(telemetry: telemetry, kv: kv).collect();
    if (n > 0) debugPrint('native crash reports: $n');
    await telemetry.flush();
  } on Object catch (e) {
    debugPrint('native crash reports failed: $e');
  }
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
