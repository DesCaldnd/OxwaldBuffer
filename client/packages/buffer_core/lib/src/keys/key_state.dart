import '../gen/buffer/v1/common.pb.dart';

enum KeyStatus {
  /// Not known yet (before login / sync).
  unknown,

  /// Namespace has no epoch yet (first device is creating it).
  noEpoch,

  /// Current epoch key missing: waiting for an envelope (S07).
  waiting,

  /// Holding K_ns of the current epoch.
  ready,
}

class KeyState {
  const KeyState(this.status,
      {this.currentEpoch = 0, this.rotationRequired = false});
  final KeyStatus status;
  final int currentEpoch;
  final bool rotationRequired;

  @override
  bool operator ==(Object other) =>
      other is KeyState &&
      other.status == status &&
      other.currentEpoch == currentEpoch &&
      other.rotationRequired == rotationRequired;

  @override
  int get hashCode => Object.hash(status, currentEpoch, rotationRequired);

  @override
  String toString() => 'KeyState($status, epoch $currentEpoch)';
}

/// A device as shown on S10.
class DeviceView {
  const DeviceView({
    required this.info,
    required this.isSelf,
    required this.proofValid,
    required this.fingerprint,
  });
  final DeviceInfo info;
  final bool isSelf;
  final bool proofValid;
  final String fingerprint;

  /// "Не подтверждено паролем" warning.
  bool get unverified => !proofValid && !info.needsRelogin && !isSelf;

  DeviceView withInfo(DeviceInfo i) => DeviceView(
      info: i, isSelf: isSelf, proofValid: proofValid, fingerprint: fingerprint);
}
