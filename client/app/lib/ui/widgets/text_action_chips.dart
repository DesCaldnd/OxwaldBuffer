import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../state/providers.dart';
import '../theme/theme.dart';
import '../util/action_text.dart';
import '../util/format.dart';
import 'hover_builder.dart';

/// Detected actions of [text], cached for the last text (cards rebuild on
/// every clock tick; detection scans up to 64 KiB).
List<TextAction> cachedTextActions(String text) {
  if (!identical(text, _lastText) && text != _lastText) {
    // Computed before the cache is updated: a failure must never leave the
    // previous clip's actions attached to this text.
    List<TextAction> actions;
    try {
      actions = detectTextActions(text);
    } on Object catch (e) {
      debugPrint('text action detection failed: $e');
      actions = const [];
    }
    _lastText = text;
    _lastActions = actions;
  }
  return _lastActions;
}

String? _lastText;
List<TextAction> _lastActions = const [];

/// One chip: what it does and how it looks.
class TextActionChipSpec {
  const TextActionChipSpec(this.action, this.icon, this.label,
      {this.copy = false});
  final TextAction action;
  final IconData icon;
  final String label;

  /// «Скопировать номер» (copy instead of the primary action).
  final bool copy;
}

/// Chips for [actions]: «Открыть ссылку» (host when there are several),
/// «Позвонить» + «Скопировать номер» (call only where a dialer is likely:
/// mobile and macOS), «Скопировать код 482913».
List<TextActionChipSpec> textActionChipSpecs(
    AppLocalizations l, List<TextAction> actions,
    {required bool canCall}) {
  final links = actions.where((a) => a.kind == TextActionKind.url).length;
  final phones = actions.where((a) => a.kind == TextActionKind.phone).length;
  return [
    for (final a in actions)
      ...switch (a.kind) {
        TextActionKind.url => [
            TextActionChipSpec(
                a,
                LucideIcons.externalLink,
                links > 1
                    ? l.textActionOpenHost(Uri.parse(a.value).host)
                    : l.textActionOpenLink),
          ],
        TextActionKind.phone => [
            if (canCall)
              TextActionChipSpec(
                  a,
                  LucideIcons.phone,
                  phones > 1
                      ? l.textActionCallNumber(a.value)
                      : l.textActionCall),
            TextActionChipSpec(
                a,
                LucideIcons.copy,
                phones > 1 && !canCall
                    ? '${l.textActionCopyNumber} ${a.value}'
                    : l.textActionCopyNumber,
                copy: true),
          ],
        TextActionKind.code => [
            TextActionChipSpec(
                a, LucideIcons.keyRound, l.textActionCopyCode(a.value)),
          ],
      },
  ];
}

/// Runs [spec] and shows a toast for copies and failures.
Future<void> runTextActionChip(
    BuildContext context, WidgetRef ref, TextActionChipSpec spec) async {
  final runner = ref.read(textActionRunnerProvider);
  final r = spec.copy
      ? await runner.copy(spec.action)
      : await runner.primary(spec.action);
  if (!context.mounted) return;
  if (r.message != ActionMessage.opened) showResultToast(context, r);
}

/// Action chips under a text clip (home card, S09): links, phone numbers,
/// one-time codes found in [text]. Nothing when there are none.
class TextActionChips extends ConsumerWidget {
  const TextActionChips({super.key, required this.text, this.compact = false});

  final String text;

  /// Smaller chips (cards).
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final actions = cachedTextActions(text);
    if (actions.isEmpty) return const SizedBox.shrink();
    final p = ref.watch(platformServicesProvider);
    final specs = textActionChipSpecs(context.l10n, actions,
        canCall: !p.isDesktop || p.isMac);
    return Wrap(spacing: 8, runSpacing: 8, children: [
      for (final s in specs)
        TextActionChip(
            spec: s,
            compact: compact,
            onTap: () => runTextActionChip(context, ref, s)),
    ]);
  }
}

/// Tonal chip (`primarySoft`), 32 px (28 compact), radius full.
class TextActionChip extends StatelessWidget {
  const TextActionChip(
      {super.key, required this.spec, required this.onTap, this.compact = false});

  final TextActionChipSpec spec;
  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Semantics(
      button: true,
      label: spec.label,
      excludeSemantics: true,
      child: HoverBuilder(
        onTap: onTap,
        builder: (context, hover, _) => AnimatedContainer(
          duration: Motion.hover,
          height: compact ? 28 : 32,
          padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 12),
          decoration: BoxDecoration(
            color: hover
                ? Color.alphaBlend(c.onPrimarySoft.withValues(alpha: .08),
                    c.primarySoft)
                : c.primarySoft,
            borderRadius: BorderRadius.circular(Radii.full),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [
            Icon(spec.icon, size: 14, color: c.onPrimarySoft),
            Flexible(
              child: Text(spec.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.texts.label.copyWith(
                      fontSize: compact ? 12 : 12.5,
                      height: 1.2,
                      color: c.onPrimarySoft)),
            ),
          ]),
        ),
      ),
    );
  }
}
