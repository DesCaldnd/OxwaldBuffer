import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../state/providers.dart';
import '../../theme/theme.dart';
import '../../util/action_text.dart';
import '../../util/format.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_card.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/fingerprint_box.dart';

/// S07 — shown by HomeScreen instead of ClipCard while
/// `waitingForKeyProvider` is true: pulsing key, explanation, this
/// device's fingerprint and «Почему это нужно?».
class WaitingKeyView extends ConsumerWidget {
  const WaitingKeyView({super.key, this.compact = false});

  /// Mobile paddings; the card fills the available height.
  final bool compact;

  static Future<void> showWhy(BuildContext context, WidgetRef ref) =>
      showAppDialog<void>(context, builder: (ctx) {
        final l = ctx.l10n;
        final size =
            AppDialog.inSheet(ctx) ? AppButtonSize.full : AppButtonSize.regular;
        return AppDialog(
          title: l.waitingWhy,
          icon: LucideIcons.keyRound,
          body: l.waitingWhyBody,
          actions: [
            AppButton(
                label: l.close,
                variant: AppButtonVariant.outline,
                size: size,
                onPressed: () => Navigator.of(ctx).pop()),
            AppButton(
                label: l.waitingRequest,
                icon: LucideIcons.refreshCw,
                size: size,
                onPressed: () async {
                  Navigator.of(ctx).pop();
                  final r = await ref.read(deviceActionsProvider).requestKey();
                  if (context.mounted) showResultToast(context, r);
                }),
          ],
        );
      });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.texts;
    final l = context.l10n;
    final ns = ref.watch(activeNamespaceProvider)?.label ?? '';
    final fp = ref.watch(selfFingerprintProvider).valueOrNull;

    final column = Column(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      spacing: 14,
      children: [
        const _PulsingKey(),
        Text(l.waitingTitle,
            textAlign: TextAlign.center,
            style: t.title.copyWith(fontSize: 18)),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Text(l.waitingBody(ns),
              textAlign: TextAlign.center,
              style: t.bodySm.copyWith(fontSize: 14, height: 21 / 14)),
        ),
        if (fp != null) ...[
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(l.waitingFingerprint,
                style: t.bodySm.copyWith(fontSize: 12, color: c.text3)),
          ),
          FingerprintBox(lines: [fp], dense: true),
        ],
        TextButton(
          onPressed: () => showWhy(context, ref),
          style: TextButton.styleFrom(
              foregroundColor: c.primary,
              textStyle: t.label.copyWith(fontSize: 13)),
          child: Text(l.waitingWhy),
        ),
      ],
    );

    final pad = compact
        ? const EdgeInsets.symmetric(horizontal: 20, vertical: 24)
        : const EdgeInsets.all(36);
    return AppCard(
      padding: pad,
      child: compact
          ? SizedBox.expand(
              child: Center(child: SingleChildScrollView(child: column)))
          : Center(child: column),
    );
  }
}

/// `key-round` in a 72 px warningSoft circle with a soft pulse (static when
/// animations are disabled).
class _PulsingKey extends StatefulWidget {
  const _PulsingKey();

  @override
  State<_PulsingKey> createState() => _PulsingKeyState();
}

class _PulsingKeyState extends State<_PulsingKey>
    with SingleTickerProviderStateMixin {
  late final _ctl = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1400));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _ctl.stop();
      _ctl.value = 0;
    } else if (!_ctl.isAnimating) {
      _ctl.repeat();
    }
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Semantics(
      image: true,
      label: context.l10n.statusWaitingKey,
      child: SizedBox(
        width: 96,
        height: 96,
        child: AnimatedBuilder(
          animation: _ctl,
          builder: (context, child) {
            final v = Curves.easeOut.transform(_ctl.value);
            return Stack(alignment: Alignment.center, children: [
              Container(
                width: 72 + 24 * v,
                height: 72 + 24 * v,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: c.warningSoft.withValues(alpha: (1 - v) * .9),
                ),
              ),
              child!,
            ]);
          },
          child: Container(
            width: 72,
            height: 72,
            decoration:
                BoxDecoration(color: c.warningSoft, shape: BoxShape.circle),
            child: Icon(LucideIcons.keyRound, size: 24, color: c.warning),
          ),
        ),
      ),
    );
  }
}
