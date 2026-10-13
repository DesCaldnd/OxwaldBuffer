/// Helpers that feed [Telemetry] from the client facade without touching
/// the engines (BufferClient wires them).
library;

import '../lan/lan_peers.dart';
import '../lan/peer_transport.dart';
import '../sync/models.dart';
import 'telemetry.dart';

/// Counts nearby deliveries around another [PeerClipSink], per carrier:
/// `lan_delivery` / `bt_delivery` {ok|failed} — ok: at least one nearby
/// device took the clip over that transport; failed: it was tried over it
/// and no device took it there (a LAN failure that fell back to Bluetooth
/// counts LAN failed + Bluetooth ok). Nobody reachable → nothing counted.
/// A plain sink (not [LanPeers]) counts `lan_delivery` by its result;
/// an error counts `lan_delivery` failed.
class CountingPeerClipSink implements PeerClipSink {
  CountingPeerClipSink(this.inner, this.telemetry);

  final PeerClipSink inner;
  final Telemetry telemetry;

  @override
  bool get isActive => inner.isActive;

  static const _counters = {'lan': 'lan_delivery', 'bt': 'bt_delivery'};

  @override
  Future<int> deliver(PeerClip clip) async {
    final peers = inner;
    try {
      if (peers is LanPeers) {
        final r = await peers.deliverDetailed(clip);
        for (final e in r.transports.entries) {
          final counter = _counters[e.key];
          if (counter == null) continue;
          telemetry.count(counter, reason: e.value ? 'ok' : 'failed');
        }
        return r.delivered;
      }
      final n = await peers.deliver(clip);
      telemetry.count('lan_delivery', reason: n >= 1 ? 'ok' : 'failed');
      return n;
    } catch (_) {
      telemetry.count('lan_delivery', reason: 'failed');
      rethrow;
    }
  }
}

/// Derives `connect_time` (start/resume until the event stream is online)
/// and `reconnect` (online again after a loss, not the first connect) from
/// connection status changes of one session.
class ConnectionTelemetry {
  ConnectionTelemetry(this.telemetry);

  final Telemetry telemetry;
  final _sw = Stopwatch();
  bool _wasOnline = false;
  ConnectionStatus _last = ConnectionStatus.idle;

  /// A (re)connection starts now: session start, app resume, network back.
  /// Ignored while online.
  void markStart() {
    if (_last == ConnectionStatus.online) return;
    _sw
      ..reset()
      ..start();
  }

  void onStatus(ConnectionStatus s) {
    final prev = _last;
    _last = s;
    if (s != ConnectionStatus.online || prev == ConnectionStatus.online) return;
    if (_sw.isRunning) {
      telemetry.observe('connect_time', _sw.elapsed);
      _sw
        ..stop()
        ..reset();
    }
    if (_wasOnline &&
        (prev == ConnectionStatus.reconnecting ||
            prev == ConnectionStatus.offline)) {
      telemetry.count('reconnect');
    }
    _wasOnline = true;
  }
}
