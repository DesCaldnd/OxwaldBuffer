import 'dart:io';

import 'package:buffer_core/src/lan/lan_discovery.dart';
import 'package:buffer_core/src/lan/lan_transport.dart';

/// A UDP port that was free a moment ago (loopback).
Future<int> freeUdpPort() async {
  final s = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
  final p = s.port;
  s.close();
  return p;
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
