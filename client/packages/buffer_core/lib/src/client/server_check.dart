import '../crypto/bytes.dart';
import '../crypto/connect_link.dart';
import '../crypto/fingerprint.dart';

/// Result of S02 "Далее": server reachable, certificate known.
class ServerCheck {
  const ServerCheck({
    required this.address,
    required this.namespace,
    required this.certSha256Hex,
    required this.needsTrust,
    required this.pinnedFromLink,
    this.serverVersion = '',
    this.pin = true,
  });

  final ServerAddress address;
  final String namespace;

  /// Lowercase hex SHA-256 of the leaf certificate.
  final String certSha256Hex;

  /// Self-signed and not pinned yet → show S03.
  final bool needsTrust;

  /// Pin came from a connect link (#fp=) → S03 skipped.
  final bool pinnedFromLink;
  final String serverVersion;

  /// False when the certificate is trusted by the platform (CA mode): then
  /// the namespace is not pinned.
  final bool pin;

  /// The pin to store in the namespace (null in CA mode).
  String? get pinSha256Hex => pin ? certSha256Hex : null;

  List<String> get fingerprintLines =>
      formatCertFingerprintLines(hexDecode(certSha256Hex));
  String get fingerprintDisplay =>
      formatCertFingerprint(hexDecode(certSha256Hex));
}

class ServerUnavailableException implements Exception {
  ServerUnavailableException(this.cause);
  final Object cause;
  @override
  String toString() => 'ServerUnavailableException($cause)';
}

/// The server certificate does not match the pin ("Сертификат сервера
/// изменился").
class CertificateMismatchException implements Exception {
  CertificateMismatchException(this.expected, this.actual);
  final String expected;
  final String? actual;
  @override
  String toString() => 'CertificateMismatchException($expected != $actual)';
}
