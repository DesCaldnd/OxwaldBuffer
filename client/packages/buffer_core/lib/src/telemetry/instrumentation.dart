/// Helpers that feed [Telemetry] from the client facade without touching
/// the engines (BufferClient wires them).
library;

import '../lan/peer_transport.dart';
import '../sync/models.dart';
import 'telemetry.dart';

/// Counts `lan_delivery{ok|failed}` around another [PeerClipSink]
/// (delivered to ≥ 1 nearby device → ok; 0 or an error → failed).
class CountingPeerClipSink implements PeerClipSink {
  CountingPeerClipSink(this.inner, this.telemetry);

  final PeerClipSink inner;
  final Telemetry telemetry;

  @override
  bool get isActive => inner.isActive;

  @override
  Future<int> deliver(PeerClip clip) async {
    try {
      final n = await inner.deliver(clip);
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
