import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../ecosystem/buffer_account.dart';
import '../../../state/providers.dart';
import '../../routes.dart';
import '../../theme/theme.dart';
import '../../util/action_text.dart';
import '../../util/format.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/hover_builder.dart';
import '../../widgets/namespace_avatar.dart';
import '../../widgets/namespace_tile.dart';

/// S06 — namespace switcher: bottom sheet (compact, from the app bar) or a
/// 300 px popover next to the rail avatar (medium/expanded).
class NamespaceSwitcherSheet extends ConsumerWidget {
  const NamespaceSwitcherSheet({super.key, this.popover = false, this.router});

  final GoRouter? router;

  /// Popover variant (rail): small avatars, name only, «Добавить».
  final bool popover;

  /// Popover offset from the window's top-left (next to the rail avatar).
  static const popoverOffset = Offset(66, 88);

  static Future<void> show(BuildContext context) {
    final router = GoRouter.maybeOf(context);
    if (context.isCompact) {
      return showAppSheet<void>(
          context, builder: (_) => NamespaceSwitcherSheet(router: router));
    }
    final label = MaterialLocalizations.of(context).modalBarrierDismissLabel;
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: label,
      barrierColor: Colors.transparent,
      transitionDuration: Motion.hover,
      pageBuilder: (ctx, _, _) => Stack(children: [
        Positioned(
          left: popoverOffset.dx,
          top: popoverOffset.dy,
          width: 300,
          child: NamespaceSwitcherSheet(popover: true, router: router),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final c = context.colors;
    final list = ref.watch(namespacesProvider);
    final active = ref.watch(activeNamespaceProvider);
    final needs = ref.watch(needsLoginProvider);
    final online = ref.watch(uiStatusProvider) == UiStatus.online;
    final router = this.router ?? GoRouter.maybeOf(context);

    void select(String id) {
      final nav = Navigator.of(context)..pop();
      if (id == active?.id) return;
      ref.read(namespaceActionsProvider).switchTo(id).then((r) {
        if (!r.ok && nav.mounted) showResultToast(nav.context, r);
      });
    }

    void add() {
      Navigator.of(context).pop();
      router?.push(Routes.add);
    }

    void manage() {
      final ecosystem = ref.read(bufferAccountProvider) != null;
      Navigator.of(context).pop();
      router?.go(ecosystem ? Routes.settings : Routes.devices);
    }

    final tiles = [
      for (final ns in list)
        NamespaceTile(
          key: ValueKey('switch-${ns.id}'),
          namespace: ns,
          active: ns.id == active?.id,
          needsLogin: needs.contains(ns.id),
          online: ns.id == active?.id && online,
          avatarSize: popover ? AvatarSize.small : AvatarSize.medium,
          showHost: !popover,
          padding: popover
              ? const EdgeInsets.symmetric(horizontal: 10, vertical: 8)
              : const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          trailing: !popover && ns.id == active?.id
              ? Icon(LucideIcons.check, size: 20, color: c.primary)
              : null,
          onTap: () => select(ns.id),
        ),
    ];
    final addRow = _AddRow(
        label: popover ? l.addShort : l.addNamespace,
        framed: !popover,
        padding: popover
            ? const EdgeInsets.symmetric(horizontal: 10, vertical: 8)
            : const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        onTap: add);

    if (!popover) {
      return AppSheet(title: l.namespaces, children: [
        ...tiles,
        addRow,
        _ManageRow(label: l.manageNamespaces, onTap: manage),
      ]);
    }
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      type: MaterialType.transparency,
      child: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(Radii.md),
          border: Border.all(color: c.border),
          boxShadow: dark
              ? null
              : const [
                  BoxShadow(
                      color: Color(0x1F12151C),
                      blurRadius: 24,
                      offset: Offset(0, 8)),
                ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
              child: Text(l.namespacesCaption.toUpperCase(),
                  style: context.texts.caption.copyWith(color: c.text3)),
            ),
            ...tiles,
            addRow,
          ],
        ),
      ),
    );
  }
}

/// «+ Добавить неймспейс» (`.addns`): primary text, dashed-look plus box.
class _AddRow extends StatelessWidget {
  const _AddRow(
      {required this.label,
      required this.framed,
      required this.padding,
      required this.onTap});

  final String label;
  final bool framed;
  final EdgeInsets padding;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: HoverBuilder(
        onTap: onTap,
        builder: (_, hover, _) => Container(
          padding: padding,
          decoration: BoxDecoration(
              color: hover ? c.surface2 : null,
              borderRadius: BorderRadius.circular(Radii.md)),
          child: Row(spacing: 10, children: [
            if (framed)
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                      color: c.primary.withValues(alpha: .5), width: 1.5),
                ),
                child: Icon(LucideIcons.plus, size: 16, color: c.primary),
              )
            else
              Icon(LucideIcons.plus, size: 16, color: c.primary),
            Text(label,
                style: context.texts.label
                    .copyWith(fontSize: 14, color: c.primary)),
          ]),
        ),
      ),
    );
  }
}

/// «Управлять неймспейсами ›» (`.navitem`).
class _ManageRow extends StatelessWidget {
  const _ManageRow({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: HoverBuilder(
        onTap: onTap,
        builder: (_, hover, _) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
              color: hover ? c.surface2 : null,
              borderRadius: BorderRadius.circular(10)),
          child: Row(spacing: 10, children: [
            Icon(LucideIcons.settings, size: 20, color: c.text2),
            Expanded(
                child: Text(label,
                    style: context.texts.body.copyWith(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: c.text2))),
            Icon(LucideIcons.chevronRight, size: 16, color: c.text3),
          ]),
        ),
      ),
    );
  }
}
