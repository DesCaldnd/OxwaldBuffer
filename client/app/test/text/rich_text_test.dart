import 'package:buffer_app/text/html_text.dart';
import 'package:buffer_app/text/rich_format.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('mime', () {
    test('base type', () {
      expect(mimeBaseType('text/HTML; charset=utf-8'), 'text/html');
      expect(mimeBaseType('text/plain;charset=utf-8'), 'text/plain');
      expect(mimeBaseType(''), '');
    });

    test('format of mime', () {
      expect(textFormatOfMime(mimeTextHtml), TextFormat.html);
      expect(textFormatOfMime(mimeTextMarkdown), TextFormat.markdown);
      expect(textFormatOfMime('text/markdown'), TextFormat.markdown);
      expect(textFormatOfMime(mimeTextPlain), TextFormat.plain);
      expect(textFormatOfMime('image/png'), TextFormat.plain);
      expect(textFormatOfMime(null), TextFormat.plain);
    });
  });

  group('markdown heuristic', () {
    final positive = [
      '# Title\n\nSome **bold** text',
      '- one\n- two\n\n[link](https://example.com)',
      '```\ncode\n```\n\n## Heading',
      'Use `flutter test` and *read* the docs',
      '> quote\n\n1. first\n2. second',
      '| a | b |\n|---|---|\n| 1 | 2 |\n\n**total**',
      '![logo](logo.png) and __strong__',
    ];
    for (final t in positive) {
      test('markdown: ${t.replaceAll('\n', r'\n')}',
          () => expect(looksLikeMarkdown(t), isTrue));
    }

    final negative = [
      'Just a sentence.',
      '# only a heading',
      '- a single dash item',
      'Price: 5 * 3 = 15, and 2 * 4 = 8',
      'Список покупок: молоко, хлеб, яйца, сыр',
      'https://github.com/acme/buffer/pull/42/files',
      'snake_case_name and another_one',
      '#hashtag #another',
      '',
    ];
    for (final t in negative) {
      test('not markdown: ${t.replaceAll('\n', r'\n')}',
          () => expect(looksLikeMarkdown(t), isFalse));
    }

    test('huge text is never treated as markdown', () {
      expect(looksLikeMarkdown('# a\n**b**\n${'x' * 300000}'), isFalse);
    });

    test('signals are counted per construct', () {
      expect(markdownSignals('**a** **b** **c**'), 1);
      expect(markdownSignals('- a\n- b'), 1);
    });
  });

  group('presentation', () {
    test('html and markdown render by default', () {
      final h = presentationOf(mimeTextHtml, '<b>x</b>');
      expect(h.format, TextFormat.html);
      expect(h.renderedByDefault, isTrue);
      expect(h.canRender, isTrue);
      final m = presentationOf(mimeTextMarkdown, 'plain words');
      expect(m.format, TextFormat.markdown);
      expect(m.renderedByDefault, isTrue);
    });

    test('markdown-looking plain text defaults to source', () {
      final p = presentationOf(mimeTextPlain, '# Title\n\n**bold**');
      expect(p.format, TextFormat.markdown);
      expect(p.renderedByDefault, isFalse);
    });

    test('plain text cannot render', () {
      final p = presentationOf(mimeTextPlain, 'hello');
      expect(p.canRender, isFalse);
      expect(identical(p, TextPresentation.plain), isTrue);
    });
  });

  group('htmlToPlainText', () {
    test('blocks, breaks, lists and tables', () {
      const html = '<html><head><title>T</title><style>p{}</style></head>'
          '<body><h1>Title</h1><p>Hello <b>world</b>,<br>second line</p>'
          '<ul><li>one</li><li>two</li></ul>'
          '<ol start="3"><li>three</li><li>four</li></ol>'
          '<table><tr><td>a</td><td>b</td></tr><tr><td>c</td><td>d</td></tr></table>'
          '<script>alert(1)</script><hr><div>end</div></body></html>';
      expect(
          htmlToPlainText(html),
          'Title\n\nHello world,\nsecond line\n\n• one\n• two\n3. three\n'
          '4. four\na\tb\nc\td\n---\nend');
    });

    test('whitespace collapses except in pre', () {
      expect(htmlToPlainText('<p>  a \n\n  b  </p><pre>x\n  y</pre>'),
          'a b\n\nx\n  y');
    });

    test('image alt text is kept, fragments work', () {
      expect(htmlToPlainText('see <img src="https://t/x.png" alt="chart"> now'),
          'see chart now');
      expect(htmlToPlainText('<img src="x">'), '');
      expect(htmlToPlainText(''), '');
    });

    test('entities are decoded', () {
      expect(htmlToPlainText('a &amp; b &lt;c&gt; &nbsp;d'), 'a & b <c> d');
    });
  });

  group('sanitizeHtml', () {
    test('drops scripts, embeds, forms and styles', () {
      final s = sanitizeHtml('<p>ok</p><script>alert(1)</script>'
          '<iframe src="https://evil"></iframe><style>*{}</style>'
          '<form action="https://x"><input value="1"></form>'
          '<object data="x"></object><video src="v.mp4"></video>');
      expect(s, '<p>ok</p>');
    });

    test('removes remote resources and handlers, keeps alt', () {
      final s = sanitizeHtml(
          '<img src="https://tracker/p.gif" srcset="a 1x" alt="pic" onerror="x()">'
          '<div style="background:url(https://t/bg.png)" onclick="x()">d</div>'
          '<p style="color: red">r</p><table background="https://t/b.png"></table>');
      expect(s, contains('<img alt="pic">'));
      expect(s, isNot(contains('https://tracker')));
      expect(s, isNot(contains('onclick')));
      expect(s, isNot(contains('url(')));
      expect(s, contains('style="color: red"'));
      expect(s, isNot(contains('background=')));
    });

    test('keeps only safe links', () {
      final s = sanitizeHtml('<a href="https://ok.io">a</a>'
          '<a href="javascript:alert(1)">b</a>'
          '<a href="mailto:x@y.z">c</a>'
          '<a href="data:text/html,x">d</a>');
      expect(s, contains('href="https://ok.io"'));
      expect(s, contains('href="mailto:x@y.z"'));
      expect(s, isNot(contains('javascript')));
      expect(s, isNot(contains('data:')));
    });

    test('isSafeLink', () {
      expect(isSafeLink('https://a.b'), isTrue);
      expect(isSafeLink(' HTTP://a.b '), isTrue);
      expect(isSafeLink('tel:+7916'), isTrue);
      expect(isSafeLink('file:///etc/passwd'), isFalse);
      expect(isSafeLink('javascript:x'), isFalse);
      expect(isSafeLink('relative/path'), isFalse);
    });

    test('empty input', () => expect(sanitizeHtml(''), ''));
  });
}
