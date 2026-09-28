import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../platform/device_auth.dart';
import 'core_providers.dart';
import 'settings.dart';

export '../platform/device_auth.dart';

/// Biometric / device-credential checker (override in tests with
/// [FakeDeviceAuth]).
final deviceAuthProvider =
    Provider<DeviceAuthService>((ref) => LocalAuthDeviceAuth());

/// Whether «Блокировка биометрией» can be turned on here.
final deviceAuthAvailableProvider = FutureProvider<bool>(
    (ref) => ref.watch(deviceAuthProvider).isAvailable());

/// Marks the app window secure while the app lock is enabled (Android
/// FLAG_SECURE: no Recents thumbnail, screenshots or screen sharing of clip
/// contents). Overridden in `main.dart` on Android.
final secureWindowProvider =
    Provider<Future<void> Function(bool on)>((ref) => (_) async {});

/// A quick action (Android tile / widget) is being handled
/// (LaunchIntentListener): the lock gate does not prompt meanwhile.
final quickActionRunningProvider = StateProvider<bool>((ref) => false);

/// Timer factory of the delayed lock (overridden in tests).
final lockTimerProvider =
    Provider<Timer Function(Duration, void Function())>((ref) => Timer.new);

class AppLockState {
  const AppLockState(
      {this.locked = false, this.authenticating = false, this.failed = false});

  /// History, clip contents and files are hidden behind the lock screen.
  final bool locked;

  /// The system prompt is showing (lifecycle changes are ignored meanwhile:
  /// Android's credential screen pauses the activity).
  final bool authenticating;

  /// The last attempt failed or was cancelled.
  final bool failed;

  @override
  bool operator ==(Object other) =>
      other is AppLockState &&
      other.locked == locked &&
      other.authenticating == authenticating &&
      other.failed == failed;

  @override
  int get hashCode => Object.hash(locked, authenticating, failed);

  @override
  String toString() =>
      'AppLockState(locked: $locked, auth: $authenticating, failed: $failed)';
}

/// App lock (S12 «Блокировка биометрией»): locked on cold start and after
/// the app was in the background for at least [AppSettings.lockDelay].
/// Only the UI is locked: tray actions, hotkeys and background sync keep
/// working. Lifecycle events come from `AppLockGate`.
class AppLockNotifier extends Notifier<AppLockState> {
  DateTime? _backgroundedAt;

  /// Locks once [AppSettings.lockDelay] has passed in the background, so the
  /// tray preview and notifications hide content on time (not only when the
  /// window is shown again).
  Timer? _delayTimer;

  /// The user authenticated in this process (unlock or enabling the lock):
  /// settings that finish loading later must not lock again.
  var _authenticatedOnce = false;

  bool get _enabled => ref.read(settingsProvider).biometricLock;
  DateTime _now() => ref.read(clockProvider)();

  @override
  AppLockState build() {
    ref.onDispose(() => _delayTimer?.cancel());
    ref.listen(settingsProvider.select((s) => s.biometricLock), (prev, on) {
      if (!on) {
        _backgroundedAt = null;
        _delayTimer?.cancel();
        state = const AppLockState();
      } else if (prev == false && !_authenticatedOnce) {
        // Persisted settings loaded after start: this is still cold start.
        state = const AppLockState(locked: true);
      }
    });
    return AppLockState(locked: ref.read(settingsProvider).biometricLock);
  }

  /// The app went to the background (window hidden / app paused).
  void backgrounded() {
    if (!_enabled || state.authenticating || state.locked) return;
    if (ref.read(settingsProvider).lockDelay.duration == Duration.zero) {
      // Lock now: the app switcher snapshot should not show the history.
      state = const AppLockState(locked: true);
      return;
    }
    if (_backgroundedAt != null) return;
    _backgroundedAt = _now();
    _delayTimer?.cancel();
    _delayTimer = ref.read(lockTimerProvider)(
        ref.read(settingsProvider).lockDelay.duration, () {
      if (_backgroundedAt != null &&
          _enabled &&
          !state.authenticating &&
          !state.locked) {
        state = const AppLockState(locked: true);
      }
    });
  }

  /// The app is visible again: locks if it was away long enough.
  void foregrounded() {
    final at = _backgroundedAt;
    _backgroundedAt = null;
    _delayTimer?.cancel();
    if (!_enabled || state.authenticating || state.locked || at == null) {
      return;
    }
    final away = _now().difference(at);
    if (away >= ref.read(settingsProvider).lockDelay.duration) {
      state = const AppLockState(locked: true);
    }
  }

  /// Shows the system prompt; unlocks on success.
  Future<bool> unlock(String reason) async {
    if (!state.locked) return true;
    if (state.authenticating) return false;
    state = const AppLockState(locked: true, authenticating: true);
    final ok = await ref.read(deviceAuthProvider).authenticate(reason);
    if (ok) {
      _authenticatedOnce = true;
      _backgroundedAt = null;
      _delayTimer?.cancel();
      state = const AppLockState();
    } else {
      state = const AppLockState(locked: true, failed: true);
    }
    return ok;
  }

  /// Turns the lock on after a successful check (so a user without working
  /// biometrics cannot lock themselves out). False if unavailable/failed.
  Future<bool> enable(String reason) async {
    if (state.authenticating) return false;
    final auth = ref.read(deviceAuthProvider);
    if (!await auth.isAvailable()) return false;
    state = const AppLockState(authenticating: true);
    final ok = await auth.authenticate(reason);
    state = const AppLockState();
    if (!ok) return false;
    _authenticatedOnce = true;
    _backgroundedAt = null;
    await ref.read(settingsProvider.notifier).setBiometricLock(true);
    return true;
  }

  Future<void> disable() =>
      ref.read(settingsProvider.notifier).setBiometricLock(false);
}

final appLockProvider =
    NotifierProvider<AppLockNotifier, AppLockState>(AppLockNotifier.new);
