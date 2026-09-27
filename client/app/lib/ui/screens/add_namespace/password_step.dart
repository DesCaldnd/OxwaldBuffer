import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../l10n/gen/app_localizations.dart';
import '../../../state/providers.dart';
import '../../theme/theme.dart';
import '../../util/format.dart';
import '../../widgets/app_banner.dart';
import '../../widgets/app_note.dart';
import '../../widgets/app_text_field.dart';
import '../../widgets/namespace_avatar.dart';
import '../../widgets/pill.dart';
import 'countdown.dart';
import 'server_step.dart';

/// «Вычисляем ключ (Argon2id)…» / «Вход…» / «Получаем ключ шифрования…».
String loginPhaseText(AppLocalizations l, LoginPhase p) => switch (p) {
      LoginPhase.derivingKey => l.phaseDeriving,
      LoginPhase.loggingIn => l.phaseLoggingIn,
      LoginPhase.fetchingKey => l.phaseFetchingKey,
    };

/// S04a: phase text, `n / 3` and a linear progress bar.
class LoginProgress extends StatelessWidget {
  const LoginProgress({super.key, required this.phase});
  final LoginPhase phase;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final n = phase.index + 1;
    final total = LoginPhase.values.length;
    final style = context.texts.bodySm.copyWith(color: c.text2);
    return Semantics(
      liveRegion: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Row(children: [
            Expanded(child: Text(loginPhaseText(context.l10n, phase), style: style)),
            Text('$n / $total', style: style),
          ]),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: (n - .4) / total,
              minHeight: 4,
              color: c.primary,
              backgroundColor: c.surface2,
            ),
          ),
        ],
      ),
    );
  }
}

/// Rate-limit banner «Слишком много попыток. Повторите через 0:42».
class RateLimitBanner extends StatelessWidget {
  const RateLimitBanner({super.key, required this.remaining});
  final int remaining;

  @override
  Widget build(BuildContext context) => AppBanner(
      tone: BannerTone.danger,
      icon: LucideIcons.triangleAlert,
      title: context.l10n.tooManyAttempts,
      text: context.l10n.retryIn(formatCountdown(remaining)));
}

/// S04 summary: avatar + label + `family @ host:port` + «TLS».
class NamespaceSummary extends StatelessWidget {
  const NamespaceSummary({super.key, required this.state});
  final AddNamespaceState state;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final s = state;
    final check = s.check;
    final name = check?.namespace ?? s.namespace;
    final label = s.label.trim().isEmpty ? name : s.label.trim();
    final cfg = NamespaceConfig(
        id: '',
        address: check?.address ?? const ServerAddress('localhost', 7443),
        name: name,
        label: label,
        color: s.effectiveColor);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
          color: c.surface2, borderRadius: BorderRadius.circular(Radii.md)),
      child: Row(spacing: 12, children: [
        NamespaceAvatar.of(cfg),
        Expanded(
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.texts.body
                        .copyWith(fontWeight: FontWeight.w600, color: c.text)),
                Text(s.summary,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.texts.mono
                        .copyWith(fontSize: 12, color: c.text3)),
              ]),
        ),
        const Pill(
            tone: Tone.success,
            leading: Icon(LucideIcons.shieldCheck),
            label: 'TLS'),
      ]),
    );
  }
}

/// S04 — step 2 «Пароль» (+ S04a progress, S04b errors).
List<Widget> passwordFields(BuildContext context, AddNamespaceState s,
    AddForm form, AddNamespaceController ctl, VoidCallback onSubmit) {
  final l = context.l10n;
  final banner =
      s.error == AddError.rateLimited ? null : addErrorBanner(l, s);
  return [
    if (s.error == AddError.rateLimited)
      Countdown(
          seconds: s.retryAfter,
          builder: (_, left) => RateLimitBanner(remaining: left)),
    ?banner,
    NamespaceSummary(state: s),
    AppTextField(
      key: const ValueKey('add-password'),
      label: l.fieldPassword,
      controller: form.password,
      password: true,
      autofocus: true,
      enabled: !s.loggingIn,
      textInputAction: TextInputAction.next,
      error: switch (s.error) {
        AddError.auth => l.errorAuth,
        AddError.passwordEmpty => l.errorPasswordEmpty,
        _ => null,
      },
      onSubmitted: (_) => onSubmit(),
    ),
    AppTextField(
      key: const ValueKey('add-device'),
      label: l.fieldDeviceName,
      controller: form.device,
      enabled: !s.loggingIn,
      helper: l.fieldDeviceNameHint,
      onChanged: ctl.setDeviceName,
      onSubmitted: (_) => onSubmit(),
    ),
    if (s.loggingIn)
      LoginProgress(phase: s.phase ?? LoginPhase.derivingKey)
    else
      AppNote(icon: LucideIcons.lock, text: l.passwordNote),
  ];
}
