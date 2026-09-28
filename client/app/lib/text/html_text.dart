/// HTML helpers for rich text clips (CONTRACT §13.5): the plain-text
/// fallback and the sanitizer used before rendering. Pure Dart.
library;

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

const _skipped = {
  'head', 'title', 'script', 'style', 'template', 'noscript', 'iframe', //
  'object', 'embed', 'svg', 'math', 'canvas', 'video', 'audio', 'select',
  'button',
};

const _blocks = {
  'address', 'article', 'aside', 'blockquote', 'dd', 'div', 'dl', 'dt', //
  'figcaption', 'figure', 'footer', 'form', 'h1', 'h2', 'h3', 'h4', 'h5',
  'h6', 'header', 'hr', 'li', 'main', 'nav', 'ol', 'p', 'pre', 'section',
  'table', 'tr', 'ul', 'caption', 'details', 'summary',
};

/// Plain-text rendering of [html] for the clipboard fallback, previews and
/// size lines: block elements become lines, `<br>` a line break, list items
/// get «• » / «1. », table cells are tab separated; scripts, styles and
/// the head are dropped. Runs of blank lines collapse to one.
String htmlToPlainText(String html) {
  final doc = html_parser.parse(html);
  final out = _Out();
  final root = doc.body ?? doc.documentElement;
  if (root == null) return '';
  _walk(root, out, pre: false);
  return out
      .toString()
      .split('\n')
      .map((l) => l.trimRight())
      .join('\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
}

/// StringBuffer that remembers its last character (no O(n²) lookbacks).
class _Out {
  final _b = StringBuffer();
  String _last = '';

  bool get isEmpty => _b.isEmpty;
  bool endsWithAny(String chars) => _last.isNotEmpty && chars.contains(_last);

  void write(String s) {
    if (s.isEmpty) return;
    _b.write(s);
    _last = s[s.length - 1];
  }

  @override
  String toString() => _b.toString();
}

void _newline(_Out out) {
  if (!out.isEmpty && !out.endsWithAny('\n')) out.write('\n');
}

void _walk(dom.Node node, _Out out, {required bool pre}) {
  for (final child in node.nodes) {
    if (child is dom.Text) {
      var t = child.text;
      if (!pre) {
        t = t.replaceAll(RegExp(r'\s+'), ' ');
        if (out.isEmpty || out.endsWithAny('\n \t')) t = t.trimLeft();
      }
      out.write(t);
      continue;
    }
    if (child is! dom.Element) continue;
    final tag = child.localName ?? '';
    if (_skipped.contains(tag)) continue;
    switch (tag) {
      case 'br':
        out.write('\n');
        continue;
      case 'td' || 'th':
        if (!out.isEmpty && !out.endsWithAny('\n')) out.write('\t');
        _walk(child, out, pre: pre);
        continue;
      case 'img':
        final alt = child.attributes['alt']?.trim() ?? '';
        if (alt.isNotEmpty) out.write(alt);
        continue;
    }
    final block = _blocks.contains(tag);
    if (block) _newline(out);
    if (tag == 'li') {
      final parent = child.parent;
      if (parent?.localName == 'ol') {
        final items = parent!.children.where((e) => e.localName == 'li');
        final start = int.tryParse(parent.attributes['start'] ?? '') ?? 1;
        out.write('${start + items.toList().indexOf(child)}. ');
      } else {
        out.write('• ');
      }
    }
    if (tag == 'hr') {
      out.write('---\n');
      continue;
    }
    _walk(child, out, pre: pre || tag == 'pre');
    if (block) {
      _newline(out);
      if (tag == 'p' || (tag.startsWith('h') && tag.length == 2)) {
        out.write('\n');
      }
    }
  }
}

/// Elements removed with their content before rendering.
const _dropped = {
  'script', 'style', 'iframe', 'frame', 'frameset', 'object', 'embed', //
  'applet', 'link', 'meta', 'base', 'form', 'input', 'button', 'select',
  'textarea', 'video', 'audio', 'source', 'track', 'picture', 'canvas',
  'svg', 'math', 'template', 'noscript', 'head', 'title', 'portal',
};

/// Attributes that make the renderer fetch something.
const _fetching = {
  'src', 'srcset', 'background', 'poster', 'formaction', 'action', 'data', //
  'lowsrc', 'dynsrc', 'longdesc', 'ping', 'cite', 'xlink:href',
};

const _safeSchemes = {'http', 'https', 'mailto', 'tel'};

/// Scheme of a link [href] allowed to be opened on tap.
bool isSafeLink(String href) {
  final uri = Uri.tryParse(href.trim());
  return uri != null && _safeSchemes.contains(uri.scheme.toLowerCase());
}

/// Makes clip HTML safe to render: drops scripts, embedded content, forms
/// and styles; removes event handlers, every attribute that loads a remote
/// resource (images keep only `alt` and are shown as placeholders) and
/// `style` values with `url(…)`; keeps only http(s)/mailto/tel links.
/// Returns the body markup.
String sanitizeHtml(String html) {
  final doc = html_parser.parse(html);
  final body = doc.body;
  if (body == null) return '';
  _clean(body);
  return body.innerHtml;
}

void _clean(dom.Element e) {
  for (final child in e.children.toList()) {
    final tag = child.localName ?? '';
    if (_dropped.contains(tag)) {
      child.remove();
      continue;
    }
    final attrs = child.attributes;
    for (final key in attrs.keys.toList()) {
      final name = key.toString().toLowerCase();
      final value = attrs[key] ?? '';
      final drop = name.startsWith('on') ||
          _fetching.contains(name) ||
          (name == 'href' && (tag != 'a' || !isSafeLink(value))) ||
          (name == 'style' &&
              RegExp(r'url\s*\(|expression\s*\(|@import|behavior\s*:',
                      caseSensitive: false)
                  .hasMatch(value));
      if (drop) attrs.remove(key);
    }
    _clean(child);
  }
}
