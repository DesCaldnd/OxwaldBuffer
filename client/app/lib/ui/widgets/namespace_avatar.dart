import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../theme/theme.dart';

enum AvatarSize { small, medium, large }

/// Status marker at the bottom-right of the avatar.
enum AvatarBadge { none, online, offline, warning, needsLogin }

/// Rounded square in the namespace color with 1–2 letters (DESIGN.md §4).
class NamespaceAvatar extends StatelessWidget {
  const NamespaceAvatar({
    super.key,
    required this.initials,
    required this.color,
    this.size = AvatarSize.medium,
    this.badge = AvatarBadge.none,
    this.active = false,
  });

  NamespaceAvatar.of(
    NamespaceConfig ns, {
    super.key,
    this.size = AvatarSize.medium,
    this.badge = AvatarBadge.none,
    this.active = false,
  })  : initials = ns.initials,
        color = ns.color;

  final String initials;
  final NamespaceColor color;
  final AvatarSize size;
  final AvatarBadge badge;

  /// 2 px primary ring.
  final bool active;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final (dim, radius, font) = switch (size) {
      AvatarSize.small => (26.0, 8.0, 11.0),
      AvatarSize.medium => (32.0, 9.0, 13.0),
      AvatarSize.large => (40.0, 12.0, 16.0),
    };
    Widget box = Container(
      width: dim,
      height: dim,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: c.namespace(color),
        borderRadius: BorderRadius.circular(radius),
      ),
      child: Text(initials,
          style: context.texts.label.copyWith(
              color: Colors.white, fontSize: font, height: 1, fontWeight: FontWeight.w700)),
    );
    if (active) {
      box = Container(
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          border: Border.all(color: c.primary, width: 2),
          borderRadius: BorderRadius.circular(radius + 4),
        ),
        child: box,
      );
    }
    if (badge == AvatarBadge.none) return box;
    final Widget marker = badge == AvatarBadge.needsLogin
        ? Positioned(
            right: -5,
            bottom: -5,
            child: Container(
              width: 17,
              height: 17,
              decoration: BoxDecoration(
                  color: c.surface,
                  shape: BoxShape.circle,
                  border: Border.all(color: c.border)),
              child: Icon(LucideIcons.lock, size: 10, color: c.text2),
            ))
        : Positioned(
            right: -3,
            bottom: -3,
            child: Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(
                color: switch (badge) {
                  AvatarBadge.online => c.success,
                  AvatarBadge.warning => c.warning,
                  _ => c.text3,
                },
                shape: BoxShape.circle,
                border: Border.all(color: c.surface, width: 2.5),
              ),
            ));
    return Stack(clipBehavior: Clip.none, children: [box, marker]);
  }
}
