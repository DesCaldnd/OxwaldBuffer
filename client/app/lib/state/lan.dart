import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'client_state_provider.dart';
import 'core_providers.dart';

/// Local network delivery of the active session (running, nearby
/// devices; spec/lan.md).
final lanStatusProvider = Provider<LanStatus>(
  (ref) => ref.watch(clientStateProvider.select((s) => s.lan)),
);

/// «Доставка по локальной сети» can be offered: the client was built with
/// [LanOptions] (not on iOS, where UDP broadcast needs a special
/// entitlement).
final localDeliverySupportedProvider = Provider<bool>(
  (ref) => ref.watch(bufferClientProvider).lanOptions != null,
);

/// «Bluetooth» can be offered: the client was built with a [BleRadio]
/// (feature-detected per platform, see `bluetoothPlatformSupported`).
final bluetoothSupportedProvider = Provider<bool>(
  (ref) => ref.watch(bufferClientProvider).bleRadio != null,
);

/// Largest clip / file sent over Bluetooth (shown in the setting's hint).
final bluetoothPayloadCapProvider = Provider<int>(
  (ref) => ref.watch(bufferClientProvider).btOptions.maxPayloadBytes,
);

/// Holds the Android `WifiManager.MulticastLock` while local delivery runs
/// (without it many devices drop broadcast datagrams). Overridden in
/// `main.dart` on Android (MainActivity.kt channel `app.buffer/lan`).
final multicastLockProvider = Provider<Future<void> Function(bool on)>(
  (ref) => (_) async {},
);

/// The Android implementation of [multicastLockProvider]: channel
/// `app.buffer/lan` (LanMulticast.kt).
Future<void> androidMulticastLock(bool on) => const MethodChannel('app.buffer/lan')
    .invokeMethod<void>('setMulticastLock', {'on': on});
