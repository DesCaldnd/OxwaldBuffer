import 'dart:async';
import 'dart:typed_data';

import 'package:buffer_core/buffer_core.dart' show ClipPayload;
import 'package:super_clipboard/super_clipboard.dart';

import 'android_clipboard.dart';
import 'platform_interfaces.dart';

/// One read of the system clipboard, format by format. Each method may
/// throw on its own; [SuperClipboardService] reads them independently so
/// one broken format does not hide the others.
abstract interface class ClipboardFormatsRead {
  /// Carries a password-manager marker (README §8.5).
  Future<bool> concealed();
  Future<Uint8List?> png();
  Future<Uint8List?> jpeg();
  Future<String?> plainText();
  Future<String?> html();
}

/// Clipboard via super_clipboard (text, HTML + plain fallback, PNG/JPEG
/// images).
///
/// Secret clips (contract v1.2) are written with the platform's
/// "sensitive" markers as custom formats ([sensitiveMarkers]). Android has
/// no such format: [android] (the `app.buffer/clipboard` channel) writes
/// text with `ClipDescription.EXTRA_IS_SENSITIVE` and reports that flag on
/// reads. Linux: super_clipboard cannot write raw MIME types, so secret
/// clips are written without the KDE hint there.
///
/// Android reads: super_clipboard fails on styled clip text (a `Spanned`
/// CharSequence — Telegram and other messengers copy that), so when its
/// plain-text read throws or finds nothing, [android] `readText`
/// (`coerceToText`) is asked; HTML-only clips give their text via
/// [ClipboardHtml]. Android 10+ hides the clipboard from a window without
/// input focus: [snapshot] then retries once after [focusRetry] and
/// throws [ClipboardReadException] rather than reporting it empty.
class SuperClipboardService implements ClipboardService, OwnSecretClipboard {
  SuperClipboardService(
      {this.android,
      this.platform = ClipboardMarkerPlatform.other,
      Future<ClipboardFormatsRead?> Function()? reader,
      Future<void> Function(Duration)? delay,
      this.focusRetry = const Duration(milliseconds: 300)})
      : _reader = reader ?? _systemRead,
        _delay = delay ?? Future<void>.delayed;

  /// Android sensitive-clipboard channel (null elsewhere).
  final AndroidClipboard? android;

  /// Which markers [write] adds to secret clips.
  final ClipboardMarkerPlatform platform;

  /// Wait before the second read when Android reported no window focus.
  final Duration focusRetry;

  final Future<ClipboardFormatsRead?> Function() _reader;
  final Future<void> Function(Duration) _delay;

  SystemClipboard? get _cb => SystemClipboard.instance;

  static Future<ClipboardFormatsRead?> _systemRead() async {
    final cb = SystemClipboard.instance;
    if (cb == null) return null;
    return _SuperClipboardRead(await cb.read());
  }

  @override
  Future<ClipPayload?> read({bool preferImage = true}) async {
    // No focus retry, unreadable = null: ClipboardWiper then falls back to
    // clearOwnSecret (Android background timers).
    final r = await _readOnce(preferImage, false);
    return r.error == null ? r.snapshot.payload : null;
  }

  @override
  Future<ClipboardSnapshot> snapshot(
      {bool preferImage = true, bool skipConcealed = false}) async {
    var r = await _readOnce(preferImage, skipConcealed);
    if (r.unfocused) {
      await _delay(focusRetry);
      r = await _readOnce(preferImage, skipConcealed);
    }
    final e = r.error;
    if (e != null) {
      throw e is ClipboardReadException
          ? e
          : ClipboardReadException('clipboard read failed', e);
    }
    return r.snapshot;
  }

  /// One read: the snapshot, or the [_Read.error] that made it unreliable.
  Future<_Read> _readOnce(bool preferImage, bool skipConcealed) async {
    final errors = <Object>[];
    // Failures of the text formats: moot once Android read the clip.
    final textErrors = <Object>[];
    Future<T?> attempt<T>(Future<T?> Function() f, List<Object> into) async {
      try {
        return await f();
      } on Object catch (e) {
        into.add(e);
        return null;
      }
    }

    final r = await attempt(_reader, errors);
    var concealed = r != null && (await attempt(r.concealed, []) ?? false);
    final a = android;
    if (!concealed && a != null) {
      concealed = await attempt(a.isSensitive, []) ?? false;
    }
    if (concealed && skipConcealed) {
      return const _Read(ClipboardSnapshot(null, concealed: true));
    }

    Future<ClipPayload?> image() async {
      if (r == null) return null;
      final png = await attempt(r.png, errors);
      if (png != null) return ClipPayload.image(png);
      final jpg = await attempt(r.jpeg, errors);
      if (jpg != null) return ClipPayload.image(jpg, mime: 'image/jpeg');
      return null;
    }

    if (preferImage) {
      final img = await image();
      if (img != null) {
        return _Read(ClipboardSnapshot(img, concealed: concealed));
      }
    }

    var text = _nonEmpty(
        r == null ? null : await attempt(r.plainText, textErrors));
    var html = r == null ? null : await attempt(r.html, textErrors);
    var unfocused = false;
    if (text == null && a != null) {
      final n = await attempt(a.readText, errors);
      if (n != null) {
        text = _nonEmpty(n.text);
        html ??= n.html;
        unfocused = !n.focused;
        if (n.focused) textErrors.clear();
      }
    }
    final rich = ClipboardHtml.of(html: html, plainText: text);
    text ??= _nonEmpty(rich?.plainText);
    if (text != null) {
      return _Read(ClipboardSnapshot(ClipPayload.text(text),
          concealed: concealed, html: rich));
    }
    if (!preferImage) {
      final img = await image();
      if (img != null) {
        return _Read(ClipboardSnapshot(img, concealed: concealed));
      }
    }
    errors.addAll(textErrors);
    final snap = ClipboardSnapshot(null, concealed: concealed);
    if (unfocused) {
      return _Read(snap,
          unfocused: true,
          error: const ClipboardReadException(
              'clipboard hidden: the window has no input focus'));
    }
    return _Read(snap, error: errors.isEmpty ? null : errors.first);
  }

  static String? _nonEmpty(String? s) => (s == null || s.isEmpty) ? null : s;

  @override
  Future<void> write(ClipPayload payload, {bool sensitive = false}) async {
    final d = ClipboardWriteData.of(payload);
    final a = android;
    if (sensitive && a != null && d.plainText != null) {
      await a.writeSensitive(d.plainText!, html: d.html);
      return;
    }
    final cb = _cb;
    if (cb == null) return;
    final item = DataWriterItem();
    if (d.html != null) item.add(Formats.htmlText(d.html!));
    if (d.plainText != null) item.add(Formats.plainText(d.plainText!));
    if (d.jpeg != null) item.add(Formats.jpeg(d.jpeg!));
    if (d.png != null) item.add(Formats.png(d.png!));
    if (sensitive) {
      for (final (id, value) in sensitiveMarkers(platform)) {
        item.add(CustomValueFormat<Uint8List>(
            applicationId: id, onEncode: (v, _) => v)(value));
      }
    }
    await cb.write([item]);
  }

  /// Android only (elsewhere the clipboard is readable in the background).
  @override
  Future<bool> clearOwnSecret() async {
    final a = android;
    if (a == null) return false;
    try {
      return await a.clearOwnSecret();
    } on Object {
      return false;
    }
  }

  @override
  Future<void> clear() async {
    final a = android;
    if (a != null) return a.clear();
    final cb = _cb;
    if (cb == null) return;
    await cb.write(const []);
  }
}

/// Platform whose clipboard-manager conventions [sensitiveMarkers] follows.
enum ClipboardMarkerPlatform { macos, windows, other }

/// Custom formats marking a secret clip (format id → raw value):
/// * macOS — nspasteboard.org `ConcealedType` (+ `TransientType`: not kept
///   in clipboard-manager history);
/// * Windows — `ExcludeClipboardContentFromMonitorProcessing` (presence)
///   and the DWORD 0 flags keeping it out of clipboard history (Win+V) and
///   cloud clipboard.
List<(String, Uint8List)> sensitiveMarkers(ClipboardMarkerPlatform p) =>
    switch (p) {
      ClipboardMarkerPlatform.macos => [
          ('org.nspasteboard.ConcealedType', Uint8List(0)),
          ('org.nspasteboard.TransientType', Uint8List(0)),
        ],
      ClipboardMarkerPlatform.windows => [
          ('ExcludeClipboardContentFromMonitorProcessing', Uint8List(1)),
          ('CanIncludeInClipboardHistory', Uint8List(4)),
          ('CanUploadToCloudClipboard', Uint8List(4)),
        ],
      ClipboardMarkerPlatform.other => const [],
    };

/// Result of one [SuperClipboardService] read attempt.
class _Read {
  const _Read(this.snapshot, {this.error, this.unfocused = false});
  final ClipboardSnapshot snapshot;

  /// Why [snapshot] may be wrong (no payload although the clipboard could
  /// hold something).
  final Object? error;

  /// Android 10+ hid the clipboard (no window focus): worth a retry.
  final bool unfocused;
}

/// [ClipboardFormatsRead] over a super_clipboard reader.
class _SuperClipboardRead implements ClipboardFormatsRead {
  _SuperClipboardRead(this._r);
  final ClipboardReader _r;

  /// Password-manager markers (README §8.5), matched against the raw
  /// platform format names super_clipboard reports:
  /// * macOS — nspasteboard.org UTIs;
  /// * Windows — registered clipboard format names (presence = exclude);
  /// * Linux — KDE Klipper hint MIME type (KeePassXC etc. set it).
  /// Limitation: the value of `x-kde-passwordManagerHint` (Linux) is not
  /// inspected — presence of the format is treated as "concealed".
  static const _concealed = {
    'org.nspasteboard.ConcealedType',
    'org.nspasteboard.TransientType',
    'org.nspasteboard.AutoGeneratedType',
    'ExcludeClipboardContentFromMonitorProcessing',
    'x-kde-passwordManagerHint',
  };

  /// Windows registered formats holding a DWORD: 0 = keep the content out
  /// of clipboard history / cloud clipboard (password managers set both).
  /// A value that cannot be read counts as 0.
  static const _windowsDwordFlags = {
    'CanIncludeInClipboardHistory',
    'CanUploadToCloudClipboard',
  };

  static Future<Uint8List?> _decodeBytes(Object value, String _) async =>
      switch (value) {
        Uint8List b => b,
        List<int> b => Uint8List.fromList(b),
        _ => null,
      };

  @override
  Future<bool> concealed() async {
    final formats = _r.platformFormats;
    if (formats.any(_concealed.contains)) return true;
    for (final name in _windowsDwordFlags) {
      if (!formats.contains(name)) continue;
      Uint8List? v;
      try {
        v = await _r.readValue(CustomValueFormat<Uint8List>(
            applicationId: name, onDecode: _decodeBytes));
      } on Object {
        v = null;
      }
      if (v == null || v.length < 4) return true;
      final dword = ByteData.sublistView(v).getUint32(0, Endian.little);
      if (dword == 0) return true;
    }
    return false;
  }

  Future<Uint8List?> _file(FileFormat f) async {
    if (!_r.canProvide(f)) return null;
    final c = Completer<Uint8List?>();
    final p = _r.getFile(f, (file) async {
      try {
        c.complete(await file.readAll());
      } catch (e) {
        if (!c.isCompleted) c.complete(null);
      }
    }, onError: (_) {
      if (!c.isCompleted) c.complete(null);
    });
    if (p == null) return null;
    return c.future;
  }

  @override
  Future<Uint8List?> png() => _file(Formats.png);

  @override
  Future<Uint8List?> jpeg() => _file(Formats.jpeg);

  @override
  Future<String?> plainText() => _r.readValue(Formats.plainText);

  @override
  Future<String?> html() async => _r.canProvide(Formats.htmlText)
      ? await _r.readValue(Formats.htmlText)
      : null;
}
