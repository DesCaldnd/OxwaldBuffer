import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../routes.dart';
import '../../theme/theme.dart';
import '../../util/format.dart';
import '../../widgets/widgets.dart';

/// Desktop page header (`.mhead`) used by S10–S12: optional leading
/// (avatar), title, subtitle (mono by default), trailing (StatusPill).
class PageHeader extends StatelessWidget {
  const PageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.monoSubtitle = true,
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final bool monoSubtitle;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.texts;
    return Container(
      padding: const EdgeInsets.fromLTRB(28, 18, 28, 14),
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(bottom: BorderSide(color: c.border)),
      ),
      child: Row(spacing: 14, children: [
        ?leading,
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Semantics(
                header: true,
                child: Text(title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.title.copyWith(height: 1.2)),
              ),
              if (subtitle != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: monoSubtitle
                          ? t.mono.copyWith(fontSize: 12, color: c.text3)
                          : t.bodySm.copyWith(fontSize: 12, color: c.text3)),
                ),
            ],
          ),
        ),
        ?trailing,
      ]),
    );
  }
}

/// Compact large title (`.mtitle`), optional trailing.
class CompactTitle extends StatelessWidget {
  const CompactTitle(this.title, {super.key, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
        child: Row(children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(title,
                  style: context.texts.display
                      .copyWith(fontSize: 22, height: 28 / 22)),
            ),
          ),
          ?trailing,
        ]),
      );
}

/// Compact back bar (`.mback`): back button + title.
class CompactBackBar extends StatelessWidget {
  const CompactBackBar(this.title, {super.key, this.onBack});

  final String title;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 56,
        child: Row(children: [
          const SizedBox(width: 4),
          IconBtn(
            icon: LucideIcons.arrowLeft,
            tooltip: context.l10n.back,
            onPressed: onBack ??
                () {
                  final r = GoRouter.maybeOf(context);
                  if (r == null) return;
                  if (r.canPop()) {
                    r.pop();
                  } else {
                    r.go(Routes.settings);
                  }
                },
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.texts.titleSm.copyWith(fontSize: 17)),
          ),
        ]),
      );
}
