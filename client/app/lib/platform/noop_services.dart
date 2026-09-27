import 'dart:async';
import 'dart:typed_data';

import 'package:buffer_core/buffer_core.dart' show ClipPayload;

import 'platform_interfaces.dart';

/// No-op implementations for mobile / tests / unsupported platforms.
class NoopClipboardWatcher implements ClipboardWatcherService {
  @override
  Stream<void> get changes => const Stream.empty();
  @override
  Future<void> start() async {}
  @override
  Future<void> stop() async {}
}

class NoopHotkeys implements HotkeyService {
  @override
  Future<void> registerAll(Map<HotkeyAction, HotkeyBinding> b, void Function(HotkeyAction) f) async {}
  @override
  Future<void> unregisterAll() async {}
}

class NoopTray implements TrayService {
  @override
  Future<void> init() async {}
  @override
  Future<void> update(TrayModel model) async {}
  @override
  Stream<TrayCommand> get commands => const Stream.empty();
}

class NoopWindow implements WindowService {
  @override
  Future<void> init() async {}
  @override
  Future<void> show() async {}
  @override
  Future<void> hide() async {}
  @override
  Future<bool> isVisible() async => true;
  @override
  Future<void> setMinimizeToTray(bool enabled) async {}
  @override
  Future<void> quit() async {}
}

class NoopNotifications implements NotificationService {
  @override
  Future<void> init() async {}
  @override
  Future<void> show({required String title, required String body}) async {}
}

class NoopAutostart implements AutostartService {
  @override
  Future<void> setEnabled(bool enabled) async {}
}

class NoopFileSaver implements FileSaver {
  @override
  Future<String?> saveImage(Uint8List bytes, String mime) async => null;
}

/// In-memory clipboard (tests, fallback).
class MemoryClipboard implements ClipboardService {
  ClipPayload? content;
  bool concealed = false;
  @override
  Future<ClipPayload?> read({bool preferImage = true}) async => content;
  @override
  Future<void> write(ClipPayload payload) async => content = payload;
  @override
  Future<bool> isConcealed() async => concealed;
}
