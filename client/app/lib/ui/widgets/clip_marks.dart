import 'dart:ui' show ImageFilter;

import 'package:buffer_core/buffer_core.dart' show SignatureStatus;
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../l10n/gen/app_localizations.dart';
import '../theme/theme.dart';
import '../util/format.dart';
import 'app_badge.dart';
import 'app_banner.dart';
import 'pill.dart';

/// Label, explanation, icon and tone of a sender signature state
/// (contract v1.2, spec §15.4).
(String, String, IconData, Tone) signatureLook(
        AppLocalizations l, SignatureStatus s) =>
    switch (s) {
      SignatureStatus.verified => (
          l.sigVerified,
          l.sigVerifiedHint,
          LucideIcons.shieldCheck,
          Tone.success
        ),
      SignatureStatus.unverified => (
          l.sigUnverified,
          l.sigUnverifiedHint,
          LucideIcons.shieldQuestion,
          Tone.muted
        ),
      SignatureStatus.invalid => (
          l.sigInvalid,
          l.sigInvalidHint,
          LucideIcons.shieldAlert,
          Tone.danger
        ),
      SignatureStatus.revokedSender => (
          l.sigRevoked,
          l.sigRevokedHint,
          LucideIcons.shieldOff,
          Tone.danger
        ),
      SignatureStatus.missing => (
          l.sigMissing,
          l.sigMissingHint,
          LucideIcons.shieldAlert,
          Tone.danger
        ),
    };

/// Warning banner of content whose signature cannot be trusted (invalid,
/// valid but from a revoked device, or missing from a device with a signing
/// key; spec §15.4); null otherwise.
Widget? signatureBanner(AppLocalizations l, SignatureStatus? s,
        {bool file = false}) =>
    switch (s) {
      SignatureStatus.invalid => AppBanner(
          tone: BannerTone.danger,
          icon: LucideIcons.shieldAlert,
          title: l.bannerSigInvalid,
          text: file ? l.bannerFileSigInvalidHint : l.bannerSigInvalidHint),
      SignatureStatus.revokedSender => AppBanner(
          tone: BannerTone.danger,
          icon: LucideIcons.shieldOff,
          title: l.bannerSigRevoked,
          text: file ? l.bannerFileSigRevokedHint : l.bannerSigRevokedHint),
      SignatureStatus.missing => AppBanner(
          tone: BannerTone.danger,
          icon: LucideIcons.shieldAlert,
          title: l.bannerSigMissing,
          text: file ? l.bannerFileSigMissingHint : l.bannerSigMissingHint),
      _ => null,
    };

/// «Подписано» / «Без подписи» / «Подпись неверна» with an explanation
/// tooltip. [iconOnly]: a 14 px glyph (history rows, file rows).
class SignatureBadge extends StatelessWidget {
  const SignatureBadge(this.status, {super.key, this.iconOnly = false});

  final SignatureStatus status;
  final bool iconOnly;

  @override
  Widget build(BuildContext context) {
    final (label, hint, icon, tone) = signatureLook(context.l10n, status);
    final child = iconOnly
        ? Semantics(
            label: label,
            child: Icon(icon, size: 14, color: tone.fg(context.colors)))
        : AppBadge(label, icon: icon, tone: tone, small: true);
    return Tooltip(message: hint, child: child);
  }
}

/// Lock badge of a secret (sensitive) clip: «Секрет · 45 с» while its
/// expiry is known, with the explanation as tooltip.
class SecretBadge extends StatelessWidget {
  const SecretBadge({super.key, this.left, this.small = true});

  /// Time until the clip disappears (null = unknown).
  final Duration? left;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final t = left;
    final label = t == null
        ? l.secretBadge
        : '${l.secretBadge} · ${formatDurationShort(l, t.inSeconds.clamp(0, 86400))}';
    return Tooltip(
      message: l.secretHint,
      child: AppBadge(label,
          icon: LucideIcons.lockKeyhole, tone: Tone.warning, small: small),
    );
  }
}

/// Pin glyph of a pinned clip (tooltip «Закреплён…»).
class PinnedMark extends StatelessWidget {
  const PinnedMark({super.key, this.size = 14});
  final double size;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: context.l10n.pinnedHint,
        child: Icon(LucideIcons.pin,
            size: size,
            color: context.colors.primary,
            semanticLabel: context.l10n.historyPinned),
      );
}

/// Blurs the content of a secret clip until tapped («Нажмите, чтобы
/// показать»); tapping again hides it. [revealed] starts it open.
class SecretReveal extends StatefulWidget {
  const SecretReveal(
      {super.key, required this.child, this.revealed = false, this.minHeight = 72});

  final Widget child;
  final bool revealed;

  /// Height of the placeholder area when the child is small.
  final double minHeight;

  @override
  State<SecretReveal> createState() => _SecretRevealState();
}

class _SecretRevealState extends State<SecretReveal> {
  late var _shown = widget.revealed;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final l = context.l10n;
    if (_shown) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          widget.child,
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() => _shown = false),
              icon: Icon(LucideIcons.eyeOff, size: 14, color: c.text2),
              label: Text(l.secretHide,
                  style: context.texts.label
                      .copyWith(fontSize: 12.5, color: c.text2)),
            ),
          ),
        ],
      );
    }
    return Semantics(
      button: true,
      label: l.secretReveal,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _shown = true),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: widget.minHeight),
          child: Stack(alignment: Alignment.center, children: [
            // The content is laid out (so the card keeps its size) but only
            // painted blurred; no text is exposed to semantics.
            ClipRect(
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(sigmaX: 9, sigmaY: 9),
                child: ExcludeSemantics(child: widget.child),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: c.surface,
                borderRadius: BorderRadius.circular(Radii.full),
                border: Border.all(color: c.border),
                boxShadow: c.e1,
              ),
              child: Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [
                Icon(LucideIcons.eye, size: 14, color: c.text2),
                Text(l.secretReveal,
                    style: context.texts.label
                        .copyWith(fontSize: 12.5, color: c.text)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}
