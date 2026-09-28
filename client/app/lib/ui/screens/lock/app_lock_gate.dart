import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../state/providers.dart';
import '../../launch_intent_listener.dart' show launchIntentsProvider;
import '../../theme/theme.dart';
import '../../util/format.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_logo.dart';
import '../../widgets/pill.dart';

/// App lock (S12 «Блокировка биометрией»), installed by `BufferApp.builder`
/// around the whole app (above the router: no Overlay/Navigator here, so
/// [LockScreen] uses no tooltips or dialogs). While [AppLockState.locked] the app (router,
/// dialogs, toasts) stays alive but is not painted, hit-tested, focused
/// or exposed to accessibility; [LockScreen] is shown instead. Forwards
/// window/app visibility changes to [AppLockNotifier] and shows the system
/// prompt once each time the locked app becomes visible — but not while a
/// quick action (tile / widget) is pending or running: the prompt would
/// take the window focus it needs to read the clipboard. While the lock is
/// enabled the window is marked secure ([secureWindowProvider]).
class AppLockGate extends ConsumerStatefulWidget {
  const AppLockGate({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends ConsumerState<AppLockGate> {
  late final AppLifecycleListener _lifecycle;

  /// The prompt was shown automatically for the current lock.
  var _prompted = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onHide: () => ref.read(appLockProvider.notifier).backgrounded(),
      onShow: () {
        ref.read(appLockProvider.notifier).foregrounded();
        _prompted = false;
        _maybePrompt();
      },
    );
    ref.listenManual(settingsProvider.select((s) => s.biometricLock),
        (_, on) => _setSecure(on),
        fireImmediately: true);
    ref.listenManual(quickActionRunningProvider, (was, running) {
      // The quick action finished: prompt now (unless the user just
      // cancelled a prompt it showed).
      if (was == true && !running && !ref.read(appLockProvider).failed) {
        _prompted = false;
        _maybePrompt();
      }
    });
    _maybePrompt();
  }

  void _setSecure(bool on) {
    unawaited(ref.read(secureWindowProvider)(on).catchError((Object e) {
      debugPrint('secure window: $e');
    }));
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  bool get _visible {
    final s = SchedulerBinding.instance.lifecycleState;
    return s == null ||
        s == AppLifecycleState.resumed ||
        s == AppLifecycleState.inactive;
  }

  /// Prompts once per lock while visible (not for a window hidden in the
  /// tray at login, not again after a cancel: the button retries).
  void _maybePrompt() {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || _prompted || !_visible) return;
      final s = ref.read(appLockProvider);
      if (!s.locked || s.authenticating) return;
      _prompted = true;
      if (ref.read(quickActionRunningProvider) ||
          await ref.read(launchIntentsProvider).quickActionBusy()) {
        // Prompted when the action finishes (quickActionRunningProvider).
        _prompted = false;
        return;
      }
      if (!mounted) return;
      final p = ref.read(platformServicesProvider);
      if (p.isDesktop) {
        // Started hidden in the tray: prompt when the window is shown.
        final shown = await p.window.isVisible().catchError((_) => true);
        if (!shown) {
          _prompted = false;
          return;
        }
        if (!mounted) return;
      }
      await _unlock();
    });
  }

  Future<void> _unlock() async {
    final reason = context.l10n.lockReason;
    await ref.read(appLockProvider.notifier).unlock(reason);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(appLockProvider.select((s) => s.locked), (_, locked) {
      if (locked) {
        _prompted = false;
        _maybePrompt();
      }
    });
    final locked = ref.watch(appLockProvider.select((s) => s.locked));
    final app = ExcludeFocus(
      excluding: locked,
      child: TickerMode(
        enabled: !locked,
        child: Offstage(offstage: locked, child: widget.child),
      ),
    );
    return Stack(fit: StackFit.expand, children: [
      app,
      if (locked) LockScreen(onUnlock: _unlock),
    ]);
  }
}

/// Lock screen: logo, «Приложение заблокировано», what is hidden, and
/// «Разблокировать» (fingerprint) — a failed / cancelled prompt shows
/// «Не удалось подтвердить личность».
class LockScreen extends ConsumerWidget {
  const LockScreen({super.key, required this.onUnlock});

  final VoidCallback onUnlock;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.texts;
    final l = context.l10n;
    final s = ref.watch(appLockProvider);
    return Material(
      color: c.bg,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 16,
                children: [
                  const AppLogo(size: 56),
                  const ToneIconBox(
                      icon: LucideIcons.lock, tone: Tone.primary, size: 44,
                      iconSize: 22, radius: 12),
                  Text(l.lockTitle,
                      textAlign: TextAlign.center,
                      style: t.title.copyWith(color: c.text)),
                  Text(l.lockBody,
                      textAlign: TextAlign.center,
                      style: t.body.copyWith(color: c.text2)),
                  if (s.failed)
                    Text(l.lockFailed,
                        textAlign: TextAlign.center,
                        style: t.bodySm.copyWith(color: c.danger)),
                  const SizedBox(height: 4),
                  SizedBox(
                    width: double.infinity,
                    child: AppButton(
                      label: l.lockUnlock,
                      icon: LucideIcons.fingerprint,
                      size: AppButtonSize.full,
                      loading: s.authenticating,
                      onPressed: onUnlock,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
