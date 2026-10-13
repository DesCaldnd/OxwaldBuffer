import 'dart:async';
import 'dart:io';

import 'package:fixnum/fixnum.dart';

import '../gen/buffer/v1/lan.pb.dart';
import 'lan_crypto.dart';
import 'net_interfaces.dart';

/// UDP address + port.
class LanEndpoint {
  const LanEndpoint(this.address, this.port);
  final InternetAddress address;
  final int port;

  @override
  bool operator ==(Object other) =>
      other is LanEndpoint && other.address == address && other.port == port;
  @override
  int get hashCode => Object.hash(address, port);
  @override
  String toString() => '${address.address}:$port';
}

/// A member device seen on the network: its beacon decrypted with the
/// namespace beacon key (membership; the device identity itself is proven
/// only by the TCP handshake).
class LanSighting {
  const LanSighting(
    this.deviceId,
    this.address,
    this.tcpPort,
    this.at, [
    this.udpPort = 0,
  ]);
  final String deviceId;
  final InternetAddress address;
  final int tcpPort;
  final DateTime at;

  /// UDP port the beacon came from (the peer's discovery socket; 0 =
  /// unknown).
  final int udpPort;
}

/// Finds namespace members on the local network.
abstract interface class LanDiscovery {
  Stream<LanSighting> get sightings;
  bool get isRunning;

  /// Starts announcing [deviceId] with its TCP receiver on [tcpPort].
  Future<void> start({
    required LanKeys keys,
    required String deviceId,
    required int tcpPort,
  });
  Future<void> stop();

  /// Sends a beacon right away (e.g. after a network change).
  void announce();
}

/// Default discovery targets: limited broadcast plus the directed
/// broadcast of every usable IPv4 interface, computed from its real
/// netmask (`getifaddrs`; /24 where the netmask is unknown, e.g. Windows).
/// Loopback, link-local, point-to-point and VPN / tunnel interfaces are
/// skipped ([isBroadcastCandidate]).
Future<List<LanEndpoint>> broadcastTargets(int port) async {
  final out = <LanEndpoint>{
    LanEndpoint(InternetAddress('255.255.255.255'), port),
  };
  try {
    for (final b in directedBroadcasts(await listIpv4Interfaces())) {
      out.add(LanEndpoint(InternetAddress(b.join('.')), port));
    }
  } catch (_) {
    // Interface listing unsupported: limited broadcast only.
  }
  return out.toList();
}

/// Encrypted UDP beacons (spec/lan.md §2): every [interval] to the
/// broadcast [targets] (default [broadcastTargets]) and as a unicast reply
/// to a member's beacon, so a device that just came up is found at once.
class UdpLanDiscovery implements LanDiscovery {
  UdpLanDiscovery({
    this.port = defaultPort,
    InternetAddress? bindAddress,
    this.targets,
    this.interval = const Duration(seconds: 5),
    this.maxAge = const Duration(minutes: 2),
    this.unicastTargets,
    DateTime Function()? clock,
  }) : bindAddress = bindAddress ?? InternetAddress.anyIPv4,
       _clock = clock ?? DateTime.now;

  /// Default discovery port.
  static const defaultPort = 47390;

  final int port;
  final InternetAddress bindAddress;

  /// Explicit beacon destinations (tests: loopback); null = broadcast.
  final List<LanEndpoint>? targets;
  final Duration interval;

  /// Beacons whose `sent_at` differs from local time by more than this are
  /// ignored (limits replays of captured beacons).
  final Duration maxAge;

  /// Remembered endpoints of authenticated peers ([LanAddressBook]),
  /// beaconed unicast every interval in addition to [targets]: works where
  /// broadcast is dropped (VPN, some hotspots) but the subnet is routed.
  final List<LanEndpoint> Function()? unicastTargets;
  final DateTime Function() _clock;

  final _ctl = StreamController<LanSighting>.broadcast();
  RawDatagramSocket? _socket;
  Timer? _timer;
  LanKeys? _keys;
  String? _deviceId;
  int _tcpPort = 0;
  List<LanEndpoint> _targets = const [];
  final _lastReply = <String, DateTime>{};

  @override
  Stream<LanSighting> get sightings => _ctl.stream;
  @override
  bool get isRunning => _socket != null;

  /// Bound UDP port (differs from [port] when it is 0).
  int? get boundPort => _socket?.port;

  @override
  Future<void> start({
    required LanKeys keys,
    required String deviceId,
    required int tcpPort,
  }) async {
    if (_socket != null) return;
    _keys = keys;
    _deviceId = deviceId;
    _tcpPort = tcpPort;
    final s = await RawDatagramSocket.bind(
      bindAddress,
      port,
      reuseAddress: true,
      reusePort: !Platform.isWindows && !Platform.isAndroid,
    );
    s.broadcastEnabled = true;
    s.listen((ev) {
      if (ev == RawSocketEvent.read) _drain(s);
    }, onError: (Object _) {});
    _socket = s;
    _targets = targets ?? await broadcastTargets(port);
    _timer = Timer.periodic(interval, (_) => announce());
    announce();
  }

  void _drain(RawDatagramSocket s) {
    Datagram? d;
    while ((d = s.receive()) != null) {
      unawaited(_onDatagram(d!));
    }
  }

  Future<void> _onDatagram(Datagram d) async {
    final keys = _keys;
    if (keys == null || d.data.length > maxBeaconBytes) return;
    final b = await openBeacon(keys, d.data);
    if (b == null || b.deviceId == _deviceId) return;
    final now = _clock();
    final sent = DateTime.fromMillisecondsSinceEpoch(b.sentAtMs.toInt());
    if (now.difference(sent).abs() > maxAge) return;
    if (_ctl.isClosed) return;
    _ctl.add(LanSighting(b.deviceId, d.address, b.tcpPort, now, d.port));
    if (!b.reply) {
      final last = _lastReply[b.deviceId];
      if (last == null || now.difference(last) > const Duration(seconds: 2)) {
        _lastReply[b.deviceId] = now;
        if (_lastReply.length > 256) _lastReply.clear();
        unawaited(_send([LanEndpoint(d.address, d.port)], reply: true));
      }
    }
  }

  Future<void> _send(List<LanEndpoint> to, {bool reply = false}) async {
    final s = _socket;
    final keys = _keys;
    if (s == null || keys == null) return;
    final packet = await sealBeacon(
      keys,
      LanBeacon(
        deviceId: _deviceId,
        tcpPort: _tcpPort,
        sentAtMs: Int64(_clock().millisecondsSinceEpoch),
        reply: reply,
      ),
    );
    for (final t in to) {
      try {
        s.send(packet, t.address, t.port);
      } catch (_) {
        // Unreachable network / no route: try again next interval.
      }
    }
  }

  int _announces = 0;

  @override
  void announce() {
    if (_socket == null) return;
    // Interfaces come and go (Wi-Fi switch): re-list them now and then.
    if (targets == null && ++_announces % 12 == 0) {
      unawaited(
        broadcastTargets(port).then((t) {
          if (_socket != null) _targets = t;
        }),
      );
    }
    final extra = <LanEndpoint>[];
    try {
      final known = _targets.toSet();
      for (final e in unicastTargets?.call() ?? const <LanEndpoint>[]) {
        if (known.add(e)) extra.add(e);
      }
    } catch (_) {
      // Address book unavailable: broadcast only.
    }
    unawaited(_send([..._targets, ...extra]));
  }

  @override
  Future<void> stop() async {
    _timer?.cancel();
    _timer = null;
    _socket?.close();
    _socket = null;
    _keys = null;
    _lastReply.clear();
  }
}
