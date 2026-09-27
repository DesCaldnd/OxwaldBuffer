import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:hotkey_manager/hotkey_manager.dart';

import 'platform_interfaces.dart';

/// Global hotkeys via hotkey_manager.
class DesktopHotkeys implements HotkeyService {
  static LogicalKeyboardKey? _key(String k) {
    final c = k.toUpperCase();
    if (c.length != 1) return null;
    final code = c.codeUnitAt(0);
    if (code >= 0x41 && code <= 0x5A) {
      return LogicalKeyboardKey(LogicalKeyboardKey.keyA.keyId + code - 0x41);
    }
    if (code >= 0x30 && code <= 0x39) {
      return LogicalKeyboardKey(LogicalKeyboardKey.digit0.keyId + code - 0x30);
    }
    return null;
  }

  @override
  Future<void> registerAll(Map<HotkeyAction, HotkeyBinding> bindings,
      void Function(HotkeyAction) onPressed) async {
    await unregisterAll();
    for (final e in bindings.entries) {
      final key = _key(e.value.key);
      if (key == null) continue;
      final b = e.value;
      try {
        await hotKeyManager.register(
          HotKey(key: key, modifiers: [
            if (b.shift) HotKeyModifier.shift,
            if (b.meta) HotKeyModifier.meta,
            if (b.control) HotKeyModifier.control,
            if (b.alt) HotKeyModifier.alt,
          ]),
          keyDownHandler: (_) => onPressed(e.key),
        );
      } on Object catch (err) {
        // Taken by another app / not grabbable (e.g. Wayland): skip it.
        debugPrint('hotkey ${e.key.name} not registered: $err');
      }
    }
  }

  @override
  Future<void> unregisterAll() => hotKeyManager.unregisterAll();
}
