import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../theme/theme.dart';
import '../util/clip_text.dart';
import '../util/format.dart';
import '../util/platform_icon.dart';
import 'app_badge.dart';
import 'app_card.dart';
import 'checkerboard_frame.dart';
import 'empty_state.dart';

/// «Общий буфер» card (DESIGN.md §4 ClipCard).
///
/// States: text, image, loading ([item] null + [loading]), decrypt error
/// (status decryptFailed), empty ([item] null), new ([highlight]).
class ClipCard extends StatelessWidget {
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

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final l = context.l10n;
    final pad = EdgeInsets.all(compact ? 16 : 20);
    final it = item;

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
      final code = looksLikeCode(text);
      body = ShaderMask(
        shaderCallback: (r) => const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.white, Colors.white, Colors.transparent],
          stops: [0, .75, 1],
        ).createShader(r),
        blendMode: BlendMode.dstIn,
        child: Text(text,
            maxLines: maxTextLines,
            overflow: TextOverflow.clip,
            style: code
                ? context.texts.mono.copyWith(fontSize: 13, height: 20 / 13)
                : context.texts.body),
      );
    }

    final header = Row(spacing: 10, children: [
      if (showTitle && !compact)
        Text(l.clipShared, style: context.texts.titleSm.copyWith(fontSize: 15)),
      if (!busy)
        AppBadge(
            it.kind == ClipKind.CLIP_KIND_IMAGE ? l.clipKindImage : l.clipKindText,
            icon: it.kind == ClipKind.CLIP_KIND_IMAGE
                ? LucideIcons.image
                : LucideIcons.type),
      Expanded(
        child: busy
            ? const SizedBox.shrink()
            : Row(mainAxisAlignment: MainAxisAlignment.end, spacing: 6, children: [
                if (!compact)
                  Icon(platformIcon(it.info.senderPlatform), size: 16, color: c.text2),
                Flexible(
                  child: Text(
                      '${fromCache ? l.fromCache : it.senderName} · ${relativeTime(l, it.time, now)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.texts.bodySm),
                ),
              ]),
      ),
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
        onTap: onTap,
        color: decryptFailed ? c.dangerSoft : (highlight ? c.primarySoft : null),
        padding: pad,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
          spacing: 12,
          children: [
            header,
            if (expand) Expanded(child: body) else body,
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
