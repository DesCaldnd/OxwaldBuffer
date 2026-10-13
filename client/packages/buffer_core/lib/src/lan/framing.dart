import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

/// `u32_be(len) ‖ body` (spec/lan.md §4).
Uint8List encodeFrame(List<int> body) {
  final out = Uint8List(4 + body.length);
  ByteData.sublistView(out).setUint32(0, body.length);
  out.setRange(4, out.length, body);
  return out;
}

/// The length prefix announces more than allowed for the current frame.
class FrameTooLargeException implements Exception {
  const FrameTooLargeException(this.length, this.max);
  final int length;
  final int max;
  @override
  String toString() => 'FrameTooLargeException($length > $max)';
}

/// The stream ended (cleanly or not) before a whole frame arrived.
class FrameEofException implements Exception {
  const FrameEofException();
  @override
  String toString() => 'FrameEofException';
}

/// Reads length-prefixed frames from a byte stream (a socket).
///
/// DoS-safe: each [next] call states the largest frame it accepts; a larger
/// length prefix fails before its body is buffered, and the source is
/// paused while more than one maximal frame is buffered.
class FrameReader {
  FrameReader(Stream<List<int>> source) {
    _sub = source.listen(
      _onData,
      onError: (Object e) {
        _error ??= e;
        _wake();
      },
      onDone: () {
        _done = true;
        _wake();
      },
      cancelOnError: true,
    );
  }

  late final StreamSubscription<List<int>> _sub;
  final _chunks = ListQueue<Uint8List>();
  int _buffered = 0;
  int _limit = 4096;
  Object? _error;
  bool _done = false;
  Completer<void>? _waiter;

  void _onData(List<int> d) {
    if (d.isEmpty) return;
    _chunks.add(d is Uint8List ? d : Uint8List.fromList(d));
    _buffered += d.length;
    if (_buffered > _limit + 4 && !_sub.isPaused) _sub.pause();
    _wake();
  }

  void _wake() {
    final w = _waiter;
    _waiter = null;
    if (w != null && !w.isCompleted) w.complete();
  }

  Future<void> _need(int n, DateTime? deadline) async {
    while (_buffered < n) {
      final e = _error;
      if (e != null) throw e;
      if (_done) throw const FrameEofException();
      if (_sub.isPaused) _sub.resume();
      final w = _waiter = Completer<void>();
      if (deadline == null) {
        await w.future;
      } else {
        final left = deadline.difference(DateTime.now());
        if (left <= Duration.zero) {
          throw TimeoutException('frame not received in time');
        }
        await w.future.timeout(
          left,
          onTimeout: () =>
              throw TimeoutException('frame not received in time', left),
        );
      }
    }
  }

  Uint8List _take(int n) {
    final out = Uint8List(n);
    var o = 0;
    while (o < n) {
      final c = _chunks.removeFirst();
      final k = c.length <= n - o ? c.length : n - o;
      out.setRange(o, o + k, c);
      o += k;
      if (k < c.length) _chunks.addFirst(Uint8List.sublistView(c, k));
    }
    _buffered -= n;
    return out;
  }

  /// Next frame body (at most [maxBytes]); throws [FrameTooLargeException],
  /// [FrameEofException] or [TimeoutException] after [timeout].
  Future<Uint8List> next({required int maxBytes, Duration? timeout}) async {
    _limit = maxBytes;
    final deadline = timeout == null ? null : DateTime.now().add(timeout);
    await _need(4, deadline);
    final head = _take(4);
    final len = ByteData.sublistView(head).getUint32(0);
    if (len > maxBytes) throw FrameTooLargeException(len, maxBytes);
    await _need(len, deadline);
    final body = _take(len);
    if (_sub.isPaused && _buffered <= _limit + 4) _sub.resume();
    return body;
  }

  Future<void> cancel() => _sub.cancel();
}
