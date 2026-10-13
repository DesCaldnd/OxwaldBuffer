import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/dart.dart' show DartSha256;
import 'package:grpc/grpc.dart';

import '../crypto/bytes.dart';

Uint8List sha256Sync(List<int> data) =>
    Uint8List.fromList(const DartSha256().hashSync(data).bytes);

/// True when [host] is a DNS name for which a pinned namespace may migrate
/// to CA validation (see [PinnedChannelCredentials]): never for IP literals
/// (also bracketed IPv6) or `localhost` / `*.localhost`.
bool isDnsHost(String host) {
  var h = host.trim().toLowerCase();
  if (h.endsWith('.')) h = h.substring(0, h.length - 1);
  if (h.isEmpty) return false;
  if (h.startsWith('[') && h.endsWith(']')) return false;
  if (h.contains(':')) return false; // IPv6 literal
  if (InternetAddress.tryParse(h) != null) return false;
  if (h == 'localhost' || h.endsWith('.localhost')) return false;
  return true;
}

/// TLS client context validating against [trustedRootsPem] (PEM bytes) or,
/// when null, the platform's trusted roots. Hostname verification is done by
/// `SecureSocket` against the `host` it is given.
SecurityContext trustedSecurityContext(List<int>? trustedRootsPem) {
  final c = SecurityContext(withTrustedRoots: trustedRootsPem == null);
  if (trustedRootsPem != null) c.setTrustedCertificatesBytes(trustedRootsPem);
  return c..setAlpnProtocols(supportedAlpnProtocols, false);
}

/// Pin of one namespace. Records the last certificate that failed pin
/// verification, so the UI can show "Сертификат сервера изменился", and the
/// migration of the namespace to CA validation ([caMigrated]).
class PinVerifier {
  PinVerifier(String expectedSha256Hex)
      : expected = expectedSha256Hex.toLowerCase();

  final String expected;
  String? mismatchSha256Hex;

  /// The leaf did not match the pin but the chain validated against the
  /// trusted roots for the (DNS) host: the pin is obsolete (e.g. the server
  /// moved from a self-signed certificate to Let's Encrypt). From then on
  /// only CA-valid certificates are accepted by this verifier, also the
  /// formerly pinned one is not.
  bool caMigrated = false;

  /// SHA-256 (hex) of the CA-valid leaf that triggered the migration.
  String? caLeafSha256Hex;

  /// Called once when [caMigrated] becomes true (the owner clears the
  /// stored pin).
  void Function()? onCaMigration;

  bool get mismatchSeen => mismatchSha256Hex != null;

  /// Checks the handshake's leaf [cert]. [caValid]: the chain validated
  /// against the trusted roots and the hostname matched, and the host may
  /// migrate (DNS name); then a non-matching leaf is accepted and the pin
  /// is dropped.
  bool verify(X509Certificate cert, {bool caValid = false}) {
    final actual = hexEncode(sha256Sync(cert.der));
    if (!caMigrated && actual == expected) return true;
    if (caValid) {
      if (!caMigrated) {
        caMigrated = true;
        caLeafSha256Hex = actual;
        onCaMigration?.call();
      }
      return true;
    }
    mismatchSha256Hex = actual;
    return false;
  }
}

/// TLS credentials of a pinned channel: a self-signed or CA-issued leaf is
/// accepted if the SHA-256 of its DER matches the pin; hostname and CA are
/// then ignored.
///
/// The pin is checked by [secure] against the LEAF certificate (the one the
/// server proved possession of in the handshake), after the handshake.
/// `onBadCertificate` cannot be used for this: Dart calls it once with the
/// certificate where chain validation failed (the top of the presented
/// chain), so a chain `[attacker leaf, pinned cert]` would pass. Only
/// connectors that call [secure] (`MeteredTransportConnector`, used by
/// every channel of `ChannelFactory`) can use these credentials; grpc's
/// default connector rejects every certificate with them.
///
/// Migration to CA mode ([allowCaMigration], only for DNS hosts, see
/// [isDnsHost]): the handshake validates the chain against the trusted
/// roots ([trustedRootsPem], default: the platform's) and the hostname; a
/// leaf that does not match the pin is accepted only if that validation
/// succeeded, i.e. `onBadCertificate` was never invoked. The pinned
/// certificate plays no role in that decision, so `[attacker leaf, pinned
/// cert]` gains nothing: the attacker leaf must itself chain to a trusted
/// root for the hostname. See [PinVerifier.caMigrated].
class PinnedChannelCredentials extends ChannelCredentials {
  PinnedChannelCredentials(this.verifier,
      {this.trustedRootsPem, this.allowCaMigration = false})
      : super.secure(onBadCertificate: _reject);

  final PinVerifier verifier;
  final List<int>? trustedRootsPem;
  final bool allowCaMigration;

  static bool _reject(X509Certificate _, String _) => false;

  /// Context for grpc's default connector: trusts nothing, so (with
  /// [_reject]) every certificate is refused there.
  @override
  SecurityContext get securityContext =>
      SecurityContext(withTrustedRoots: false)
        ..setAlpnProtocols(supportedAlpnProtocols, false);

  /// TLS handshake over [socket], then the leaf pin check. On any failure
  /// the socket is destroyed; a pin mismatch is recorded in [verifier].
  Future<SecureSocket> secure(Socket socket, String host) async {
    final SecureSocket s;
    // Stays true only if the chain and hostname validated (Dart calls
    // onBadCertificate for any chain or hostname failure).
    var caValid = allowCaMigration && isDnsHost(host);
    try {
      s = await SecureSocket.secure(socket,
          host: host,
          context: caValid ? trustedSecurityContext(trustedRootsPem) : securityContext,
          // The handshake itself never fails on the certificate: the leaf
          // is checked below once the handshake has proven possession of
          // its key.
          onBadCertificate: (_) {
            caValid = false;
            return true;
          });
    } catch (_) {
      socket.destroy();
      rethrow;
    }
    final leaf = s.peerCertificate;
    if (leaf == null || !verifier.verify(leaf, caValid: caValid)) {
      s.destroy();
      throw const HandshakeException(
          'server certificate does not match the pin');
    }
    return s;
  }
}
