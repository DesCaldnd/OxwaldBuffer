/// Text clip formats (CONTRACT §13.5) and the Markdown heuristic for
/// `text/plain` clips. Pure Dart.
library;

/// The three text mimes of contract v1.2.
const mimeTextPlain = 'text/plain; charset=utf-8';
const mimeTextHtml = 'text/html; charset=utf-8';
const mimeTextMarkdown = 'text/markdown; charset=utf-8';

enum TextFormat { plain, html, markdown }

/// Base type of [mime] (`text/html; charset=utf-8` → `text/html`),
/// lowercase, parameters dropped.
String mimeBaseType(String mime) => mime.split(';').first.trim().toLowerCase();

/// Format of a text clip by its mime; anything unknown is plain text.
TextFormat textFormatOfMime(String? mime) => switch (mimeBaseType(mime ?? '')) {
      'text/html' => TextFormat.html,
      'text/markdown' => TextFormat.markdown,
      _ => TextFormat.plain,
    };

final _mdSignals = <RegExp>[
  // ATX heading
  RegExp(r'^#{1,6}[ \t]+\S', multiLine: true),
  // fenced code block
  RegExp(r'^[ \t]*(?:```|~~~)', multiLine: true),
  // [text](url) link or ![alt](src) image
  RegExp(r'!?\[[^\]\n]+\]\([^)\s]+\)'),
  // **bold** / __bold__
  RegExp(r'(?:\*\*|__)[^\s*_](?:[^*_\n]*[^\s*_])?(?:\*\*|__)'),
  // *emphasis* (not a lone asterisk / list bullet)
  RegExp(r'(?<![*\w])\*[^\s*][^*\n]*[^\s*]\*(?![*\w])'),
  // `inline code`
  RegExp(r'(?<!`)`[^`\n]+`(?!`)'),
  // > quote
  RegExp(r'^>[ \t]?\S', multiLine: true),
  // | table | row | + separator
  RegExp(r'^\|?[ \t]*:?-{3,}:?[ \t]*\|', multiLine: true),
];

/// List items (need at least two to count as a signal).
final _mdListItem = RegExp(r'^[ \t]*(?:[-*+]|\d{1,3}[.)])[ \t]+\S',
    multiLine: true);

/// Number of distinct Markdown constructs in [text].
int markdownSignals(String text) {
  var n = 0;
  for (final r in _mdSignals) {
    if (r.hasMatch(text)) n++;
  }
  if (_mdListItem.allMatches(text).length >= 2) n++;
  return n;
}

/// A `text/plain` clip that looks like Markdown: at least two distinct
/// signals (headings, lists, fenced code, links, emphasis, …). Such clips
/// get the «Оформление | Исходник» toggle, defaulting to the source.
bool looksLikeMarkdown(String text) =>
    text.length <= 256 * 1024 && markdownSignals(text) >= 2;

/// How a text clip can be displayed.
class TextPresentation {
  const TextPresentation(this.format, {required this.renderedByDefault});

  /// [TextFormat.plain]: never rendered (no toggle).
  final TextFormat format;
  final bool renderedByDefault;

  bool get canRender => format != TextFormat.plain;

  static const plain =
      TextPresentation(TextFormat.plain, renderedByDefault: false);
}

/// HTML / Markdown clips render by default; plain text that looks like
/// Markdown can render but shows the source by default.
TextPresentation presentationOf(String? mime, String text) {
  final f = textFormatOfMime(mime);
  if (f != TextFormat.plain) {
    return TextPresentation(f, renderedByDefault: true);
  }
  if (looksLikeMarkdown(text)) {
    return const TextPresentation(TextFormat.markdown,
        renderedByDefault: false);
  }
  return TextPresentation.plain;
}
