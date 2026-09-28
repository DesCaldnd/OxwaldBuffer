import 'package:buffer_app/platform/platform_services.dart';
import 'package:buffer_app/state/providers.dart';
import 'package:buffer_app/text/rich_format.dart';
import 'package:buffer_app/ui/screens/clip_view/clip_view_screen.dart';
import 'package:buffer_app/ui/widgets/clip_card.dart';
import 'package:buffer_app/ui/widgets/rich_clip_text.dart';
import 'package:buffer_core/buffer_core.dart' show HistoryItem;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';

import '../support/fakes.dart';
import '../support/golden.dart';

const _html = '<h2>Release notes</h2>'
    '<p>See <a href="https://example.com/notes">the notes</a> and '
    '<a href="javascript:alert(1)">evil</a>.</p>'
    '<script>document.write("pwned")</script>'
    '<img src="https://tracker.example.com/pixel.png" alt="Tracking pixel">'
    '<ul><li>First</li><li>Second</li></ul>';

const _md = '# Shopping\n\n- **milk**\n- bread\n\n'
    'Details: [shop](https://shop.example.com)\n\n'
    '![remote](https://img.example.com/a.png)';

const _mdLookingPlain = '## Deploy\n\n1. `make build`\n2. `make push`';

void main() {
  final now = sampleNow;
  late RecordingUrlOpener opener;
  setUp(() => opener = RecordingUrlOpener());

  HistoryItem html() => clipItem(
      id: 'h', sender: 'MacBook Pro', time: now, text: _html, mime: mimeTextHtml);
  HistoryItem md() => clipItem(
      id: 'm', sender: 'MacBook Pro', time: now, text: _md, mime: mimeTextMarkdown);
  HistoryItem plainMd() =>
      clipItem(id: 'p', sender: 'MacBook Pro', time: now, text: _mdLookingPlain);

  Future<void> pumpWidget(WidgetTester t, Widget w,
          {Size size = const Size(700, 700)}) =>
      pumpApp(t, SingleChildScrollView(child: w),
          size: size, overrides: fakeOverrides(urlOpener: opener));

  group('RenderedClipText', () {
    testWidgets('HTML: rendered text, no script, image placeholder',
        (t) async {
      await pumpWidget(
          t, const RenderedClipText(text: _html, format: TextFormat.html));
      await t.pumpAndSettle();
      expect(find.byType(HtmlWidget), findsOneWidget);
      expect(find.textContaining('Release notes', findRichText: true),
          findsOneWidget);
      expect(find.textContaining('pwned', findRichText: true), findsNothing);
      // No network image widget at all: remote images are never fetched.
      expect(find.byType(Image), findsNothing);
      expect(find.text('Tracking pixel'), findsOneWidget);
    });

    testWidgets('HTML: tapping a link opens it via the opener', (t) async {
      await pumpWidget(
          t, const RenderedClipText(text: _html, format: TextFormat.html));
      await t.pumpAndSettle();
      final ok = await tapLink(t, 'the notes');
      expect(ok, isTrue);
      expect(opener.opened.single.toString(), 'https://example.com/notes');
    });

    testWidgets('Markdown: rendered, link tap opens, image placeholder',
        (t) async {
      await pumpWidget(
          t, const RenderedClipText(text: _md, format: TextFormat.markdown));
      await t.pumpAndSettle();
      expect(find.byType(MarkdownBody), findsOneWidget);
      expect(find.text('Shopping'), findsOneWidget);
      expect(find.byType(Image), findsNothing);
      expect(find.text('remote'), findsOneWidget);
      final body = t.widget<MarkdownBody>(find.byType(MarkdownBody));
      body.onTapLink!('shop', 'https://shop.example.com', '');
      await t.pump();
      expect(opener.opened.single.host, 'shop.example.com');
      body.onTapLink!('x', 'javascript:alert(1)', '');
      await t.pump();
      await t.pump();
      expect(opener.opened, hasLength(1));
      expect(find.text('Не удалось открыть'), findsOneWidget);
      await t.pump(const Duration(seconds: 3));
      await t.pump(const Duration(seconds: 3));
    });
  });

  group('ClipCard', () {
    testWidgets('HTML clip renders by default; toggle shows the source',
        (t) async {
      await pumpWidget(t, ClipCard(item: html(), now: now));
      await t.pumpAndSettle();
      expect(find.text('HTML'), findsOneWidget);
      expect(find.byType(RichModeToggle), findsOneWidget);
      expect(find.byType(HtmlWidget), findsOneWidget);
      // Chips come from the plain text: the only safe link.
      expect(find.text('Открыть ссылку'), findsNothing);
      await t.tap(find.bySemanticsLabel('Исходник'));
      await t.pumpAndSettle();
      expect(find.byType(HtmlWidget), findsNothing);
      expect(find.textContaining('<h2>Release notes</h2>'), findsOneWidget);
      await t.tap(find.bySemanticsLabel('Оформление'));
      await t.pumpAndSettle();
      expect(find.byType(HtmlWidget), findsOneWidget);
    });

    testWidgets('Markdown-looking plain text: toggle, source first',
        (t) async {
      await pumpWidget(t, ClipCard(item: plainMd(), now: now));
      await t.pumpAndSettle();
      expect(find.text('Текст'), findsOneWidget);
      expect(find.byType(RichModeToggle), findsOneWidget);
      expect(find.byType(MarkdownBody), findsNothing);
      await t.tap(find.bySemanticsLabel('Оформление'));
      await t.pumpAndSettle();
      expect(find.byType(MarkdownBody), findsOneWidget);
    });

    testWidgets('plain text: no toggle', (t) async {
      await pumpWidget(t, ClipCard(item: sampleHistory()[0], now: now));
      expect(find.byType(RichModeToggle), findsNothing);
    });

    testWidgets('a new clip resets the choice to its default', (t) async {
      final key = GlobalKey();
      await pumpWidget(t, ClipCard(key: key, item: md(), now: now));
      await t.pumpAndSettle();
      await t.tap(find.bySemanticsLabel('Исходник'));
      await t.pumpAndSettle();
      expect(find.byType(MarkdownBody), findsNothing);
      await pumpWidget(t, ClipCard(key: key, item: html(), now: now));
      await t.pumpAndSettle();
      expect(find.byType(HtmlWidget), findsOneWidget);
    });
  });

  group('S09 clip view', () {
    Future<(FakeBufferClient, MemoryClipboard)> pumpView(
        WidgetTester t, HistoryItem item) async {
      final client = FakeBufferClient(Samples.home(history: [item]));
      final p = PlatformServices.noop(desktop: false);
      await pumpApp(t, ClipViewScreen(clipId: item.id),
          scaffold: false,
          overrides: fakeOverrides(
              client: client, urlOpener: opener, platform: p));
      await t.pumpAndSettle();
      return (client, p.clipboard as MemoryClipboard);
    }

    testWidgets('HTML: rendered with segmented toggle; copy puts HTML',
        (t) async {
      final (client, cb) = await pumpView(t, html());
      expect(find.text('Оформление'), findsOneWidget);
      expect(find.text('Исходник'), findsOneWidget);
      expect(find.byType(HtmlWidget), findsOneWidget);
      await t.tap(find.text('Исходник'));
      await t.pumpAndSettle();
      expect(find.byType(HtmlWidget), findsNothing);
      expect(find.byType(SelectableText), findsOneWidget);
      await t.tap(find.text('Скопировать'));
      await t.pump();
      await t.pump();
      expect(client.calls, contains('pull:h'));
      expect(cb.html!.html, _html);
      expect(cb.content!.text, contains('Release notes'));
      expect(cb.content!.text, isNot(contains('<')));
      await t.pump(const Duration(seconds: 3));
      await t.pump(const Duration(seconds: 3));
    });

    testWidgets('Markdown: copy is the plain source', (t) async {
      final (_, cb) = await pumpView(t, md());
      expect(find.byType(MarkdownBody), findsOneWidget);
      await t.tap(find.text('Скопировать'));
      await t.pump();
      await t.pump();
      expect(cb.content!.text, _md);
      expect(cb.html, isNull);
      await t.pump(const Duration(seconds: 3));
      await t.pump(const Duration(seconds: 3));
    });

    testWidgets('Markdown-looking plain text: source first', (t) async {
      await pumpView(t, plainMd());
      expect(find.byType(MarkdownBody), findsNothing);
      expect(find.byType(SelectableText), findsOneWidget);
      await t.tap(find.text('Оформление'));
      await t.pumpAndSettle();
      expect(find.byType(MarkdownBody), findsOneWidget);
    });

    testWidgets('text action chips under the text', (t) async {
      await pumpView(t,
          clipItem(id: 'u', sender: 'Pixel 8', time: now, text: 'https://x.org'));
      await t.tap(find.text('Открыть ссылку'));
      await t.pump();
      expect(opener.opened.single.toString(), 'https://x.org');
    });
  });

  componentGolden(
      'rich_clip_card',
      () => Column(spacing: 12, children: [
            ClipCard(item: html(), now: now),
            ClipCard(item: md(), now: now, maxTextLines: 8),
          ]),
      size: const Size(640, 720));
}

/// Taps the rendered link [text] of an [HtmlWidget]; true if found.
Future<bool> tapLink(WidgetTester t, String text) async {
  final rich = find.byWidgetPredicate((w) =>
      w is RichText && w.text.toPlainText().contains(text));
  if (rich.evaluate().isEmpty) return false;
  final el = rich.evaluate().first;
  final rt = el.widget as RichText;
  var hit = false;
  rt.text.visitChildren((span) {
    if (span is TextSpan &&
        span.text != null &&
        span.text!.contains(text) &&
        span.recognizer is TapGestureRecognizer) {
      (span.recognizer! as TapGestureRecognizer).onTap!();
      hit = true;
      return false;
    }
    return true;
  });
  await t.pump();
  return hit;
}
