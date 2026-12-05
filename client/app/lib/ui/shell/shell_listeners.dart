import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../ecosystem/buffer_account.dart';
import '../../state/providers.dart';
import '../screens/files/file_events_listener.dart';
import '../screens/session_expired/session_expired_dialog.dart';
import '../util/format.dart';
import '../widgets/app_toast.dart';

/// App-wide reactions: S13 on session problems, S15 toasts for sync events.
class ShellListeners extends ConsumerStatefulWidget {
  const ShellListeners({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<ShellListeners> createState() => _ShellListenersState();
}

class _ShellListenersState extends ConsumerState<ShellListeners> {
  var _dialogOpen = false;

  Future<void> _showSession() async {
    if (_dialogOpen || !mounted) return;
    final account = ref.read(bufferAccountProvider);
    if (account != null) {
      await account.signOut();
      return;
    }
    _dialogOpen = true;
    await SessionExpiredDialog.show(context);
    _dialogOpen = false;
  }

  @override
  void initState() {
    super.initState();
    if (ref.read(sessionProblemProvider) != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _showSession());
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(sessionProblemProvider, (prev, next) {
      if (next != null && prev == null) _showSession();
    });
    ref.listen(syncEventsProvider, (_, next) {
      final e = next.valueOrNull;
      final l = context.l10n;
      switch (e) {
        case ClipAddedEvent(:final item) when !item.fromSelf && !item.isReplay:
          showAppToast(context, l.toastReceived(item.senderName),
              kind: ToastKind.info, icon: LucideIcons.download);
          final platform = ref.read(platformServicesProvider);
          if (platform.isDesktop && ref.read(settingsProvider).notifyClips) {
            platform.window.isVisible().then((visible) {
              if (!visible) {
                return platform.notifications.show(
                    title: l.appTitle, body: l.notifLockedBody);
              }
            }).ignore();
          }
        case KeyServedEvent(:final deviceName):
          showAppToast(context, l.toastKeyServed(deviceName),
              icon: LucideIcons.monitorSmartphone);
        case QueuedPushSentEvent():
          final ns = ref.read(activeNamespaceProvider)?.label ?? '';
          showAppToast(context, l.toastPushed(ns));
        case QueuedPushDroppedEvent():
          // A secret queued offline is never sent as a normal clip.
          showAppToast(context, l.toastQueuedSecretDropped,
              kind: ToastKind.error, icon: LucideIcons.lock);
        default:
      }
    });
    return FileEventsListener(child: widget.child);
  }
}
