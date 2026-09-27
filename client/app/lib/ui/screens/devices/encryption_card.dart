import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../theme/theme.dart';
import '../../util/format.dart';
import '../../widgets/widgets.dart';

/// «12 сент.» — short day + month in the current locale.
String shortDate(BuildContext context, DateTime t) =>
    DateFormat.MMMd(Localizations.localeOf(context).toLanguageTag())
        .format(t.toLocal());

/// S10 «Шифрование» card: shield, AES-256-GCM, key epoch, last rotation,
/// «Сменить ключ». Compact: short texts, whole card tappable (chevron).
class EncryptionCard extends StatelessWidget {
  const EncryptionCard({
    super.key,
    required this.epoch,
    this.rotatedAt,
    required this.compact,
    this.rotating = false,
    this.onRotate,
  });

  final int epoch;
  final DateTime? rotatedAt;
  final bool compact;
  final bool rotating;
  final VoidCallback? onRotate;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.texts;
    final l = context.l10n;
    final date = rotatedAt == null ? null : shortDate(context, rotatedAt!);
    final String sub;
    if (compact) {
      sub = date == null ? l.encEpoch(epoch) : l.s10EpochShort(epoch, date);
    } else {
      sub = date == null ? l.encEpoch(epoch) : l.encEpochRotated(epoch, date);
    }
    final body = Row(spacing: compact ? 12 : 14, children: [
      ToneIconBox(
          icon: LucideIcons.shieldCheck,
          tone: Tone.success,
          size: compact ? 40 : 44,
          iconSize: compact ? 20 : 24,
          radius: 12),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(compact ? l.encTitleShort : l.encTitle,
                style: t.titleSm.copyWith(
                    fontSize: compact ? 14 : 15, height: 20 / 15)),
            const SizedBox(height: 2),
            Text(sub,
                style: t.bodySm
                    .copyWith(fontSize: compact ? 12 : 13, color: c.text2)),
          ],
        ),
      ),
      if (compact)
        rotating
            ? const AppSpinner(size: 16)
            : Icon(LucideIcons.refreshCw, size: 16, color: c.text3)
      else
        AppButton(
          label: l.rotateKey,
          icon: LucideIcons.refreshCw,
          variant: AppButtonVariant.outline,
          loading: rotating,
          onPressed: onRotate,
        ),
    ]);
    return AppCard(
      padding: compact
          ? const EdgeInsets.symmetric(horizontal: 16, vertical: 14)
          : const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      onTap: compact && !rotating ? onRotate : null,
      child: Semantics(
        button: compact,
        label: compact ? l.rotateKey : null,
        child: body,
      ),
    );
  }
}
