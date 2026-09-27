import 'dart:async';
import 'dart:typed_data';

import 'package:buffer_core/buffer_core.dart' show ClipPayload;

/// System clipboard (text + images).
abstract interface class ClipboardService {
  /// Reads the clipboard; with both formats present, [preferImage] decides.
  Future<ClipPayload?> read({bool preferImage = true});
  Future<void> write(ClipPayload payload);

  /// True if the current content is marked concealed/transient by a
  /// password manager (org.nspasteboard.ConcealedType etc.).
  Future<bool> isConcealed();
}

/// Notifies about system clipboard changes (desktop).
abstract interface class ClipboardWatcherService {
  Stream<void> get changes;
  Future<void> start();
  Future<void> stop();
}

enum HotkeyAction { push, pull, showWindow }

/// A keyboard shortcut in a platform-neutral form.
class HotkeyBinding {
  const HotkeyBinding({
    required this.key,
    this.shift = false,
    this.meta = false,
    this.control = false,
    this.alt = false,
  });

  /// Single uppercase letter/digit, e.g. "C".
  final String key;
  final bool shift, meta, control, alt;

  /// `⇧⌘C` on macOS, `Ctrl+Shift+C` elsewhere.
  String label({required bool mac}) {
    if (mac) {
      return '${control ? '⌃' : ''}${alt ? '⌥' : ''}${shift ? '⇧' : ''}${meta ? '⌘' : ''}$key';
    }
    return [
      if (control || meta) 'Ctrl',
      if (alt) 'Alt',
      if (shift) 'Shift',
      key,
    ].join('+');
  }

  Map<String, Object> toJson() =>
      {'key': key, 'shift': shift, 'meta': meta, 'control': control, 'alt': alt};

  factory HotkeyBinding.fromJson(Map<String, dynamic> j) => HotkeyBinding(
        key: j['key'] as String,
        shift: j['shift'] as bool? ?? false,
        meta: j['meta'] as bool? ?? false,
        control: j['control'] as bool? ?? false,
        alt: j['alt'] as bool? ?? false,
      );

  @override
  bool operator ==(Object other) =>
      other is HotkeyBinding &&
      other.key == key &&
      other.shift == shift &&
      other.meta == meta &&
      other.control == control &&
      other.alt == alt;

  @override
  int get hashCode => Object.hash(key, shift, meta, control, alt);
}

/// Global hotkeys (desktop).
abstract interface class HotkeyService {
  Future<void> registerAll(
      Map<HotkeyAction, HotkeyBinding> bindings, void Function(HotkeyAction) onPressed);
  Future<void> unregisterAll();
}

/// What the tray menu shows (S14).
class TrayModel {
  const TrayModel({
    required this.namespaceLabel,
    required this.statusText,
    required this.preview,
    required this.namespaces,
    required this.activeNamespaceId,
    required this.autoSend,
    required this.autoReceive,
    required this.paused,
    required this.strings,
    this.error = false,
  });
  final String namespaceLabel;
  final String statusText;
  final String preview;
  final List<(String id, String label)> namespaces;
  final String? activeNamespaceId;
  final bool autoSend, autoReceive, paused, error;
  final TrayStrings strings;
}

class TrayStrings {
  const TrayStrings({
    required this.push,
    required this.pull,
    required this.namespace,
    required this.autoSend,
    required this.autoReceive,
    required this.pause15,
    required this.open,
    required this.quit,
    required this.pushHotkey,
    required this.pullHotkey,
    this.openHotkey = '',
  });
  final String push, pull, namespace, autoSend, autoReceive, pause15, open, quit;
  final String pushHotkey, pullHotkey, openHotkey;
}

sealed class TrayCommand {
  const TrayCommand();
}

class TrayPush extends TrayCommand {
  const TrayPush();
}

class TrayPull extends TrayCommand {
  const TrayPull();
}

class TraySwitchNamespace extends TrayCommand {
  const TraySwitchNamespace(this.id);
  final String id;
}

class TrayToggleAutoSend extends TrayCommand {
  const TrayToggleAutoSend();
}

class TrayToggleAutoReceive extends TrayCommand {
  const TrayToggleAutoReceive();
}

class TrayPause extends TrayCommand {
  const TrayPause();
}

class TrayOpen extends TrayCommand {
  const TrayOpen();
}

class TrayQuit extends TrayCommand {
  const TrayQuit();
}

abstract interface class TrayService {
  Future<void> init();
  Future<void> update(TrayModel model);
  Stream<TrayCommand> get commands;
}

abstract interface class WindowService {
  Future<void> init();
  Future<void> show();
  Future<void> hide();
  Future<bool> isVisible();
  Future<void> setMinimizeToTray(bool enabled);
  Future<void> quit();
}

abstract interface class NotificationService {
  Future<void> init();
  Future<void> show({required String title, required String body});
}

abstract interface class AutostartService {
  Future<void> setEnabled(bool enabled);
}

/// Saves an image clip to disk; returns the path.
abstract interface class FileSaver {
  Future<String?> saveImage(Uint8List bytes, String mime);
}
