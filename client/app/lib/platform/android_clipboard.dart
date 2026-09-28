import 'package:flutter/services.dart';

/// Dart side of the `app.buffer/clipboard` channel (MainActivity.kt):
/// `ClipDescription.EXTRA_IS_SENSITIVE` (Android 13+), which super_clipboard
/// cannot set or read.
///
/// * `writeSensitive {text, html?}` — sets the primary clip with the
///   sensitive extra (keyboard suggestions and the clipboard preview
///   overlay hide it);
/// * `isSensitive` → bool: the primary clip carries the extra (a password
///   manager copied it);
/// * `clear` — `clearPrimaryClip()` (Android 9+; empty clip before);
/// * `clearOwnSecret` → bool: clears only if the primary clip is still the
///   last secret written by `writeSensitive` (no clipboard change seen
///   since); works without window focus (background clear timers).
class AndroidClipboard {
  AndroidClipboard([MethodChannel? channel])
      : _ch = channel ?? const MethodChannel('app.buffer/clipboard');

  final MethodChannel _ch;

  Future<void> writeSensitive(String text, {String? html}) =>
      _ch.invokeMethod<void>('writeSensitive', {'text': text, 'html': ?html});

  Future<bool> isSensitive() async =>
      await _ch.invokeMethod<bool>('isSensitive') ?? false;

  Future<void> clear() => _ch.invokeMethod<void>('clear');

  Future<bool> clearOwnSecret() async =>
      await _ch.invokeMethod<bool>('clearOwnSecret') ?? false;
}
