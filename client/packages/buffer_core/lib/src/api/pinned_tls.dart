import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/dart.dart' show DartSha256;
import 'package:grpc/grpc.dart';

import '../crypto/bytes.dart';

Uint8List sha256Sync(List<int> data) =>
    Uint8List.fromList(const DartSha256().hashSync(data).bytes);

/// Records the last certificate that failed pin verification, so the UI can
/// show "Сертификат сервера изменился".
class PinVerifier {
  PinVerifier(String expectedSha256Hex)
      : expected = expectedSha256Hex.toLowerCase();

  final String expected;
  String? mismatchSha256Hex;

  bool get mismatchSeen => mismatchSha256Hex != null;

  bool verify(X509Certificate cert) {
    final actual = hexEncode(sha256Sync(cert.der));
    if (actual == expected) return true;
    mismatchSha256Hex = actual;
    return false;
  }
}

/// TLS credentials of a pinned channel: a self-signed or CA-issued leaf is
/// accepted only if the SHA-256 of its DER matches the pin. Hostname and CA
/// are ignored.
///
/// The pin is checked by [secure] against the LEAF certificate (the one the
/// server proved possession of in the handshake), after the handshake.
/// `onBadCertificate` cannot be used for this: Dart calls it once with the
/// certificate where chain validation failed (the top of the presented
/// chain), so a chain `[attacker leaf, pinned cert]` would pass. Only
/// connectors that call [secure] (`MeteredTransportConnector`, used by
/// every pinned channel of `ChannelFactory`) can use these credentials;
/// grpc's default connector rejects every certificate with them.
class PinnedChannelCredentials extends ChannelCredentials {
  PinnedChannelCredentials(this.verifier)
      : super.secure(onBadCertificate: _reject);

  final PinVerifier verifier;

  static bool _reject(X509Certificate _, String _) => false;

  @override
  SecurityContext get securityContext =>
      SecurityContext(withTrustedRoots: false)
        ..setAlpnProtocols(supportedAlpnProtocols, false);

  /// TLS handshake over [socket], then the leaf pin check. On any failure
  /// the socket is destroyed; a pin mismatch is recorded in [verifier].
  Future<SecureSocket> secure(Socket socket, String host) async {
    final SecureSocket s;
    try {
      s = await SecureSocket.secure(socket,
          host: host,
          context: securityContext,
          // Chain/hostname are irrelevant for a pin; the leaf is checked
          // below once the handshake has proven possession of its key.
          onBadCertificate: (_) => true);
    } catch (_) {
      socket.destroy();
      rethrow;
    }
    final leaf = s.peerCertificate;
    if (leaf == null || !verifier.verify(leaf)) {
      s.destroy();
      throw const HandshakeException(
          'server certificate does not match the pin');
    }
    return s;
  }
}
