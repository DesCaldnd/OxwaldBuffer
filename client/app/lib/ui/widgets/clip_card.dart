import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../theme/theme.dart';
import '../util/clip_text.dart';
import '../util/format.dart';
import '../util/platform_icon.dart';
import 'app_badge.dart';
import 'app_banner.dart';
import 'app_card.dart';
import 'clip_marks.dart';
import 'icon_btn.dart';
import 'checkerboard_frame.dart';
import 'empty_state.dart';
import 'rich_clip_text.dart';
import 'text_action_chips.dart';

/// «Общий буфер» card (DESIGN.md §4 ClipCard).
///
/// States: text, image, loading ([item] null + [loading]), decrypt error
/// (status decryptFailed), empty ([item] null), new ([highlight]).
///
/// Text clips show action chips (links, phones, one-time codes); HTML and
/// Markdown clips render with a compact «Оформление | Исходник» toggle in
/// the header (Markdown-looking plain text: same toggle, source first).
///
/// Contract v1.2: secret clips are blurred until tapped and carry a
/// «Секрет · 45 с» badge; pinned clips a pin glyph; with [showSignature]
/// the sender-signature badge, and an invalid signature adds a warning
/// banner. [onMore] adds a «…» button (pin / item menu).
class ClipCard extends StatefulWidget {
  const ClipCard({
    super.key,
    required this.item,
    required this.now,
    this.loading = false,
    this.highlight = false,
    this.compact = false,
    this.fromCache = false,
    this.showTitle = true,
    this.maxTextLines = 8,
    this.expand = false,
    this.onTap,
    this.onMore,
    this.showSignature = false,
  });

  final HistoryItem? item;
  final DateTime now;
  final bool loading;

  /// primarySoft background for a freshly received clip (1.5 s, caller
  /// resets it).
  final bool highlight;

  /// Mobile paddings (16) and no «Общий буфер» title.
  final bool compact;

  /// S05d: «из кэша» instead of the sender.
  final bool fromCache;
  final bool showTitle;
  final int maxTextLines;

  /// Fill available height (mobile empty/text states).
  final bool expand;
  final VoidCallback? onTap;

  /// «…» in the header (item menu); hidden when null.
  final VoidCallback? onMore;

  /// Show the sender-signature badge (v1.2 servers).
  final bool showSignature;

  @override
  State<ClipCard> createState() => _ClipCardState();
}

class _ClipCardState extends State<ClipCard> {
  /// User choice for the current clip (null = the format's default).
  RichTextMode? _mode;

  @override
  void didUpdateWidget(ClipCard old) {
    super.didUpdateWidget(old);
    if (old.item?.id != widget.item?.id) _mode = null;
  }

  Widget _fade(Widget child) => ShaderMask(
        shaderCallback: (r) => const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.white, Colors.white, Colors.transparent],
          stops: [0, .75, 1],
        ).createShader(r),
        blendMode: BlendMode.dstIn,
        child: child,
      );

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final compact = w.compact, loading = w.loading, expand = w.expand;
    final c = context.colors;
    final l = context.l10n;
    final pad = EdgeInsets.all(compact ? 16 : 20);
    final it = w.item;

    if (it == null && !loading) {
      final empty = EmptyState(
          icon: LucideIcons.clipboard,
          title: l.clipEmptyTitle,
          body: l.clipEmpty);
      return AppCard(
          child: expand
              ? SizedBox.expand(child: Center(child: empty))
              : Center(child: empty));
    }

    final decryptFailed = it?.status == ClipItemStatus.decryptFailed;
    final busy = loading ||
        it == null ||
        it.status == ClipItemStatus.loading ||
        it.status == ClipItemStatus.encrypted;

    Widget body;
    var presentation = TextPresentation.plain;
    var mode = RichTextMode.source;
    String? actionsText;
    if (busy) {
      body = const _Skeleton();
    } else if (decryptFailed) {
      body = Row(spacing: 10, children: [
        Icon(LucideIcons.triangleAlert, size: 20, color: c.danger),
        Expanded(
            child: Text(l.errorDecrypt,
                style: context.texts.body.copyWith(color: c.danger))),
      ]);
    } else if (it.kind == ClipKind.CLIP_KIND_IMAGE && it.payload != null) {
      body = CheckerboardFrame.image(it.payload!.bytes,
          height: compact ? 300 : 262, semanticLabel: l.clipImage);
    } else {
      final text = it.payload?.text ?? '';
      presentation = presentationOf(clipMime(it), text);
      mode = _mode ?? initialRichMode(presentation);
      actionsText = clipPlainText(it);
      if (mode == RichTextMode.rendered) {
        // Clipped to the text height; never scrolls inside the card.
        final rendered = ClipRect(
          child: SingleChildScrollView(
            physics: const NeverScrollableScrollPhysics(),
            child: RenderedClipText(text: text, format: presentation.format),
          ),
        );
        body = _fade(expand
            ? rendered
            : ConstrainedBox(
                constraints:
                    BoxConstraints(maxHeight: w.maxTextLines * 23.0),
                child: rendered));
      } else {
        final code = looksLikeCode(text);
        body = _fade(Text(text,
            maxLines: w.maxTextLines,
            overflow: TextOverflow.clip,
            style: code
                ? context.texts.mono.copyWith(fontSize: 13, height: 20 / 13)
                : context.texts.body));
      }
    }
    final secret = !busy && it.isSensitive;
    if (secret && !decryptFailed) {
      body = SecretReveal(key: ValueKey('secret-${it.id}'), child: body);
      actionsText = null;
    }
    final sig = !busy && w.showSignature ? it.signature : null;
    final left = secret ? it.expiresAt?.difference(w.now) : null;

    final header = Row(spacing: 10, children: [
      if (w.showTitle && !compact)
        Text(l.clipShared, style: context.texts.titleSm.copyWith(fontSize: 15)),
      if (!busy)
        AppBadge(clipKindLabel(l, it),
            icon: it.kind == ClipKind.CLIP_KIND_IMAGE
                ? LucideIcons.image
                : LucideIcons.type),
      if (!busy && it.pinned) const PinnedMark(),
      if (secret) SecretBadge(left: left),
      ?(sig == null ? null : SignatureBadge(sig)),
      if (presentation.canRender && !secret)
        RichModeToggle(
            compact: true,
            mode: mode,
            onChanged: (m) => setState(() => _mode = m)),
      Expanded(
        child: busy
            ? const SizedBox.shrink()
            : Row(mainAxisAlignment: MainAxisAlignment.end, spacing: 6, children: [
                if (!compact)
                  Icon(platformIcon(it.info.senderPlatform), size: 16, color: c.text2),
                Flexible(
                  child: Text(
                      '${w.fromCache ? l.fromCache : it.senderName} · ${relativeTime(l, it.time, w.now)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.texts.bodySm),
                ),
              ]),
      ),
      if (w.onMore != null && !busy)
        IconBtn(icon: LucideIcons.ellipsis, tooltip: l.more, onPressed: w.onMore),
    ]);

    final footer = Container(
      padding: const EdgeInsets.only(top: 12),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: c.border))),
      child: Row(children: [
        Expanded(
          child: Text(busy ? '' : clipSizeLine(l, it),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.texts.bodySm.copyWith(fontSize: 12, color: c.text3)),
        ),
        if (!busy) ...[
          Icon(LucideIcons.lock, size: 14, color: c.success),
          const SizedBox(width: 5),
          Text(l.clipEpoch(it.epoch),
              style: context.texts.label.copyWith(fontSize: 12, color: c.success)),
        ],
      ]),
    );

    return Semantics(
      container: true,
      label: l.clipShared,
      child: AppCard(
        onTap: w.onTap,
        color: decryptFailed
            ? c.dangerSoft
            : (w.highlight ? c.primarySoft : null),
        padding: pad,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
          spacing: 12,
          children: [
            header,
            if (sig == SignatureStatus.invalid)
              AppBanner(
                  tone: BannerTone.danger,
                  icon: LucideIcons.shieldAlert,
                  title: l.bannerSigInvalid,
                  text: l.bannerSigInvalidHint),
            if (expand) Expanded(child: body) else body,
            if (actionsText != null &&
                cachedTextActions(actionsText).isNotEmpty)
              TextActionChips(text: actionsText, compact: true),
            footer,
          ],
        ),
      ),
    );
  }
}

class _Skeleton extends StatelessWidget {
  const _Skeleton();

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    Widget bar(double f) => FractionallySizedBox(
          widthFactor: f,
          alignment: Alignment.centerLeft,
          child: Container(
            height: 14,
            decoration: BoxDecoration(
                color: c.surface2, borderRadius: BorderRadius.circular(4)),
          ),
        );
    return Semantics(
      label: MaterialLocalizations.of(context).refreshIndicatorSemanticLabel,
      child: Column(spacing: 10, children: [bar(.9), bar(.75), bar(.6), bar(.4)]),
    );
  }
}
