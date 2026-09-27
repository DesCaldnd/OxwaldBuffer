import 'package:buffer_core/buffer_core.dart' show FilesQuota;
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../theme/theme.dart';
import '../util/format.dart';

/// Quota level of [QuotaBar]: < 80 % normal, 80–95 % warning, > 95 % danger.
enum QuotaLevel { normal, warning, danger }

QuotaLevel quotaLevelOf(FilesQuota q) {
  if (q.quotaBytes <= 0) return QuotaLevel.normal;
  final r = q.usedBytes / q.quotaBytes;
  if (r > .95) return QuotaLevel.danger;
  if (r >= .8) return QuotaLevel.warning;
  return QuotaLevel.normal;
}

/// Storage card of S16: `hard-drive` + «Хранилище «Семья»» + «**1,2 ГБ** из
/// 2 ГБ», 4 px progress, caption (desktop only).
class QuotaBar extends StatelessWidget {
  const QuotaBar({
    super.key,
    required this.quota,
    required this.namespace,
    this.caption,
    this.compact = false,
  });

  final FilesQuota quota;
  final String namespace;

  /// «Файлы хранятся 7 дней · до 100 МБ на файл…» (desktop).
  final String? caption;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.texts;
    final l = context.l10n;
    final level = quotaLevelOf(quota);
    final color = switch (level) {
      QuotaLevel.normal => c.primary,
      QuotaLevel.warning => c.warning,
      QuotaLevel.danger => c.danger,
    };
    final value =
        quota.quotaBytes <= 0 ? 0.0 : quota.usedBytes / quota.quotaBytes;
    final label = t.bodySm.copyWith(fontSize: 13, color: c.text2);
    return Container(
      padding: compact
          ? const EdgeInsets.symmetric(horizontal: 14, vertical: 12)
          : const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(Radii.md),
        border: Border.all(color: c.border),
        boxShadow: c.e1,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: compact ? 6 : 8,
        children: [
          Row(spacing: 8, children: [
            Icon(LucideIcons.hardDrive, size: 16, color: c.text2),
            Expanded(
              child: Text(
                  compact ? l.filesStorage : l.filesStorageNs(namespace),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: label),
            ),
            if (quota.quotaBytes > 0)
              Text.rich(
                TextSpan(children: [
                  TextSpan(
                      text: formatBytes(l, quota.usedBytes),
                      style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: level == QuotaLevel.normal ? c.text : color)),
                  TextSpan(
                      text:
                          ' ${l.filesQuotaOf(formatBytes(l, quota.quotaBytes))}'),
                ]),
                style: label,
              ),
          ]),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: value.clamp(0, 1),
              minHeight: 4,
              color: color,
              backgroundColor: c.surface2,
            ),
          ),
          if (!compact && caption != null)
            Text(caption!, style: t.bodySm.copyWith(fontSize: 12, color: c.text3)),
        ],
      ),
    );
  }
}
