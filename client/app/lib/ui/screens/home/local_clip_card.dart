import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../state/providers.dart';
import '../../theme/theme.dart';
import '../../util/format.dart';
import '../../util/image_size.dart';
import '../../widgets/app_badge.dart';
import '../../widgets/app_card.dart';
import '../../widgets/pill.dart';

/// «Мой буфер сейчас» (S05 desktop): what the system clipboard holds —
/// kind and first line, «Отправлено» when already pushed.
class LocalClipCard extends ConsumerWidget {
  const LocalClipCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.texts;
    final l = context.l10n;
    final local = ref.watch(localClipboardProvider);
    final p = local.payload;

    final String kind;
    final String line;
    if (local.isEmpty) {
      kind = l.clipKindText.toLowerCase();
      line = local.readError != null
          ? l.toastClipboardReadFailed
          : l.localEmpty;
    } else if (local.concealed) {
      kind = p!.isImage
          ? l.clipKindImage.toLowerCase()
          : l.clipKindText.toLowerCase();
      line = l.localConcealed;
    } else if (p!.isImage) {
      kind = l.clipKindImage.toLowerCase();
      final s = imageSizeOf(p.bytes);
      line = [
        imageFormatLabel(p.mime),
        if (s != null) '${s.$1}×${s.$2}',
        formatBytes(l, p.bytes.length),
      ].join(' · ');
    } else {
      kind = l.clipKindText.toLowerCase();
      line = (p.text ?? '')
          .split('\n')
          .firstWhere((s) => s.trim().isNotEmpty, orElse: () => '')
          .trim();
    }

    return Semantics(
      container: true,
      label: l.clipLocal,
      child: AppCard(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        child: Row(spacing: 12, children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
                color: c.surface2, borderRadius: BorderRadius.circular(9)),
            child: Icon(
                local.concealed && !local.isEmpty
                    ? LucideIcons.lock
                    : p != null && p.isImage
                        ? LucideIcons.image
                        : LucideIcons.clipboard,
                size: 16,
                color: c.text2),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                Text(l.localClipboard(kind),
                    style: t.bodySm.copyWith(fontSize: 12, color: c.text3)),
                Text(line,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.body.copyWith(
                        fontSize: 13,
                        height: 18 / 13,
                        color: local.isEmpty || local.concealed
                            ? c.text3
                            : c.text)),
              ],
            ),
          ),
          if (local.sent && !local.isEmpty)
            AppBadge(l.localSent, icon: LucideIcons.check, tone: Tone.primary),
        ]),
      ),
    );
  }
}
