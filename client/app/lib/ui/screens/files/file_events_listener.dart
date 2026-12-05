import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../ecosystem/push_registration.dart';
import '../../../state/providers.dart';
import '../../routes.dart';
import '../../util/action_text.dart';
import '../../util/format.dart';
import '../../widgets/app_toast.dart';
import 'file_ui.dart';

/// S15 for files: toasts («Pixel 8 поделился файлом …» + «Скачать», merged
/// within 10 s into «… поделился N файлами» + «Открыть»; «Файл отправлен»;
/// «Скачано: …» + «Открыть»; interruptions; failures) and a system
/// notification when the window is hidden / the app is in the background
/// («Уведомлять о новых файлах»). Also keeps the download folder of
/// [BufferFiles] in sync with the settings and re-checks the saved copies of
/// downloads when the app returns to the foreground.
class FileEventsListener extends ConsumerStatefulWidget {
  const FileEventsListener({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<FileEventsListener> createState() => _FileEventsListenerState();
}

class _FileEventsListenerState extends ConsumerState<FileEventsListener> {
  DateTime? _lastShared;
  String? _lastDevice;
  var _sharedCount = 0;
  var _paused = <String>{};
  late final AppLifecycleListener _lifecycle;

  static Set<String> _pausedIds(FilesState s) => {
    for (final i in s.items)
      if (i.transfer?.phase == TransferPhase.waitingForNetwork) i.id,
  };

  @override
  void initState() {
    super.initState();
    _paused = _pausedIds(ref.read(filesStateProvider));
    ref.listenManual(downloadDirectoryProvider, (_, next) {
      final d = next.valueOrNull;
      if (d != null) ref.read(bufferClientProvider).files.defaultDirectory = d;
    }, fireImmediately: true);
    ref.listenManual(downloadedFilesProvider, (_, _) {});
    // Downloads may have been deleted in the file manager meanwhile.
    _lifecycle = AppLifecycleListener(
      onResume: () => ref.read(downloadedFilesProvider.notifier).validate(),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<bool> _inBackground() async {
    if (ref.read(bufferFcmAvailableProvider)) return false;
    final life = WidgetsBinding.instance.lifecycleState;
    if (life != null && life != AppLifecycleState.resumed) return true;
    final p = ref.read(platformServicesProvider);
    if (!p.isDesktop) return false;
    try {
      return !await p.window.isVisible();
    } on Object {
      return false;
    }
  }

  void _onAdded(FileItem item) {
    final l = context.l10n;
    final now = ref.read(clockProvider)();
    final name = item.name ?? l.filesNoKeyName;
    final merge =
        _lastShared != null &&
        now.difference(_lastShared!) < const Duration(seconds: 10) &&
        _lastDevice == item.senderName;
    _sharedCount = merge ? _sharedCount + 1 : 1;
    _lastShared = now;
    _lastDevice = item.senderName;
    if (_sharedCount > 1) {
      showAppToast(
        context,
        l.toastFilesShared(_sharedCount, item.senderName),
        kind: ToastKind.info,
        icon: LucideIcons.files,
        actionLabel: l.filesActionOpen,
        onAction: () => context.go(Routes.files),
        duration: const Duration(seconds: 5),
      );
    } else {
      showAppToast(
        context,
        l.toastFileShared(item.senderName, name),
        kind: ToastKind.info,
        icon: LucideIcons.files,
        actionLabel: item.canDownload ? l.filesActionDownload : null,
        onAction: item.canDownload
            ? () async {
                final r = await ref.read(fileActionsProvider).download(item);
                if (r != null && mounted) showResultToast(context, r);
              }
            : null,
        duration: const Duration(seconds: 5),
      );
    }
    final ns = ref.read(activeNamespaceProvider)?.label ?? 'OxwaldBuffer';
    final body = _sharedCount > 1
        ? l.notifFilesShared(_sharedCount, item.senderName)
        : l.notifFileShared(item.senderName, name, formatBytes(l, item.size));
    _inBackground().then((bg) {
      if (bg) {
        ref
            .read(platformServicesProvider)
            .notifications
            .show(title: ns, body: body)
            .ignore();
      }
    });
  }

  void _onEvent(FileEvent e) {
    final l = context.l10n;
    switch (e) {
      case FileAddedEvent(:final item) when !item.fromSelf:
        if (ref.read(settingsProvider).notifyFiles) _onAdded(item);
      case FileUploadedEvent():
        showAppToast(
          context,
          l.toastFileSent(ref.read(activeNamespaceProvider)?.label ?? ''),
        );
      case FileDownloadedEvent(:final item, :final path):
        if (ref.read(fileActionsProvider).exporting.contains(item.id)) return;
        showAppToast(
          context,
          l.toastFileDownloaded(item.name ?? ''),
          actionLabel: l.filesActionOpen,
          onAction: () => runFileAction(
            context,
            () => ref.read(fileActionsProvider).openPath(
              path,
              confirmRisky: (name) => confirmRiskyOpen(context, name),
            ),
          ),
          duration: const Duration(seconds: 5),
        );
      case FileTransferFailedEvent(:final failure):
        if (failure is FileTransferCancelledException) return;
        final r = failure is FileFailure
            ? fileFailureOf(failure)
            : failureOf(failure);
        showResultToast(context, r);
      default:
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(fileEventsProvider, (_, next) {
      final e = next.valueOrNull;
      if (e != null) _onEvent(e);
    });
    ref.listen(filesStateProvider, (_, next) {
      final now = _pausedIds(next);
      if (now.difference(_paused).isNotEmpty) {
        showAppToast(
          context,
          context.l10n.toastDownloadPaused,
          kind: ToastKind.warning,
          icon: LucideIcons.wifiOff,
        );
      }
      _paused = now;
    });
    return widget.child;
  }
}
