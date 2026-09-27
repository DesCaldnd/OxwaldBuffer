import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';

import '../theme/theme.dart';
import '../util/format.dart';
import 'hover_builder.dart';
import 'namespace_avatar.dart';

/// Namespace row: avatar + label + `name · host` (DESIGN.md §4).
class NamespaceTile extends StatelessWidget {
  const NamespaceTile({
    super.key,
    required this.namespace,
    this.active = false,
    this.needsLogin = false,
    this.online = false,
    this.trailing,
    this.onTap,
    this.avatarSize = AvatarSize.medium,
    this.showHost = true,
    this.padding = const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
  });

  final NamespaceConfig namespace;
  final bool active, needsLogin;

  /// Dot color for sessions that are live (green) vs idle (grey).
  final bool online;
  final Widget? trailing;
  final VoidCallback? onTap;
  final AvatarSize avatarSize;

  /// false → subtitle is only the name (rail popover).
  final bool showHost;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.texts;
    final subtitle = needsLogin
        ? Text(context.l10n.statusNeedsLogin,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.bodySm.copyWith(fontSize: 12, height: 1.35, color: c.warning))
        : Text(showHost ? namespace.subtitle : namespace.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.mono.copyWith(fontSize: 11.5, height: 1.4, color: c.text3));
    return Semantics(
      button: onTap != null,
      selected: active,
      label: namespace.label,
      child: HoverBuilder(
        onTap: onTap,
        builder: (context, hover, _) => AnimatedContainer(
          duration: Motion.hover,
          padding: padding,
          decoration: BoxDecoration(
            color: active ? c.primarySoft : (hover ? c.surface2 : null),
            borderRadius: BorderRadius.circular(Radii.md),
          ),
          child: Row(spacing: 10, children: [
            NamespaceAvatar.of(namespace,
                size: avatarSize,
                badge: needsLogin
                    ? AvatarBadge.needsLogin
                    : (online ? AvatarBadge.online : AvatarBadge.offline)),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(namespace.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.titleSm.copyWith(
                            fontSize: 14,
                            height: 20 / 14,
                            color: active ? c.onPrimarySoft : c.text)),
                    subtitle,
                  ]),
            ),
            ?trailing,
          ]),
        ),
      ),
    );
  }
}
