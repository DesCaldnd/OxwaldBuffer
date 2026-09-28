import 'dart:convert';
import 'dart:typed_data';

import 'package:buffer_core/buffer_core.dart' show ClipKind, ClipPayload;

import '../text/html_text.dart';
import '../text/rich_format.dart';

/// HTML found in the system clipboard (a copy from a browser, an office
/// app, a mail client…) together with its plain-text fallback: the
/// clipboard's own plain text when present, else [htmlToPlainText].
///
/// Exposed by [ClipboardSnapshot.html] / `LocalClip.html` so that sending
/// can push it as `text/html; charset=utf-8` (CONTRACT §13.5) once every
/// device of the namespace supports rich text; until then the snapshot's
/// plain-text payload is what gets sent.
class ClipboardHtml {
  const ClipboardHtml({required this.html, required this.plainText});

  /// Builds the model from raw clipboard values; null without HTML.
  static ClipboardHtml? of({String? html, String? plainText}) {
    if (html == null || html.trim().isEmpty) return null;
    final plain = (plainText == null || plainText.isEmpty)
        ? htmlToPlainText(html)
        : plainText;
    return ClipboardHtml(html: html, plainText: plain);
  }

  /// The markup as the clipboard reported it (may be a full document).
  final String html;

  /// Plain text for receivers without rich text support and for previews.
  final String plainText;

  /// Payload to push as a rich text clip.
  ClipPayload toPayload() => ClipPayload(
      kind: ClipKind.CLIP_KIND_TEXT,
      mime: mimeTextHtml,
      bytes: Uint8List.fromList(utf8.encode(html)));

  @override
  bool operator ==(Object other) =>
      other is ClipboardHtml &&
      other.html == html &&
      other.plainText == plainText;

  @override
  int get hashCode => Object.hash(html, plainText);
}

/// What writing a clip puts into the system clipboard:
/// * `text/html` → HTML + its plain-text fallback;
/// * `text/markdown` / `text/plain` → plain text (Markdown source);
/// * images → PNG or JPEG.
class ClipboardWriteData {
  const ClipboardWriteData._(this.echoBytes,
      {this.plainText, this.html, this.png, this.jpeg});

  factory ClipboardWriteData.of(ClipPayload p) {
    if (p.isText) {
      final text = p.text!;
      if (textFormatOfMime(p.mime) == TextFormat.html) {
        final plain = htmlToPlainText(text);
        return ClipboardWriteData._(Uint8List.fromList(utf8.encode(plain)),
            plainText: plain, html: text);
      }
      return ClipboardWriteData._(p.bytes, plainText: text);
    }
    if (p.mime == 'image/jpeg') {
      return ClipboardWriteData._(p.bytes, jpeg: p.bytes);
    }
    return ClipboardWriteData._(p.bytes, png: p.bytes);
  }

  final String? plainText;
  final String? html;
  final Uint8List? png, jpeg;

  /// Bytes a later clipboard snapshot returns as its payload (the plain
  /// text for HTML clips): loop protection must remember these, not the
  /// clip bytes, or the fallback would be auto-sent back as a new clip.
  final Uint8List echoBytes;
}

/// See [ClipboardWriteData.echoBytes].
Uint8List clipboardEchoBytes(ClipPayload p) =>
    ClipboardWriteData.of(p).echoBytes;
