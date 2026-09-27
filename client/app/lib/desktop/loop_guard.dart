import 'dart:typed_data';

import 'package:buffer_core/buffer_core.dart' show constantTimeEquals, sha256;

/// Loop protection between the clipboard watcher and auto-receive
/// (README §8.3): remembers the SHA-256 of the last content we wrote to or
/// sent from the system clipboard, and ignores clipboard changes within
/// [ignoreWindow] after our own write.
class LoopGuard {
  LoopGuard({this.ignoreWindow = const Duration(milliseconds: 300)});

  final Duration ignoreWindow;
  Uint8List? _lastHash;
  DateTime? _lastWrite;

  static Future<Uint8List> hashOf(Uint8List bytes) => sha256(bytes);

  /// Content that is now in the clipboard / the shared buffer.
  void remember(Uint8List hash) => _lastHash = hash;

  /// We are about to write [hash] into the system clipboard at [now].
  void markWritten(Uint8List hash, DateTime now) {
    _lastHash = hash;
    _lastWrite = now;
  }

  /// A clipboard change at [now] is (probably) the echo of our own write.
  bool inIgnoreWindow(DateTime now) {
    final w = _lastWrite;
    if (w == null) return false;
    final d = now.difference(w);
    return !d.isNegative && d < ignoreWindow;
  }

  /// [hash] equals the last written/sent content.
  bool isKnown(Uint8List hash) {
    final h = _lastHash;
    return h != null && constantTimeEquals(h, hash);
  }

  void reset() {
    _lastHash = null;
    _lastWrite = null;
  }
}
