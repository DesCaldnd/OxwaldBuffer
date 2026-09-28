import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../state/providers.dart';
import '../../theme/theme.dart';
import '../../util/format.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/app_note.dart';
import '../../widgets/fingerprint_box.dart';
import '../../widgets/pill.dart';

/// S03 — TOFU certificate check for a self-signed server (reads
/// `addNamespaceProvider`, calls `.trust()`; «Отмена» → `.back()` by the
/// caller). Dialog on medium/expanded, bottom sheet on compact.
class TofuDialog extends ConsumerWidget {
  const TofuDialog({super.key});

  static const _command =
      'docker compose exec buffer /buffer-server fingerprint';

  /// Resolves true when the server was trusted.
  static Future<bool?> show(BuildContext context) => showAppDialog<bool>(
      context, dismissible: false, builder: (_) => const TofuDialog());

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(addNamespaceProvider);
    final l = context.l10n;
    final c = context.colors;
    final check = s.check;
    final host = check?.address.toString() ?? s.serverInput;
    final size =
        AppDialog.inSheet(context) ? AppButtonSize.full : AppButtonSize.regular;

    Future<void> trust() async {
      final nav = Navigator.of(context);
      await ref.read(addNamespaceProvider.notifier).trust();
      final ok = ref.read(addNamespaceProvider).step == AddStep.password;
      if (nav.mounted) nav.pop(ok);
    }

    return AppDialog(
      width: 500,
      icon: LucideIcons.shieldAlert,
      iconTone: Tone.warning,
      title: l.tofuTitle,
      content: [
        Text.rich(
          _body(l.tofuBody(host), host,
              context.texts.mono.copyWith(
                  fontSize: 13.5, fontWeight: FontWeight.w600, color: c.text),
              context.texts.mono.copyWith(fontSize: 13.5, color: c.text2)),
          style: context.texts.bodySm
              .copyWith(fontSize: 14, height: 1.5, color: c.text2),
        ),
        if (check != null)
          FingerprintBox(label: 'SHA-256', lines: check.fingerprintLines),
        AppNote(icon: LucideIcons.info, text: l.tofuNote),
      ],
      actions: [
        AppButton(
            key: const ValueKey('tofu-cancel'),
            label: l.cancel,
            variant: AppButtonVariant.outline,
            size: size,
            onPressed: s.checking ? null : () => Navigator.of(context).pop(false)),
        AppButton(
            key: const ValueKey('tofu-trust'),
            label: l.tofuTrust,
            size: size,
            loading: s.checking,
            onPressed: check == null ? null : trust),
      ],
    );
  }

  /// Highlights [host] (bold mono) and the fingerprint command (mono).
  static TextSpan _body(
      String text, String host, TextStyle hostStyle, TextStyle cmdStyle) {
    final spans = <InlineSpan>[];
    var rest = text;
    for (final (part, style) in [(host, hostStyle), (_command, cmdStyle)]) {
      final i = part.isEmpty ? -1 : rest.indexOf(part);
      if (i < 0) continue;
      spans
        ..add(TextSpan(text: rest.substring(0, i)))
        ..add(TextSpan(text: part, style: style));
      rest = rest.substring(i + part.length);
    }
    spans.add(TextSpan(text: rest));
    return TextSpan(children: spans);
  }
}
