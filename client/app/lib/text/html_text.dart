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

/// Numbering of the `<li>` children of one `<ol>` (counted while walking:
/// no per-item sibling scans, O(n) for any list length).
class _Counter {
  _Counter(dom.Element ol)
      : next = int.tryParse(ol.attributes['start'] ?? '') ?? 1;
  int next;
}

void _walk(dom.Node node, _Out out, {required bool pre, _Counter? ol}) {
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
      out.write(ol != null ? '${ol.next++}. ' : '• ');
    }
    if (tag == 'hr') {
      out.write('---\n');
      continue;
    }
    _walk(child, out, pre: pre || tag == 'pre', ol: tag == 'ol' ? _Counter(child) : null);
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
          (name == 'href' && (tag != 'a' || !isSafeLink(value)));
      if (drop) {
        attrs.remove(key);
      } else if (name == 'style') {
        final safe = sanitizeStyle(value);
        if (safe.isEmpty) {
          attrs.remove(key);
        } else {
          attrs[key] = safe;
        }
      }
    }
    _clean(child);
  }
}

/// CSS properties kept in `style` attributes (text appearance only; none
/// of them can load a resource).
const _safeCssProps = {
  'color', 'background-color', 'font-weight', 'font-style', 'font-size', //
  'font-family', 'font-variant', 'text-decoration', 'text-decoration-line',
  'text-decoration-style', 'text-decoration-color', 'text-align',
  'text-transform', 'vertical-align', 'white-space', 'letter-spacing',
  'line-height', 'word-spacing',
};

final _cssColorFn = RegExp(r'\b(?:rgba?|hsla?)\([0-9.,%\s/]*\)');
final _cssPlainValue = RegExp(r'^[a-zA-Z0-9#%.,\s"\x27+-]*$');

/// Keeps only whitelisted declarations of a `style` attribute whose value
/// is plain (no escapes, comments, `url(…)` or other functions except
/// colours): a blocklist cannot catch CSS escapes such as `u\rl(`.
String sanitizeStyle(String style) {
  final out = <String>[];
  for (final decl in style.split(';')) {
    final i = decl.indexOf(':');
    if (i <= 0) continue;
    final prop = decl.substring(0, i).trim().toLowerCase();
    final value = decl.substring(i + 1).trim();
    if (!_safeCssProps.contains(prop) || value.isEmpty) continue;
    if (!_cssPlainValue.hasMatch(value.replaceAll(_cssColorFn, 'c'))) continue;
    out.add('$prop: $value');
  }
  return out.join('; ');
}

/// Small LRU cache of derived strings (plain text, sanitized markup) keyed
/// by the source HTML: history lists and cards rebuild often with several
/// HTML clips, so a single-entry cache would recompute on every rebuild.
class HtmlCache {
  HtmlCache(this._compute, {this.capacity = 32});
  final String Function(String) _compute;
  final int capacity;
  final _entries = <String, String>{}; // insertion order = LRU order

  String call(String html) {
    final hit = _entries.remove(html);
    if (hit != null) return _entries[html] = hit;
    final v = _compute(html);
    _entries[html] = v;
    if (_entries.length > capacity) _entries.remove(_entries.keys.first);
    return v;
  }
}
