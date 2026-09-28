import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../state/providers.dart';
import '../../util/format.dart';
import '../../widgets/widgets.dart';

/// S12 group «Безопасность»: «Блокировка биометрией» (off by default;
/// turning it on asks for biometrics / the device password first) and,
/// when on, «Блокировать после ухода из приложения»
/// [Сразу | 1 мин | 5 мин | 15 мин]. Disabled with an explanation when
/// the device has neither biometrics nor a device credential.
class SecuritySettingsGroup extends ConsumerWidget {
  const SecuritySettingsGroup({super.key});

  Future<void> _toggle(BuildContext context, WidgetRef ref, bool on) async {
    final lock = ref.read(appLockProvider.notifier);
    if (!on) return lock.disable();
    final reason = context.l10n.lockEnableReason;
    final failed = context.l10n.lockFailed;
    final ok = await lock.enable(reason);
    if (!ok && context.mounted) {
      showAppToast(context, failed, kind: ToastKind.error);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final s = ref.watch(settingsProvider);
    final available = ref.watch(deviceAuthAvailableProvider).value ?? false;
    final busy = ref.watch(appLockProvider.select((s) => s.authenticating));
    final enabled = available || s.biometricLock;
    return SettingsGroup(title: l.setSecurity, children: [
      SettingsRow(
        icon: LucideIcons.fingerprint,
        title: l.setBiometricLock,
        subtitle: enabled ? l.setBiometricLockHint : l.setBiometricUnavailable,
        onTap: enabled && !busy
            ? () => _toggle(context, ref, !s.biometricLock)
            : null,
        trailing: AppSwitch(
            value: s.biometricLock,
            semanticLabel: l.setBiometricLock,
            onChanged: enabled && !busy ? (v) => _toggle(context, ref, v) : null),
      ),
      if (s.biometricLock)
        SettingsRow(
          icon: LucideIcons.timer,
          title: l.setLockAfter,
          trailing: Segmented<LockDelay>(
            options: [
              (LockDelay.immediately, l.lockImmediately),
              (LockDelay.oneMinute, l.lock1m),
              (LockDelay.fiveMinutes, l.lock5m),
              (LockDelay.fifteenMinutes, l.lock15m),
            ],
            value: s.lockDelay,
            onChanged: ref.read(settingsProvider.notifier).setLockDelay,
          ),
        ),
    ]);
  }
}
