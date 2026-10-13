import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:buffer_core/src/lan/lan_discovery.dart';
import 'package:buffer_core/src/lan/lan_transport.dart';

final _rnd = Random.secure();

/// TCP listeners claiming the UDP port numbers handed out by
/// [freeUdpPort]; held while this test isolate lives.
final _claims = <ServerSocket>[];

/// A loopback UDP port nobody else uses, for the fixed discovery port of
/// one [LanTransport] (kept across stop / start).
///
/// Not "bind port 0, close, bind it again later", which fails under load
/// (`dart test -j N`, several runs at once):
/// - `RawDatagramSocket.close()` is asynchronous — the descriptor is
///   closed later by the IO thread, so binding the port again right away
///   often fails with `Address already in use`, which
///   [LanTransport.start] swallows (no discovery: the peers never see each
///   other);
/// - between the close and the re-bind, any other process or isolate
///   asking for an ephemeral port can be handed the very same one.
///
/// So the number comes from a range the OS never hands out as ephemeral
/// (Linux 32768+, macOS / Windows 49152+) and is claimed by a TCP listener
/// on the same number, held while the isolate lives (a later
/// stop / start of the transport may still re-bind it): a second claimer
/// — in any process — fails that bind and picks another number. A UDP
/// probe (closed and awaited) checks nothing outside these tests uses it.
Future<int> freeUdpPort() async {
  final lo = InternetAddress.loopbackIPv4;
  for (var i = 0; i < 1000; i++) {
    final p = 20000 + _rnd.nextInt(10000);
    final ServerSocket claim;
    try {
      claim = await ServerSocket.bind(lo, p);
    } on SocketException {
      continue; // Claimed by another test (or in use).
    }
    try {
      final probe = await RawDatagramSocket.bind(lo, p, reuseAddress: false);
      final closed = Completer<void>();
      probe.listen((_) {}, onDone: closed.complete, onError: (Object _) {});
      probe.close();
      await closed.future;
    } on SocketException {
      await claim.close();
      continue;
    }
    _claims.add(claim);
    return p;
  }
  throw StateError('no free loopback UDP port');
}

/// Loopback LAN options: discovery on [port], beacons only to [peers]
/// (instead of broadcast), short intervals and timeouts.
LanOptions loopbackLan(int port, List<int> peers) => LanOptions(
  discoveryPort: port,
  bindAddress: InternetAddress.loopbackIPv4,
  beaconTargets: [
    for (final p in peers) LanEndpoint(InternetAddress.loopbackIPv4, p),
  ],
  beaconInterval: const Duration(milliseconds: 200),
  peerTimeout: const Duration(seconds: 3),
  connectTimeout: const Duration(seconds: 2),
  handshakeTimeout: const Duration(seconds: 2),
  transferTimeout: const Duration(seconds: 5),
);
