import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../state/providers.dart';
import '../../routes.dart';
import '../../theme/theme.dart';
import '../../util/format.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_logo.dart';
import '../../widgets/hover_builder.dart';
import '../../widgets/pill.dart';

/// S01 — first launch, no namespaces: centered 480 px card (medium/expanded)
/// or full screen with the button in the thumb zone (compact).
class WelcomeScreen extends ConsumerWidget {
  const WelcomeScreen({super.key, this.onHowToServer});

  /// «Как поднять свой сервер» (README). Hidden when null.
  final VoidCallback? onHowToServer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final c = context.colors;
    final t = context.texts;
    final compact = context.isCompact;
    final p = ref.watch(platformServicesProvider);
    final mod = p.isMac ? '⌘' : 'Ctrl+';

    void add() => GoRouter.maybeOf(context)?.push(Routes.add);

    final features = compact
        ? [
            (LucideIcons.lock, Tone.success, l.welcomeE2eShort),
            (LucideIcons.image, Tone.muted, l.welcomeMediaShort),
            (LucideIcons.monitorSmartphone, Tone.muted, l.welcomePlatforms),
          ]
        : [
            (LucideIcons.lock, Tone.success, l.welcomeE2e),
            (LucideIcons.image, Tone.muted, l.welcomeMedia),
            (LucideIcons.keyboard, Tone.muted,
                l.welcomeHotkeys('${mod}C', '${mod}V')),
          ];
    final featureList = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: compact ? 16 : 14,
      children: [
        for (final (icon, tone, text) in features)
          Row(spacing: 12, children: [
            ToneIconBox(
                icon: icon,
                tone: tone,
                size: compact ? 36 : 32,
                iconSize: 16,
                radius: 999),
            Expanded(
                child: Text(text,
                    style: t.body.copyWith(fontSize: 14, height: 20 / 14))),
          ]),
      ],
    );
    final heading = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: compact ? 10 : 8,
        children: [
          Text(l.welcomeTitle, style: t.display),
          Text(compact ? l.welcomeBodyShort : l.welcomeBody,
              style: t.body.copyWith(color: c.text2)),
        ]);
    final button = AppButton(
        key: const ValueKey('welcome-add'),
        label: l.addNamespace,
        icon: LucideIcons.plus,
        size: AppButtonSize.full,
        onPressed: add);
    final link = onHowToServer == null
        ? null
        : HoverBuilder(
            onTap: onHowToServer,
            builder: (_, hover, _) => Padding(
              padding: const EdgeInsets.all(6),
              child: Text(
                  compact ? l.howToServer : '${l.howToServer} →',
                  textAlign: TextAlign.center,
                  style: t.label.copyWith(
                      color: c.primary,
                      decoration: hover ? TextDecoration.underline : null)),
            ),
          );

    if (compact) {
      return Scaffold(
        backgroundColor: c.bg,
        body: SafeArea(
          child: Column(children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 40, 24, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 22,
                  children: [
                    const AppLogo(size: 60),
                    heading,
                    Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: featureList),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 12,
                  children: [button, ?link]),
            ),
          ]),
        ),
      );
    }
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      backgroundColor: c.bg,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Container(
            width: 480,
            padding: const EdgeInsets.all(36),
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(Radii.lg),
              border: dark ? Border.all(color: c.border) : null,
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
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 22,
              children: [
                const Align(
                    alignment: Alignment.centerLeft,
                    child: AppLogo(size: 52)),
                heading,
                featureList,
                button,
                ?link,
              ],
            ),
          ),
        ),
      ),
    );
  }
}
