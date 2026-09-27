import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../platform/platform_interfaces.dart';
import '../../../state/providers.dart';
import '../../util/action_text.dart';
import '../../util/format.dart';
import '../../widgets/action_button.dart';

/// «Вставить» → push the system clipboard, then toast (with retry on error).
Future<void> runPush(BuildContext context, WidgetRef ref) async {
  final r = await ref.read(clipActionsProvider.notifier).push();
  if (!context.mounted) return;
  showResultToast(context, r, onRetry: () => runPush(context, ref));
}

/// «Скопировать» → pull [clipId] (or the current clip) into the system
/// clipboard, then toast.
Future<void> runPull(BuildContext context, WidgetRef ref,
    [String? clipId]) async {
  final r = await ref.read(clipActionsProvider.notifier).pull(clipId);
  if (!context.mounted) return;
  showResultToast(context, r, onRetry: () => runPull(context, ref, clipId));
}

/// The two main ActionButtons of S05/S07 side by side.
class HomeActions extends ConsumerWidget {
  const HomeActions({super.key, required this.compact});

  /// 64 px mobile buttons without hotkeys.
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final phase = ref.watch(clipActionsProvider);
    final enabled = ref.watch(actionsEnabledProvider);
    final hasClip = ref.watch(currentClipProvider) != null;
    final platform = ref.watch(platformServicesProvider);
    final hotkeys = ref.watch(settingsProvider.select((s) => s.hotkeys));
    String? hk(HotkeyAction a) => compact || !platform.isDesktop
        ? null
        : hotkeys[a]?.label(mac: platform.isMac);

    return Row(spacing: compact ? 10 : 14, children: [
      Expanded(
        child: ActionButton.push(
          label: l.actionPush,
          hint: compact ? l.actionPushHintShort : l.actionPushHint,
          busyLabel: l.actionPushing,
          hotkey: hk(HotkeyAction.push),
          phase: phase.push,
          compact: compact,
          onPressed: enabled ? () => runPush(context, ref) : null,
        ),
      ),
      Expanded(
        child: ActionButton.pull(
          label: l.actionPull,
          hint: l.actionPullHint,
          busyLabel: l.actionPulling,
          hotkey: hk(HotkeyAction.pull),
          phase: phase.pull,
          compact: compact,
          onPressed: enabled && hasClip ? () => runPull(context, ref) : null,
        ),
      ),
    ]);
  }
}
