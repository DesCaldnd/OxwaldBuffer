import 'package:buffer_core/buffer_core.dart';

import '../../l10n/gen/app_localizations.dart';
import 'format.dart';
import 'image_size.dart';

/// Pixel size of an image payload, if decodable from its header.
(int, int)? payloadImageSize(ClipPayload? p) =>
    p == null || !p.isImage ? null : imageSizeOf(p.bytes);

/// One-line preview: first text line, «Изображение · 1920×1200», or the
/// decrypt-error text.
String clipPreview(AppLocalizations l, HistoryItem item) {
  if (item.status == ClipItemStatus.decryptFailed) return l.clipDecryptError;
  if (item.kind == ClipKind.CLIP_KIND_IMAGE) {
    final s = payloadImageSize(item.payload);
    return s == null ? l.clipImage : l.imageDims(s.$1, s.$2);
  }
  final line = item.previewLine;
  if (line == null) return '…';
  return line;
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
