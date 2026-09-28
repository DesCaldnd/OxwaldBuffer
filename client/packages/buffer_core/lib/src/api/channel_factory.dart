import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:grpc/grpc.dart';

import '../crypto/bytes.dart';
import '../crypto/connect_link.dart';
import 'pinned_tls.dart';
import 'resettable_channel.dart';
import 'transport_meter.dart';

export 'pinned_tls.dart' show PinVerifier, PinnedChannelCredentials;
export 'resettable_channel.dart';
export 'transport_meter.dart' show TransportMeter;

/// Result of probing a server certificate (TOFU, S03).
class CertificateProbe {
  CertificateProbe({required this.sha256, required this.trustedByPlatform});

  final Uint8List sha256;

  /// True if the platform trust store accepts it for the host (CA mode).
  final bool trustedByPlatform;

  String get sha256Hex => hexEncode(sha256);
}

/// Creates gRPC channels to Buffer servers (CONTRACT.md §1).
class ChannelFactory {
  const ChannelFactory({
    this.insecure = false,
    this.connectTimeout = const Duration(seconds: 10),
  });

  /// Plain-text HTTP/2; ONLY for tests with in-process servers.
  final bool insecure;
  final Duration connectTimeout;

  static const maxMessageBytes = 4 * 1024 * 1024 + 1024;

  /// Opens a channel. With [pin] the leaf certificate must match it
  /// (checked by [MeteredTransportConnector] after the handshake);
  /// otherwise normal platform validation applies. [meter] counts the bytes
  /// written to its sockets (upload backpressure, see [TransportMeter]).
  ///
  /// No call gets a deadline by default: Upload/Download of a 4 GiB file
  /// may run for hours. Dead connections are found by [keepAlive]; stalled
  /// transfers by the files engine's idle checks.
  ClientChannel create(ServerAddress address,
      {PinVerifier? pin, TransportMeter? meter}) {
    final ChannelCredentials creds;
    if (insecure) {
      creds = const ChannelCredentials.insecure();
    } else if (pin != null) {
      creds = PinnedChannelCredentials(pin);
    } else {
      creds = const ChannelCredentials.secure();
    }
    final options = ChannelOptions(
      credentials: creds,
      connectTimeout: connectTimeout,
      idleTimeout: const Duration(minutes: 5),
      keepAlive: keepAlive,
    );
    if (meter != null || creds is PinnedChannelCredentials) {
      return MeteredClientChannel(address.host,
          port: address.port, options: options, meter: meter);
    }
    return ClientChannel(address.host, port: address.port, options: options);
  }

  /// HTTP/2 keepalive while calls (the event stream) are active: a dead
  /// connection is detected within ~25 s instead of waiting for the
  /// 3×heartbeat watchdog (60 s). The server permits pings every ≥ 10 s.
  static const keepAlive = ClientKeepAliveOptions(
    pingInterval: Duration(seconds: 15),
    timeout: Duration(seconds: 10),
  );

  /// Like [create], but the connection can be recreated with
  /// [ResettableChannel.reset] (app resume, network change).
  /// Its connections share one [ResettableChannel.meter].
  ResettableChannel createResettable(ServerAddress address, {PinVerifier? pin}) {
    final meter = TransportMeter();
    return ResettableChannel(() => create(address, pin: pin, meter: meter),
        meter: meter);
  }

  /// Fetches the server's leaf certificate for display / TOFU pinning.
  Future<CertificateProbe> probe(ServerAddress address) async {
    var trusted = true;
    X509Certificate? seen;
    final socket = await SecureSocket.connect(
      address.host,
      address.port,
      timeout: connectTimeout,
      supportedProtocols: const ['h2'],
      onBadCertificate: (c) {
        trusted = false;
        seen = c;
        return true;
      },
    );
    try {
      final cert = socket.peerCertificate ?? seen;
      if (cert == null) {
        throw const TlsException('server presented no certificate');
      }
      return CertificateProbe(
          sha256: sha256Sync(cert.der), trustedByPlatform: trusted);
    } finally {
      socket.destroy();
    }
  }
}
