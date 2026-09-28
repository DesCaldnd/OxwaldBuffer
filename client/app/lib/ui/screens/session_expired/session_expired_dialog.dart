import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../l10n/gen/app_localizations.dart';
import '../../../state/providers.dart';
import '../../theme/theme.dart';
import '../../util/format.dart';
import '../../widgets/app_banner.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/app_text_field.dart';
import '../../widgets/namespace_avatar.dart';
import '../add_namespace/countdown.dart';
import '../add_namespace/password_step.dart';

/// S13 — shown by the shell when `sessionProblemProvider` becomes non-null:
/// reason, password field, «Позже» / «Войти» (via `reloginProvider`).
/// Dialog on medium/expanded (reason as a warning banner), sheet on compact
/// (reason as text).
class SessionExpiredDialog extends ConsumerStatefulWidget {
  const SessionExpiredDialog({super.key});

  static Future<void> show(BuildContext context) => showAppDialog<void>(
      context, builder: (_) => const SessionExpiredDialog());

  /// Reason text for [r] in namespace [ns].
  static String reasonText(AppLocalizations l, SessionEndReason? r, String ns) =>
      switch (r) {
        SessionEndReason.passwordChanged => l.sessionPasswordChanged(ns),
        SessionEndReason.refreshReused => l.sessionReused(ns),
        SessionEndReason.sessionRevoked ||
        SessionEndReason.deviceRevoked =>
          l.sessionRevoked,
        _ => l.sessionEnded(ns),
      };

  @override
  ConsumerState<SessionExpiredDialog> createState() =>
      _SessionExpiredDialogState();
}

class _SessionExpiredDialogState extends ConsumerState<SessionExpiredDialog> {
  final _password = TextEditingController();

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  var _closed = false;

  /// Pops once (success and the session-problem listener may both fire).
  void _close() {
    if (_closed || !mounted) return;
    _closed = true;
    Navigator.of(context).pop();
  }

  Future<void> _submit() async {
    final ok = await ref.read(reloginProvider.notifier).submit(_password.text,
        confirmParamsChange: (_) => _confirmParamsChange());
    if (ok) _close();
  }

  /// The server's password salt/params changed since the last login.
  Future<bool> _confirmParamsChange() {
    if (!mounted) return Future.value(false);
    final l = context.l10n;
    return confirmAppDialog(context,
        title: l.paramsChangedTitle,
        body: l.paramsChangedBody,
        confirmLabel: l.paramsChangedContinue,
        cancelLabel: l.cancel,
        icon: LucideIcons.shieldAlert);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(sessionProblemProvider, (prev, next) {
      if (prev != null && next == null) _close();
    });
    final l = context.l10n;
    final c = context.colors;
    final ns = ref.watch(activeNamespaceProvider);
    final reason = ref.watch(sessionProblemProvider);
    final form = ref.watch(reloginProvider);
    final sheet = AppDialog.inSheet(context);
    final reasonText =
        SessionExpiredDialog.reasonText(l, reason, ns?.label ?? '');
    final size = sheet ? AppButtonSize.full : AppButtonSize.regular;
    final errorBanner = switch (form.error) {
      LoginError.rateLimited => Countdown(
          seconds: form.retryAfter,
          builder: (_, left) => RateLimitBanner(remaining: left)),
      LoginError.unavailable => AppBanner(
          tone: BannerTone.danger,
          icon: LucideIcons.server,
          title: l.errorServerUnavailable),
      LoginError.tooManyDevices => AppBanner(
          tone: BannerTone.danger,
          icon: LucideIcons.monitorSmartphone,
          title: l.errorTooManyDevices),
      LoginError.certChanged => AppBanner(
          tone: BannerTone.danger,
          icon: LucideIcons.shieldAlert,
          title: l.errorCertChanged),
      LoginError.weakParams => AppBanner(
          tone: BannerTone.danger,
          icon: LucideIcons.shieldAlert,
          title: l.errorWeakParams,
          text: l.errorWeakParamsHint),
      LoginError.paramsChanged => AppBanner(
          tone: BannerTone.warning,
          icon: LucideIcons.shieldAlert,
          title: l.paramsChangedTitle),
      LoginError.generic => AppBanner(
          tone: BannerTone.danger,
          icon: LucideIcons.triangleAlert,
          title: l.errorGeneric),
      _ => null,
    };

    return AppDialog(
      leading: sheet || ns == null
          ? null
          : NamespaceAvatar.of(ns, size: AvatarSize.large),
      title: l.sessionTitle,
      subtitle: sheet || ns == null ? null : '${ns.name} @ ${ns.address.host}',
      content: [
        if (sheet)
          Text(reasonText,
              style: context.texts.body
                  .copyWith(fontSize: 14, height: 20 / 14, color: c.text2))
        else
          AppBanner(
              tone: BannerTone.warning,
              icon: LucideIcons.keyRound,
              text: reasonText),
        ?errorBanner,
        AppTextField(
          key: const ValueKey('relogin-password'),
          label: !sheet && reason == SessionEndReason.passwordChanged
              ? l.fieldNewPassword
              : l.fieldPassword,
          controller: _password,
          password: true,
          autofocus: true,
          enabled: !form.busy,
          error: form.error == LoginError.auth ? l.errorAuth : null,
          onSubmitted: (_) => _submit(),
        ),
        if (form.busy && form.phase != null) LoginProgress(phase: form.phase!),
      ],
      actions: [
        AppButton(
            key: const ValueKey('relogin-later'),
            label: l.later,
            variant: AppButtonVariant.ghost,
            size: size,
            onPressed: form.busy ? null : _close),
        Countdown(
          seconds:
              form.error == LoginError.rateLimited ? form.retryAfter : null,
          builder: (_, left) => AppButton(
              key: const ValueKey('relogin-submit'),
              label: form.busy
                  ? l.phaseLoggingIn
                  : (left > 0
                      ? l.loginWithCountdown(formatCountdown(left))
                      : l.login),
              size: size,
              loading: form.busy,
              onPressed: left > 0 ? null : _submit),
        ),
      ],
    );
  }
}
