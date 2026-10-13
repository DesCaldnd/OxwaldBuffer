import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../theme/theme.dart';
import '../util/clip_text.dart';
import '../util/format.dart';
import '../util/sized_image.dart';
import 'app_badge.dart';
import 'clip_marks.dart';
import 'hover_builder.dart';
import 'icon_btn.dart';
import 'pill.dart';

/// History entry (DESIGN.md §4 HistoryTile).
///
/// States: default, hover (copy + «…» appear), [current] («Сейчас в
/// общем»), uploading (2 px progress), upload failed (danger + retry).
/// Contract v1.2: pin glyph for pinned clips, «Секрет» badge and a lock
/// instead of the thumbnail for secret clips, signature glyph when
/// [showSignature].
class HistoryTile extends StatelessWidget {
  const HistoryTile({
    super.key,
    required this.item,
    this.current = false,
    this.onTap,
    this.onCopy,
    this.onMore,
    this.onRetry,
    this.alwaysShowActions = false,
    this.forceHover = false,
    this.hoverActions = const [],
    this.showSignature = false,
  });

  final HistoryItem item;
  final bool current;
  final VoidCallback? onTap, onCopy, onMore, onRetry;

  /// Mobile: copy button always visible (no hover).
  final bool alwaysShowActions;

  /// Goldens: render hover state.
  final bool forceHover;

  /// Extra buttons shown on hover only (desktop), before «Скопировать»:
  /// e.g. «Открыть ссылку» / «Скопировать код» of a text clip.
  final List<Widget> hoverActions;

  /// Show the sender-signature glyph (v1.2 servers).
  final bool showSignature;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.texts;
    final l = context.l10n;
    final failed = item.status == ClipItemStatus.uploadFailed;
    final uploading = item.status == ClipItemStatus.uploading;
    final decryptFailed = item.status == ClipItemStatus.decryptFailed;
    final image = item.kind == ClipKind.CLIP_KIND_IMAGE;
    final secret = item.isSensitive;
    final sig = showSignature ? item.signature : null;
    final meta = failed
        ? l.historyUploadFailed
        : '${item.senderName} · ${clockTime(item.time)}';

    return Semantics(
      button: onTap != null,
      label: clipPreview(l, item),
      child: HoverBuilder(
        onTap: onTap,
        forceHover: forceHover,
        builder: (context, hover, _) {
          final showActions = hover || alwaysShowActions;
          final thumb = Container(
            width: 40,
            height: 40,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: failed || decryptFailed
                  ? c.dangerSoft
                  : (hover ? c.surface : c.surface2),
              borderRadius: BorderRadius.circular(9),
            ),
            child: image && item.payload != null && !secret
                ? Image(
                    image: sizedMemoryImage(item.payload!.bytes,
                        width: 40,
                        height: 40,
                        devicePixelRatio:
                            MediaQuery.devicePixelRatioOf(context),
                        cover: true),
                    fit: BoxFit.cover,
                    gaplessPlayback: true)
                : Icon(
                    decryptFailed
                        ? LucideIcons.triangleAlert
                        : (secret
                            ? LucideIcons.lockKeyhole
                            : (image ? LucideIcons.image : LucideIcons.type)),
                    size: 16,
                    color: failed || decryptFailed ? c.danger : c.text2),
          );
          return AnimatedContainer(
            duration: Motion.hover,
            margin: const EdgeInsets.symmetric(horizontal: 6),
            decoration: BoxDecoration(
              color: hover ? c.surface2 : null,
              borderRadius: BorderRadius.circular(Radii.md),
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(children: [
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Row(spacing: 12, children: [
                  thumb,
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(clipPreview(l, item),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: t.body.copyWith(
                                fontSize: 14,
                                height: 20 / 14,
                                color: decryptFailed ? c.danger : c.text)),
                        const SizedBox(height: 2),
                        Row(children: [
                          if (item.pinned) ...[
                            const PinnedMark(size: 12),
                            const SizedBox(width: 4),
                          ],
                          Flexible(
                            child: Text(meta,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: t.bodySm.copyWith(
                                    fontSize: 12,
                                    height: 16 / 12,
                                    color: failed ? c.danger : c.text3)),
                          ),
                          if (current) ...[
                            const SizedBox(width: 6),
                            AppBadge(l.historyCurrent,
                                tone: Tone.primary, small: true),
                          ],
                          if (secret) ...[
                            const SizedBox(width: 6),
                            const SecretBadge(),
                          ],
                          if (sig != null) ...[
                            const SizedBox(width: 6),
                            SignatureBadge(sig, iconOnly: true),
                          ],
                        ]),
                      ],
                    ),
                  ),
                  if (failed && onRetry != null)
                    IconBtn(
                        icon: LucideIcons.refreshCw,
                        tooltip: l.retry,
                        color: c.danger,
                        onPressed: onRetry)
                  else if (showActions) ...[
                    if (hover && !alwaysShowActions) ...hoverActions,
                    if (onCopy != null)
                      IconBtn(
                          icon: LucideIcons.download,
                          tooltip: l.historyCopy,
                          bordered: true,
                          onPressed: onCopy),
                    if (onMore != null && !alwaysShowActions)
                      IconBtn(
                          icon: LucideIcons.ellipsis,
                          tooltip: l.more,
                          onPressed: onMore),
                  ],
                ]),
              ),
              if (uploading)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: LinearProgressIndicator(
                    minHeight: 2,
                    value: MediaQuery.disableAnimationsOf(context) ? .6 : null,
                    color: c.primary,
                    backgroundColor: Colors.transparent,
                  ),
                ),
            ]),
          );
        },
      ),
    );
  }
}
