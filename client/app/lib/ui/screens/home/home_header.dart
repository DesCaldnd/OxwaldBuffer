import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../state/providers.dart';
import '../../theme/theme.dart';
import '../../util/format.dart';
import '../../widgets/hover_builder.dart';
import '../../widgets/namespace_avatar.dart';
import '../../widgets/status_pill.dart';
import '../../widgets/toggle_chip.dart';
import '../namespace_switcher/namespace_switcher_sheet.dart';

/// `14:30` of the pause end for the StatusPill.
String? _pausedUntil(WidgetRef ref) {
  final until = ref.watch(settingsProvider.select((s) => s.pausedUntil));
  return until == null ? null : clockTime(until);
}

/// S05 desktop header (`.mhead`): avatar, label, `name @ host`, StatusPill;
/// below — auto-send / auto-receive toggle chips.
class HomeHeader extends ConsumerWidget {
  const HomeHeader({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.texts;
    final l = context.l10n;
    final ns = ref.watch(activeNamespaceProvider);
    final status = ref.watch(uiStatusProvider);
    final settings = ref.watch(settingsProvider);
    final mac = ref.watch(platformServicesProvider).isMac;
    final notifier = ref.read(settingsProvider.notifier);
    final copy = mac ? '⌘C' : 'Ctrl+C';
    final paste = mac ? '⌘V' : 'Ctrl+V';

    return Container(
      padding: const EdgeInsets.fromLTRB(28, 18, 28, 14),
      decoration: BoxDecoration(
          color: c.surface, border: Border(bottom: BorderSide(color: c.border))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Row(spacing: 14, children: [
            if (ns != null) NamespaceAvatar.of(ns, size: AvatarSize.large),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(ns?.label ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.title.copyWith(fontSize: 20, height: 1.2)),
                  if (ns != null)
                    Text('${ns.name} @ ${ns.address}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.mono.copyWith(fontSize: 12, color: c.text3)),
                ],
              ),
            ),
            StatusPill(status: status, pausedUntil: _pausedUntil(ref)),
          ]),
          Padding(
            padding: const EdgeInsets.only(left: 58),
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              ToggleChip(
                  label: l.autoSendChip,
                  hotkey: copy,
                  value: settings.autoSend,
                  onChanged: notifier.setAutoSend),
              ToggleChip(
                  label: l.autoReceiveChip,
                  hotkey: paste,
                  value: settings.autoReceive,
                  onChanged: notifier.setAutoReceive),
            ]),
          ),
        ],
      ),
    );
  }
}

/// S05 compact app bar (`.mtop`): namespace switcher trigger (opens S06)
/// and an icon StatusPill.
class HomeAppBar extends ConsumerWidget {
  const HomeAppBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.texts;
    final ns = ref.watch(activeNamespaceProvider);
    final status = ref.watch(uiStatusProvider);

    return SizedBox(
      height: 60,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 12, 0),
        child: Row(spacing: 10, children: [
          Expanded(
            child: Semantics(
              button: true,
              label: context.l10n.namespaces,
              child: HoverBuilder(
                onTap: () => NamespaceSwitcherSheet.show(context),
                builder: (context, hover, _) => Row(spacing: 10, children: [
                  if (ns != null) NamespaceAvatar.of(ns),
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(mainAxisSize: MainAxisSize.min, spacing: 4, children: [
                          Flexible(
                            child: Text(ns?.label ?? '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: t.titleSm.copyWith(
                                    fontSize: 17, fontWeight: FontWeight.w600)),
                          ),
                          Icon(LucideIcons.chevronsUpDown,
                              size: 16, color: c.text2),
                        ]),
                        if (ns != null)
                          Text('${ns.name} · ${ns.address}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: t.mono.copyWith(fontSize: 11, color: c.text3)),
                      ],
                    ),
                  ),
                ]),
              ),
            ),
          ),
          StatusPill(
              status: status, pausedUntil: _pausedUntil(ref), iconOnly: true),
        ]),
      ),
    );
  }
}
