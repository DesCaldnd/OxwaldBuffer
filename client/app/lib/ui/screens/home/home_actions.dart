import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../platform/platform_interfaces.dart';
import '../../../state/providers.dart';
import '../../theme/theme.dart';
import '../../util/action_text.dart';
import '../../util/format.dart';
import '../../widgets/action_button.dart';
import '../../widgets/app_dialog.dart';

/// «Вставить» → push the system clipboard, then toast (with retry on error).
Future<void> runPush(BuildContext context, WidgetRef ref) async {
  final r = await ref.read(clipActionsProvider.notifier).push();
  if (!context.mounted) return;
  showResultToast(context, r, onRetry: () => runPush(context, ref));
}

/// «Отправить как секрет» → push the system clipboard as a self-destructing
/// clip (contract v1.2), then toast.
Future<void> runPushSecret(BuildContext context, WidgetRef ref) async {
  final r = await ref.read(clipActionsProvider.notifier).push(secret: true);
  if (!context.mounted) return;
  showResultToast(context, r, onRetry: () => runPushSecret(context, ref));
}

/// Long press / right click on «Вставить»: other ways to send (a bottom
/// sheet on phones, a popup at [at] with a pointer).
Future<void> showPushMenu(BuildContext context, WidgetRef ref,
    {Offset? at}) async {
  final l = context.l10n;
  final ttl = formatDurationShort(
      l, ref.read(settingsProvider).sensitiveLifetime.duration.inSeconds);
  bool? secret;
  if (at == null || context.isCompact) {
    secret = await showAppSheet<bool>(context,
        builder: (ctx) => AppSheet(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                child: Text(l.actionPushSecretHint(ttl),
                    style: ctx.texts.bodySm.copyWith(color: ctx.colors.text3)),
              ),
              SheetAction(
                  icon: LucideIcons.lockKeyhole,
                  label: l.actionPushSecret,
                  onTap: () => Navigator.of(ctx).pop(true)),
            ]));
  } else {
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;
    final c = context.colors;
    secret = await showMenu<bool>(
      context: context,
      position: RelativeRect.fromRect(
          Rect.fromLTWH(at.dx, at.dy, 1, 1), Offset.zero & overlay.size),
      color: c.surface,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Radii.md),
          side: BorderSide(color: c.border)),
      items: [
        PopupMenuItem<bool>(
          value: true,
          child: Row(spacing: 10, children: [
            Icon(LucideIcons.lockKeyhole, size: 16, color: c.text2),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(l.actionPushSecret,
                      style: context.texts.body.copyWith(fontSize: 14)),
                  Text(l.actionPushSecretHint(ttl),
                      style: context.texts.bodySm
                          .copyWith(fontSize: 12, color: c.text3)),
                ],
              ),
            ),
          ]),
        ),
      ],
    );
  }
  if (secret == true && context.mounted) await runPushSecret(context, ref);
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
    // «Отправить как секрет» needs a v1.2 server.
    final secret = enabled && ref.watch(featuresProvider.select((f) => f.v12));
    String? hk(HotkeyAction a) => compact || !platform.isDesktop
        ? null
        : hotkeys[a]?.label(mac: platform.isMac);

    return Row(spacing: compact ? 10 : 14, children: [
      Expanded(
        child: GestureDetector(
          key: const ValueKey('push-menu'),
          onLongPress: secret ? () => showPushMenu(context, ref) : null,
          onSecondaryTapUp: secret
              ? (d) => showPushMenu(context, ref, at: d.globalPosition)
              : null,
          child: Semantics(
            hint: secret ? l.actionPushMore : null,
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
