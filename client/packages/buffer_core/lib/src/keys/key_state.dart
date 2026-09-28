import '../auth/client_version.dart' as cv;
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

/// State of a device's Ed25519 signing key (contract v1.2, spec §15.1).
enum DeviceSigningStatus {
  /// No signing key registered (client ≤ 1.3 or pre-v1.2 server): its
  /// content is "unverified".
  none,

  /// `signing_key_proof` verifies with our proof key (for this device: the
  /// server holds our current key). Its signatures can be verified.
  verified,

  /// A key is registered but its proof does not verify: signatures of this
  /// device are shown as invalid. Warn like an unverified device proof.
  invalid,

  /// The proof cannot be checked now (`needs_relogin`, or we have no proof
  /// key): its content is "unverified".
  unverifiable,
}

/// A device as shown on S10.
class DeviceView {
  const DeviceView({
    required this.info,
    required this.isSelf,
    required this.proofValid,
    required this.fingerprint,
    this.signing = DeviceSigningStatus.none,
  });
  final DeviceInfo info;
  final bool isSelf;
  final bool proofValid;
  final String fingerprint;

  /// Signing key state of the device (contract v1.2).
  final DeviceSigningStatus signing;

  /// "Не подтверждено паролем" warning.
  bool get unverified => !proofValid && !info.needsRelogin && !isSelf;

  /// The device reports a client able to read rich text / sensitive clips
  /// (`client_version ≥ 1.4.0`, CONTRACT.md §13.5).
  bool get supportsRichContent =>
      cv.supportsRichContent(info.clientVersion);

  DeviceView withInfo(DeviceInfo i) => DeviceView(
      info: i,
      isSelf: isSelf,
      proofValid: proofValid,
      fingerprint: fingerprint,
      signing: signing);
}
