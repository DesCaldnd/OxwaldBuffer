import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:local_auth/local_auth.dart';

/// Biometric / device-credential check for the app lock (S12
/// «Блокировка биометрией»): Android BiometricPrompt with device credential
/// fallback, iOS/macOS Touch ID / Face ID / password, Windows Hello.
abstract interface class DeviceAuthService {
  /// The device can authenticate the user (biometrics or a device
  /// credential is set up). False on platforms without support (Linux).
  Future<bool> isAvailable();

  /// Shows the system prompt with [reason]; true when the user passed.
  /// Never throws (errors, cancel and lockout are false).
  Future<bool> authenticate(String reason);
}

/// local_auth implementation.
class LocalAuthDeviceAuth implements DeviceAuthService {
  LocalAuthDeviceAuth([LocalAuthentication? auth])
      : _auth = auth ?? LocalAuthentication();

  final LocalAuthentication _auth;

  @override
  Future<bool> isAvailable() async {
    try {
      return await _auth.isDeviceSupported();
    } on Object catch (e) {
      debugPrint('local_auth unavailable: $e');
      return false;
    }
  }

  @override
  Future<bool> authenticate(String reason) async {
    try {
      // biometricOnly: false → the device PIN / password is accepted too.
      return await _auth.authenticate(
          localizedReason: reason, persistAcrossBackgrounding: true);
    } on Object catch (e) {
      debugPrint('local_auth failed: $e');
      return false;
    }
  }
}

/// Scripted [DeviceAuthService] (tests): [available], and [results]
/// consumed per [authenticate] call (default [defaultResult]); with
/// [hold] set, [authenticate] waits for [release].
class FakeDeviceAuth implements DeviceAuthService {
  FakeDeviceAuth({this.available = true, this.defaultResult = true});

  bool available;
  bool defaultResult;
  final results = <bool>[];
  final reasons = <String>[];
  bool hold = false;
  Completer<bool>? _pending;

  int get calls => reasons.length;

  @override
  Future<bool> isAvailable() async => available;

  @override
  Future<bool> authenticate(String reason) {
    reasons.add(reason);
    final r = results.isEmpty ? defaultResult : results.removeAt(0);
    if (!hold) return Future.value(r);
    final c = _pending = Completer<bool>();
    return c.future;
  }

  /// Completes a held [authenticate] call with [result].
  void release(bool result) {
    final c = _pending;
    _pending = null;
    c?.complete(result);
  }
}
