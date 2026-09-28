import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../state/providers.dart';
import '../../text/html_text.dart';
import '../../text/rich_format.dart';
import '../theme/theme.dart';
import '../util/action_text.dart';
import '../util/format.dart';
import 'hover_builder.dart';

export '../../text/rich_format.dart';

/// How a rich text clip is shown: rendered or as its source text.
enum RichTextMode { rendered, source }

RichTextMode initialRichMode(TextPresentation p) =>
    p.canRender && p.renderedByDefault
        ? RichTextMode.rendered
        : RichTextMode.source;

/// [sanitizeHtml] with an LRU cache (cards rebuild often).
final _sanitized = HtmlCache(sanitizeHtml);

/// Opens a link tapped in rendered rich text; failures show a toast.
Future<void> _openLink(BuildContext context, WidgetRef ref, String href) async {
  final r = await ref.read(textActionRunnerProvider).openHref(href);
  if (context.mounted && !r.ok) showResultToast(context, r);
}

/// Rendered HTML / Markdown clip (CONTRACT §13.5). Privacy: no remote
/// images or other resources are loaded (images become placeholders with
/// their alt text), no scripts run, and links open in the browser only on
/// an explicit tap (http/https/mailto/tel).
class RenderedClipText extends ConsumerWidget {
  const RenderedClipText({
    super.key,
    required this.text,
    required this.format,
    this.fontSize = 15,
  });

  final String text;

  /// [TextFormat.html] or [TextFormat.markdown].
  final TextFormat format;
  final double fontSize;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.texts;
    final body = t.body.copyWith(fontSize: fontSize, height: 23 / 15, color: c.text);
    final link = TextStyle(
        color: c.primary,
        decoration: TextDecoration.underline,
        decorationColor: c.primary.withValues(alpha: .5));
    final mono = t.mono.copyWith(fontSize: fontSize - 2, color: c.text);

    if (format == TextFormat.html) {
      return HtmlWidget(
        _sanitized(text),
        textStyle: body,
        buildAsync: false,
        enableCaching: true,
        factoryBuilder: NoFetchWidgetFactory.new,
        renderMode: RenderMode.column,
        customStylesBuilder: (e) => switch (e.localName) {
          // Unsafe links lost their href in sanitizeHtml: plain text.
          'a' => e.attributes.containsKey('href')
              ? {'color': _css(c.primary)}
              : {'color': _css(c.text), 'text-decoration': 'none'},
          'code' || 'pre' => {
              'font-family': 'JetBrainsMono',
              'background-color': _css(c.surface2),
            },
          _ => null,
        },
        customWidgetBuilder: (e) => e.localName == 'img'
            ? _ImagePlaceholder(alt: e.attributes['alt'])
            : null,
        onTapUrl: (url) {
          _openLink(context, ref, url);
          return true;
        },
        onErrorBuilder: (_, _, _) => Text(text, style: mono),
      );
    }

    final theme = Theme.of(context);
    final sheet = MarkdownStyleSheet.fromTheme(theme).copyWith(
      p: body,
      a: link,
      code: mono.copyWith(backgroundColor: c.surface2),
      h1: t.title.copyWith(color: c.text),
      h2: t.titleSm.copyWith(fontSize: 18, color: c.text),
      h3: t.titleSm.copyWith(color: c.text),
      h4: t.titleSm.copyWith(fontSize: 15, color: c.text),
      h5: t.titleSm.copyWith(fontSize: 14, color: c.text),
      h6: t.titleSm.copyWith(fontSize: 13, color: c.text2),
      listBullet: body,
      blockquote: body.copyWith(color: c.text2),
      blockquoteDecoration: BoxDecoration(
          border: Border(left: BorderSide(color: c.border, width: 3))),
      blockquotePadding: const EdgeInsets.only(left: 12),
      codeblockDecoration: BoxDecoration(
          color: c.surface2, borderRadius: BorderRadius.circular(Radii.sm)),
      codeblockPadding: const EdgeInsets.all(12),
      tableBody: body.copyWith(fontSize: fontSize - 1),
      tableHead: body.copyWith(fontSize: fontSize - 1, fontWeight: FontWeight.w600),
      tableBorder: TableBorder.all(color: c.border),
      horizontalRuleDecoration: BoxDecoration(
          border: Border(top: BorderSide(color: c.border))),
    );
    return MarkdownBody(
      data: text,
      styleSheet: sheet,
      softLineBreak: true,
      onTapLink: (_, href, _) {
        if (href != null) _openLink(context, ref, href);
      },
      imageBuilder: (_, _, alt) => _ImagePlaceholder(alt: alt),
    );
  }
}

/// Defence in depth behind [sanitizeHtml]: the renderer never builds an
/// image provider (network, file, asset or data URI), whatever CSS or
/// markup slipped through.
class NoFetchWidgetFactory extends WidgetFactory {
  @override
  ImageProvider? imageProviderFromNetwork(String url) => null;
  @override
  ImageProvider? imageProviderFromFileUri(String url) => null;
  @override
  ImageProvider? imageProviderFromAsset(String url) => null;
  @override
  ImageProvider? imageProviderFromDataUri(String dataUri) => null;
}

String _css(Color c) {
  int ch(double v) => (v * 255).round().clamp(0, 255);
  return 'rgb(${ch(c.r)}, ${ch(c.g)}, ${ch(c.b)})';
}

/// Remote images are never fetched: a muted box with the alt text.
class _ImagePlaceholder extends StatelessWidget {
  const _ImagePlaceholder({this.alt});
  final String? alt;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final l = context.l10n;
    final a = alt?.trim() ?? '';
    return Tooltip(
      message: l.richImageBlocked,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
            color: c.surface2,
            border: Border.all(color: c.border),
            borderRadius: BorderRadius.circular(Radii.xs)),
        child: Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [
          Icon(LucideIcons.imageOff, size: 14, color: c.text3),
          Flexible(
            child: Text(a.isEmpty ? l.richImageBlocked : a,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.texts.bodySm.copyWith(color: c.text3)),
          ),
        ]),
      ),
    );
  }
}

/// «Оформление | Исходник» switch. [compact]: two 26×22 icon segments
/// (cards / previews) instead of the labelled segmented control (S09).
class RichModeToggle extends StatelessWidget {
  const RichModeToggle(
      {super.key,
      required this.mode,
      required this.onChanged,
      this.compact = false});

  final RichTextMode mode;
  final ValueChanged<RichTextMode> onChanged;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final l = context.l10n;
    final options = [
      (RichTextMode.rendered, l.richRendered, LucideIcons.eye),
      (RichTextMode.source, l.richSource, LucideIcons.code),
    ];
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
          color: c.surface2, borderRadius: BorderRadius.circular(Radii.sm)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        for (final (v, label, icon) in options)
          Tooltip(
            message: compact ? label : '',
            child: Semantics(
              selected: v == mode,
              button: true,
              label: label,
              excludeSemantics: true,
              child: HoverBuilder(
                onTap: () => onChanged(v),
                builder: (context, hover, _) => AnimatedContainer(
                  duration: Motion.hover,
                  height: compact ? 22 : null,
                  width: compact ? 26 : null,
                  padding: compact
                      ? EdgeInsets.zero
                      : const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: v == mode ? c.surface : null,
                    borderRadius: BorderRadius.circular(Radii.xs),
                    boxShadow: v == mode ? c.e1 : null,
                  ),
                  child: compact
                      ? Icon(icon,
                          size: 13, color: v == mode ? c.text : c.text3)
                      : Text(label,
                          style: context.texts.label.copyWith(
                              fontSize: 12.5,
                              height: 1.3,
                              color: v == mode ? c.text : c.text2)),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}
