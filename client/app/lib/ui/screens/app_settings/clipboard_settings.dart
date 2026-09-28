import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../state/providers.dart';
import '../../theme/theme.dart';
import '../../util/format.dart';
import '../../widgets/widgets.dart';
import 'settings_rows.dart';

/// «Отправлять форматированный текст (HTML)» (default on).
class SendRichTextRow extends ConsumerWidget {
  const SendRichTextRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    return SwitchRow(
        icon: LucideIcons.type,
        title: l.setSendRichText,
        subtitle: l.setSendRichTextHint,
        value: ref.watch(settingsProvider.select((s) => s.sendRichText)),
        onChanged: ref.read(settingsProvider.notifier).setSendRichText);
  }
}

/// A row with a segmented control: trailing on wide layouts, below the
/// title on phones (four options do not fit next to a long title).
class _SegmentRow extends StatelessWidget {
  const _SegmentRow(
      {required this.icon, required this.title, required this.control});

  final IconData icon;
  final String title;
  final Widget control;

  @override
  Widget build(BuildContext context) {
    if (!context.isCompact) {
      return SettingsRow(icon: icon, title: title, trailing: control);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        SettingsRow(icon: icon, title: title),
        Padding(
          padding: const EdgeInsets.fromLTRB(60, 0, 16, 12),
          child: Align(alignment: Alignment.centerLeft, child: control),
        ),
      ],
    );
  }
}

/// «Время жизни секретного клипа» [30 с | 1 мин | 5 мин | 15 мин].
class SecretLifetimeRow extends ConsumerWidget {
  const SecretLifetimeRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    return _SegmentRow(
      icon: LucideIcons.timer,
      title: l.setSecretLifetime,
      control: Segmented<SensitiveLifetime>(
        options: [
          for (final v in SensitiveLifetime.values)
            (v, formatDurationShort(l, v.duration.inSeconds)),
        ],
        value: ref.watch(settingsProvider.select((s) => s.sensitiveLifetime)),
        onChanged: ref.read(settingsProvider.notifier).setSensitiveLifetime,
      ),
    );
  }
}

/// «Очищать буфер после секрета через» [15 с | 30 с | 1 мин | 2 мин]
/// (received secret clips; capped by their expiry).
class ClearClipboardRow extends ConsumerWidget {
  const ClearClipboardRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    return _SegmentRow(
      icon: LucideIcons.eraser,
      title: l.setClearClipboardAfter,
      control: Segmented<ClipboardClearDelay>(
        options: [
          for (final v in ClipboardClearDelay.values)
            (v, formatDurationShort(l, v.duration.inSeconds)),
        ],
        value:
            ref.watch(settingsProvider.select((s) => s.clipboardClearDelay)),
        onChanged: ref.read(settingsProvider.notifier).setClipboardClearDelay,
      ),
    );
  }
}

/// «Отправлять как самоуничтожающийся» — only while «Не отправлять
/// содержимое менеджеров паролей» is off (desktop auto-send).
class SendConcealedAsSecretRow extends ConsumerWidget {
  const SendConcealedAsSecretRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    return SwitchRow(
        icon: LucideIcons.lockKeyhole,
        title: l.setSendConcealedAsSecret,
        subtitle: l.setSendConcealedAsSecretHint,
        value: ref
            .watch(settingsProvider.select((s) => s.sendConcealedAsSensitive)),
        onChanged:
            ref.read(settingsProvider.notifier).setSendConcealedAsSensitive);
  }
}

/// Phone / tablet S12 group «Буфер обмена»: rich text, password-manager
/// content as secret («Вставить» of a clip marked sensitive), secret
/// lifetime and the clipboard clear delay (desktop: «Синхронизация»).
class ClipboardSettingsGroup extends StatelessWidget {
  const ClipboardSettingsGroup({super.key});

  @override
  Widget build(BuildContext context) =>
      SettingsGroup(title: context.l10n.setClipboard, children: const [
        SendRichTextRow(),
        SendConcealedAsSecretRow(),
        SecretLifetimeRow(),
        ClearClipboardRow(),
      ]);
}
