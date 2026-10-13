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
///   since); works without window focus (background clear timers);
/// * `readText` → {focused, text?, html?}: the primary clip as text
///   ([AndroidClipText]) — the fallback when super_clipboard cannot read
///   it (styled `Spanned` text from Telegram etc., HTML-only clips).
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

  Future<AndroidClipText> readText() async {
    final m = await _ch.invokeMapMethod<String, Object?>('readText') ?? {};
    return AndroidClipText(
        text: m['text'] as String?,
        html: m['html'] as String?,
        focused: m['focused'] as bool? ?? true);
  }
}

/// The primary clip read natively (`ClipData.Item.coerceToText`).
class AndroidClipText {
  const AndroidClipText({this.text, this.html, this.focused = true});

  final String? text, html;

  /// False: Android 10+ hid the clipboard (the window has no input focus —
  /// split screen, an overlay, right after switching apps); [text] and
  /// [html] are null then even if the clipboard is not empty.
  final bool focused;
}
