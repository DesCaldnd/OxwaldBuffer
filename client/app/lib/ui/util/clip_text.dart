import 'package:buffer_core/buffer_core.dart' hide htmlToPlainText;

import '../../l10n/gen/app_localizations.dart';
import '../../text/html_text.dart';
import '../../text/rich_format.dart';
import 'format.dart';
import 'image_size.dart';

/// Pixel size of an image payload, if decodable from its header.
(int, int)? payloadImageSize(ClipPayload? p) =>
    p == null || !p.isImage ? null : imageSizeOf(p.bytes);

/// One-line preview: first text line, «Изображение · 1920×1200», or the
/// decrypt-error text. Secret clips never show their content (tray,
/// notifications, history rows): «Секретный клип · ••••••».
String clipPreview(AppLocalizations l, HistoryItem item) {
  if (item.status == ClipItemStatus.decryptFailed) return l.clipDecryptError;
  if (item.isSensitive) return '${l.clipSecretPreview} · ••••••';
  if (item.kind == ClipKind.CLIP_KIND_IMAGE) {
    final s = payloadImageSize(item.payload);
    return s == null ? l.clipImage : l.imageDims(s.$1, s.$2);
  }
  if (textFormatOfMime(clipMime(item)) == TextFormat.html) {
    final t = clipPlainText(item);
    if (t == null) return '…';
    return t
        .split('\n')
        .firstWhere((l) => l.trim().isNotEmpty, orElse: () => '')
        .trim();
  }
  final line = item.previewLine;
  if (line == null) return '…';
  return line;
}

/// Mime of a clip: the decrypted payload's, else the header's.
String clipMime(HistoryItem item) => item.payload?.mime ?? item.info.header.mime;

String? _lastHtml;
String _lastPlain = '';

/// Text of a text clip as plain text: the HTML fallback for `text/html`
/// (cached for the last clip), the source otherwise; null before the
/// payload is decrypted.
String? clipPlainText(HistoryItem item) {
  final t = item.payload?.text;
  if (t == null) return null;
  if (textFormatOfMime(clipMime(item)) != TextFormat.html) return t;
  if (t != _lastHtml) {
    _lastHtml = t;
    _lastPlain = htmlToPlainText(t);
  }
  return _lastPlain;
}

/// Type badge: «Изображение», «HTML», «Markdown» or «Текст».
String clipKindLabel(AppLocalizations l, HistoryItem item) {
  if (item.kind == ClipKind.CLIP_KIND_IMAGE) return l.clipKindImage;
  return switch (textFormatOfMime(clipMime(item))) {
    TextFormat.html => l.clipKindHtml,
    TextFormat.markdown => l.clipKindMarkdown,
    TextFormat.plain => l.clipKindText,
  };
}

/// Footer info: «184 симв. · 312 Б» or «PNG · 1920×1200 · 2,4 МБ».
String clipSizeLine(AppLocalizations l, HistoryItem item) {
  final p = item.payload;
  final bytes = formatBytes(l, item.size > 0 ? item.size : (p?.bytes.length ?? 0));
  if (item.kind == ClipKind.CLIP_KIND_IMAGE) {
    final s = payloadImageSize(p);
    return [
      imageFormatLabel(p?.mime ?? item.info.header.mime),
      if (s != null) '${s.$1}×${s.$2}',
      bytes,
    ].join(' · ');
  }
  final text = p?.text;
  return text == null ? bytes : '${l.clipChars(text.runes.length)} · $bytes';
}

/// Rough heuristic for monospace rendering of code / commands.
bool looksLikeCode(String text) {
  final t = text.trimLeft();
  return RegExp(r'^(\$ |#!|docker |git |npm |yarn |curl |sudo |kubectl |ssh |cd |ls |make |flutter |go |python3? |SELECT |import |func |def |class |const |package )')
          .hasMatch(t) ||
      t.contains('```') ||
      RegExp(r'[{};]\s*$', multiLine: true).allMatches(t).length >= 2;
}
