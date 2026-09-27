import 'dart:async';

import 'package:clipboard_watcher/clipboard_watcher.dart';

import 'platform_interfaces.dart';

/// clipboard_watcher-backed change stream (NSPasteboard.changeCount etc.).
class DesktopClipboardWatcher with ClipboardListener implements ClipboardWatcherService {
  final _ctl = StreamController<void>.broadcast();
  var _started = false;

  @override
  Stream<void> get changes => _ctl.stream;

  @override
  void onClipboardChanged() => _ctl.add(null);

  @override
  Future<void> start() async {
    if (_started) return;
    _started = true;
    clipboardWatcher.addListener(this);
    await clipboardWatcher.start();
  }

  @override
  Future<void> stop() async {
    if (!_started) return;
    _started = false;
    clipboardWatcher.removeListener(this);
    await clipboardWatcher.stop();
  }
}
