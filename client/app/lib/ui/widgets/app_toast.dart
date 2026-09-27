import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../theme/theme.dart';

enum ToastKind { success, error, warning, info }

/// Toast body: 44 px, e2, dark background (DESIGN.md §4 Toast).
class AppToast extends StatelessWidget {
  const AppToast({
    super.key,
    required this.text,
    this.kind = ToastKind.success,
    this.icon,
    this.actionLabel,
    this.onAction,
  });

  final String text;
  final ToastKind kind;
  final IconData? icon;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final (ic, color) = switch (kind) {
      ToastKind.success => (LucideIcons.check, c.success),
      ToastKind.error => (LucideIcons.triangleAlert, c.danger),
      ToastKind.warning => (LucideIcons.pause, c.warning),
      ToastKind.info => (LucideIcons.download, c.success),
    };
    return Semantics(
      liveRegion: true,
      container: true,
      child: Material(
        type: MaterialType.transparency,
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: c.toastBg,
            borderRadius: BorderRadius.circular(Radii.md),
            boxShadow: c.e2,
          ),
          child: Row(mainAxisSize: MainAxisSize.min, spacing: 10, children: [
            Icon(icon ?? ic, size: 16, color: color),
            Flexible(
              child: Text(text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.texts.label
                      .copyWith(fontSize: 14, height: 1.2, color: c.toastFg)),
            ),
            if (actionLabel != null)
              GestureDetector(
                onTap: onAction,
                child: Padding(
                  padding: const EdgeInsets.only(left: 2),
                  child: Text(actionLabel!,
                      style: context.texts.label
                          .copyWith(fontSize: 14, color: c.primary)),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

OverlayEntry? _current;
Timer? _timer;

/// Shows a toast at the bottom center of the root overlay for 2.5 s,
/// replacing any visible toast. [bottom] defaults to 24 (desktop) or 160
/// (compact: above the action buttons and bottom navigation).
void showAppToast(
  BuildContext context,
  String text, {
  ToastKind kind = ToastKind.success,
  IconData? icon,
  String? actionLabel,
  VoidCallback? onAction,
  double? bottom,
  Duration duration = Motion.toast,
}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;
  hideAppToast();
  final b = bottom ?? (context.isCompact ? 160.0 : 24.0);
  final entry = OverlayEntry(
    builder: (ctx) => Positioned(
      left: 16,
      right: 16,
      bottom: b + MediaQuery.paddingOf(ctx).bottom,
      child: Center(
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: Motion.clipIn,
          curve: Curves.easeOut,
          builder: (_, v, child) => Opacity(
              opacity: v,
              child: Transform.translate(
                  offset: Offset(0, 8 * (1 - v)), child: child)),
          child: AppToast(
            text: text,
            kind: kind,
            icon: icon,
            actionLabel: actionLabel,
            onAction: onAction == null
                ? null
                : () {
                    hideAppToast();
                    onAction();
                  },
          ),
        ),
      ),
    ),
  );
  _current = entry;
  overlay.insert(entry);
  _timer = Timer(duration, hideAppToast);
}

/// Removes the visible toast (if any).
void hideAppToast() {
  _timer?.cancel();
  _timer = null;
  final e = _current;
  _current = null;
  if (e == null) return;
  if (e.mounted) {
    e.remove();
  } else {
    // Inserted in this frame and not built yet (two toasts in a row):
    // remove it once it is mounted, otherwise it would stay forever.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (e.mounted) e.remove();
    });
  }
}
