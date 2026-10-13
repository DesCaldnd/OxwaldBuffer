import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import '../lan/peer_protocol.dart';
import 'ble_radio.dart';

/// Link-layer packet types (spec/bt.md §5).
abstract final class BlePacket {
  /// `0x01 ‖ bytes` — a piece of the session byte stream (≥ 1 byte).
  static const data = 0x01;

  /// `0x02 ‖ u16_be(n)` — the sender may send n more DATA packets.
  static const credit = 0x02;

  /// `0x03` — the sender closes the session (EOF).
  static const close = 0x03;
}

/// Largest GATT value accepted (ATT allows 512; some stacks report the MTU
/// itself).
const maxBlePacket = 517;

/// Data packets each side may send before the first credit (and the most
/// a receiver ever has outstanding).
const defaultBleWindow = 16;

/// The other side broke the link-layer rules (more data than credited,
/// unknown packet, oversize packet).
class BleLinkProtocolException implements Exception {
  const BleLinkProtocolException(this.message);
  final String message;
  @override
  String toString() => 'BleLinkProtocolException: $message';
}

/// The link dropped (disconnect, radio off) before the data was sent.
class BleLinkClosedException implements Exception {
  const BleLinkClosedException();
  @override
  String toString() => 'BleLinkClosedException';
}

/// [PeerCarrier] over a [BleLink]: the session byte stream is cut into
/// DATA packets of at most `maxPacket − 1` bytes; credit-based flow
/// control bounds what a receiver buffers ([window] packets) — GATT itself
/// gives no back-pressure to the application, and the reader of [input]
/// may pause (the session protocol does while the consumer is busy).
class BleCarrier implements PeerCarrier {
  BleCarrier(this.link, {this.window = defaultBleWindow})
    : _sendCredits = window,
      _recvAllowance = window {
    _input = StreamController<List<int>>(
      onPause: () {},
      onResume: _deliver,
      onCancel: () {
        _inputCancelled = true;
      },
    );
    _sub = link.packets.listen(
      _onPacket,
      onError: (Object e) => _fail(e),
      onDone: () => _fail(const BleLinkClosedException()),
    );
    unawaited(
      link.done.then(
        (_) => _fail(const BleLinkClosedException()),
        onError: (Object e) => _fail(e),
      ),
    );
  }

  final BleLink link;

  /// Receive window in packets (both sides use the same default).
  final int window;

  late final StreamController<List<int>> _input;
  late final StreamSubscription<Uint8List> _sub;
  bool _inputCancelled = false;

  // Receiving.
  final _received = ListQueue<Uint8List>();
  int _recvAllowance;
  int _consumed = 0;
  bool _eof = false;

  // Sending.
  final _outChunks = ListQueue<Uint8List>();
  int _outOffset = 0;
  int _outBytes = 0;
  int _sendCredits;
  int _grantPending = 0;
  bool _closePending = false;
  bool _pumping = false;
  bool _sending = false;
  Completer<void>? _wake;
  final _flushes = <Completer<void>>[];
  Object? _error;
  bool _destroyed = false;

  /// DATA packets sent / received (diagnostics, tests).
  int packetsSent = 0;
  int packetsReceived = 0;

  /// Most packets ever buffered here unread (tests: bounded by [window]).
  int maxBuffered = 0;

  @override
  Stream<List<int>> get input => _input.stream;

  bool get isClosed => _destroyed || _error != null;

  // ------------------------------------------------------------ receiving

  void _onPacket(Uint8List p) {
    if (isClosed) return;
    try {
      if (p.isEmpty || p.length > maxBlePacket) {
        throw const BleLinkProtocolException('bad packet size');
      }
      switch (p[0]) {
        case BlePacket.data:
          if (p.length < 2) throw const BleLinkProtocolException('empty data');
          if (_eof) throw const BleLinkProtocolException('data after close');
          if (_recvAllowance <= 0) {
            throw const BleLinkProtocolException('data beyond credit');
          }
          _recvAllowance--;
          packetsReceived++;
          _received.add(Uint8List.sublistView(p, 1));
          if (_received.length > maxBuffered) maxBuffered = _received.length;
          _deliver();
        case BlePacket.credit:
          if (p.length != 3) throw const BleLinkProtocolException('credit');
          final n = (p[1] << 8) | p[2];
          _sendCredits += n;
          if (n == 0 || _sendCredits > window) {
            throw const BleLinkProtocolException('credit beyond window');
          }
          _kick();
        case BlePacket.close:
          if (p.length != 1) throw const BleLinkProtocolException('close');
          _eof = true;
          _deliver();
        default:
          throw const BleLinkProtocolException('unknown packet type');
      }
    } on BleLinkProtocolException catch (e) {
      _fail(e);
      unawaited(link.close());
    }
  }

  void _deliver() {
    while (_received.isNotEmpty && !_input.isPaused && !_input.isClosed) {
      _input.add(_received.removeFirst());
      _consumed++;
    }
    if (_inputCancelled) {
      // Nobody reads: everything counts as consumed.
      _consumed += _received.length;
      _received.clear();
    }
    if (_consumed >= (window + 1) ~/ 2 ||
        (_consumed > 0 && _received.isEmpty && _recvAllowance == 0)) {
      _recvAllowance += _consumed;
      _grantPending += _consumed;
      _consumed = 0;
      _kick();
    }
    if (_eof && _received.isEmpty && !_input.isClosed) {
      unawaited(_input.close());
    }
  }

  // ------------------------------------------------------------ sending

  @override
  void add(List<int> bytes) {
    if (isClosed) return;
    if (bytes.isEmpty) return;
    _outChunks.add(bytes is Uint8List ? bytes : Uint8List.fromList(bytes));
    _outBytes += bytes.length;
    _kick();
  }

  @override
  Future<void> flush() {
    final e = _error;
    if (e != null) return Future.error(e);
    if (_destroyed) return Future.error(const BleLinkClosedException());
    if (_outBytes == 0 && !_sending) return Future.value();
    final c = Completer<void>();
    _flushes.add(c);
    return c.future;
  }

  void _kick() {
    final w = _wake;
    _wake = null;
    if (w != null && !w.isCompleted) w.complete();
    if (!_pumping && !isClosed) unawaited(_pump());
  }

  Uint8List _nextData(int max) {
    final n = _outBytes < max ? _outBytes : max;
    final out = Uint8List(n + 1)..[0] = BlePacket.data;
    var o = 1;
    while (o <= n) {
      final c = _outChunks.first;
      final k = (c.length - _outOffset) < (n + 1 - o)
          ? c.length - _outOffset
          : n + 1 - o;
      out.setRange(o, o + k, c, _outOffset);
      o += k;
      _outOffset += k;
      if (_outOffset == c.length) {
        _outChunks.removeFirst();
        _outOffset = 0;
      }
    }
    _outBytes -= n;
    return out;
  }

  Future<void> _pump() async {
    _pumping = true;
    try {
      while (!isClosed) {
        Uint8List? packet;
        if (_grantPending > 0) {
          final n = _grantPending > 0xffff ? 0xffff : _grantPending;
          _grantPending -= n;
          packet = Uint8List.fromList([BlePacket.credit, n >> 8, n & 0xff]);
        } else if (_outBytes > 0 && _sendCredits > 0) {
          final max = link.maxPacket - 1;
          if (max < 1) throw const BleLinkProtocolException('MTU too small');
          _sendCredits--;
          packetsSent++;
          packet = _nextData(max);
        } else if (_closePending) {
          _closePending = false;
          packet = Uint8List.fromList([BlePacket.close]);
        }
        if (packet == null) {
          if (_outBytes == 0) _resolveFlushes();
          final w = _wake = Completer<void>();
          await w.future;
          continue;
        }
        _sending = true;
        try {
          await link.send(packet);
        } finally {
          _sending = false;
        }
        if (_outBytes == 0 && _grantPending == 0) _resolveFlushes();
      }
    } catch (e) {
      _fail(e);
      unawaited(link.close());
    } finally {
      _pumping = false;
    }
  }

  void _resolveFlushes() {
    if (_sending) return;
    for (final c in _flushes) {
      if (!c.isCompleted) c.complete();
    }
    _flushes.clear();
  }

  void _fail(Object e) {
    if (_error != null || _destroyed) return;
    _error = e;
    for (final c in _flushes) {
      if (!c.isCompleted) c.completeError(e);
    }
    _flushes.clear();
    final w = _wake;
    _wake = null;
    if (w != null && !w.isCompleted) w.complete();
    unawaited(_sub.cancel());
    // The link dropped: a clean EOF for the reader after what already
    // arrived (the peer may disconnect right after its last packets while
    // our reader is paused). A protocol violation or a local destroy: an
    // error / EOF at once, buffered data dropped.
    if (!_input.isClosed) {
      if (e is BleLinkClosedException && !_destroying) {
        _eof = true;
        _deliver();
        return;
      }
      if (e is BleLinkProtocolException) _input.addError(e);
      _received.clear();
      unawaited(_input.close());
    }
  }

  bool _destroying = false;

  /// Sends CLOSE after the queued data (best effort) — the other side sees
  /// EOF without waiting for the radio to report the disconnect.
  void closeGracefully() {
    if (isClosed) return;
    _closePending = true;
    _kick();
  }

  @override
  void destroy() {
    if (_destroyed) return;
    if (_error == null && !_sending) {
      // Tell the peer (best effort, not awaited) before dropping the link.
      try {
        unawaited(
          link
              .send(Uint8List.fromList([BlePacket.close]))
              .then((_) {}, onError: (Object _) {}),
        );
      } catch (_) {
        // Link gone.
      }
    }
    _destroying = true;
    _fail(const BleLinkClosedException());
    if (!_input.isClosed) {
      // Already failed (link dropped) with data still buffered: drop it.
      _received.clear();
      unawaited(_input.close());
    }
    _destroyed = true;
    unawaited(link.close().then((_) {}, onError: (Object _) {}));
  }
}
