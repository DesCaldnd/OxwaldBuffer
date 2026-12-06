import 'dart:async';

import 'package:clipboard_watcher/clipboard_watcher.dart';

import 'platform_interfaces.dart';

/// clipboard_watcher-backed change stream (NSPasteboard.changeCount etc.).
class DesktopClipboardWatcher
    with ClipboardListener
    implements ClipboardWatcherService {
  DesktopClipboardWatcher({this.sequenceNumber});

  /// Windows fallback when the watcher misses a window message.
  final int Function()? sequenceNumber;
  final _ctl = StreamController<void>.broadcast();
  Timer? _poll;
  int? _lastSequence;
  var _started = false;

  @override
  Stream<void> get changes => _ctl.stream;

  @override
  void onClipboardChanged() {
    if (!_started) return;
    _lastSequence = sequenceNumber?.call();
    _ctl.add(null);
  }

  @override
  Future<void> start() async {
    if (_started) return;
    _started = true;
    final readSequence = sequenceNumber;
    if (readSequence != null) {
      _lastSequence = readSequence();
      _poll = Timer.periodic(const Duration(milliseconds: 150), (_) {
        final next = readSequence();
        if (next == 0 || next == _lastSequence) return;
        _lastSequence = next;
        _ctl.add(null);
      });
    }
    clipboardWatcher.addListener(this);
    try {
      await clipboardWatcher.start();
    } on Exception {
      if (readSequence == null) {
        clipboardWatcher.removeListener(this);
        _started = false;
        rethrow;
      }
    }
  }

  @override
  Future<void> stop() async {
    if (!_started) return;
    _started = false;
    _poll?.cancel();
    _poll = null;
    clipboardWatcher.removeListener(this);
    try {
      await clipboardWatcher.stop();
    } on Exception {
      if (sequenceNumber == null) rethrow;
    }
  }
}
