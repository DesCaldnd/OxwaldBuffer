import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../state/action_result.dart';
import '../widgets/app_toast.dart';
import 'format.dart';

/// Toast text for an [ActionResult].
String actionText(AppLocalizations l, ActionResult r) {
  final ns = '${r.args['ns'] ?? ''}';
  return switch (r.message) {
    ActionMessage.pushed => l.toastPushed(ns),
    ActionMessage.pushedSecret => l.toastPushedSecret(
        ns, formatDurationShort(l, (r.args['seconds'] as int?) ?? 0)),
    ActionMessage.pushedPlain => l.toastPushedPlain,
    ActionMessage.pushedNotSecret => l.toastPushedNotSecret,
    ActionMessage.pulledSecret => l.toastPulledSecret(
        formatDurationShort(l, (r.args['seconds'] as int?) ?? 0)),
    ActionMessage.untrustedNotCopied => l.toastUntrustedNotCopied,
    ActionMessage.pinned => l.toastPinned,
    ActionMessage.unpinned => l.toastUnpinned,
    ActionMessage.tooManyPinned =>
      l.errorTooManyPinned((r.args['max'] as int?) ?? 0),
    ActionMessage.pinningUnsupported => l.errorPinningUnsupported,
    ActionMessage.queued => l.toastQueued,
    ActionMessage.duplicate => l.toastDuplicate(ns),
    ActionMessage.pulled => l.toastPulled,
    ActionMessage.madeCurrent => l.toastMadeCurrent,
    ActionMessage.deleted => l.toastDeleted,
    ActionMessage.retried => l.historyUploading,
    ActionMessage.saved => l.saved,
    ActionMessage.revoked => l.toastRevoked,
    ActionMessage.renamed => l.toastRenamed,
    ActionMessage.rotated => l.toastRotated,
    ActionMessage.keyRequested => l.toastKeyRequested,
    ActionMessage.loggedOut => l.toastLoggedOut,
    ActionMessage.removed => l.toastRemoved,
    ActionMessage.updated => l.toastUpdated,
    ActionMessage.opened => l.textActionOpenLink,
    ActionMessage.codeCopied => l.toastCodeCopied,
    ActionMessage.numberCopied => l.toastNumberCopied,
    ActionMessage.openFailed => l.toastOpenFailed,
    ActionMessage.localEmpty => l.toastLocalEmpty,
    ActionMessage.clipboardReadFailed => l.toastClipboardReadFailed,
    ActionMessage.tooLarge => l.errorTooLarge(
        formatBytes(l, (r.args['size'] as int?) ?? 0),
        formatBytes(l, (r.args['max'] as int?) ?? 0)),
    ActionMessage.missingKey => l.errorMissingKey,
    ActionMessage.sessionEnded => l.sessionTitle,
    ActionMessage.unavailable => l.errorServerUnavailable,
    ActionMessage.rateLimited =>
      l.errorRateLimit(formatCountdown((r.args['seconds'] as int?) ?? 0)),
    ActionMessage.filesSending =>
      l.toastFilesSending((r.args['n'] as int?) ?? 1, ns),
    ActionMessage.fileDeleted => l.toastFileDeleted,
    ActionMessage.fileSaved => l.toastFileDownloaded('${r.args['name'] ?? ''}'),
      ActionMessage.fileHandedOff => l.accountFileHandedOff,
    ActionMessage.fileTooLarge => l.errorTooLarge(
        formatBytes(l, (r.args['size'] as int?) ?? 0),
        formatBytes(l, (r.args['max'] as int?) ?? 0)),
    ActionMessage.filesQuota => l.errorQuota(
        ns,
        formatBytes(l, (r.args['free'] as int?) ?? 0),
        formatBytes(l, (r.args['total'] as int?) ?? 0)),
    ActionMessage.storageFull => l.errorStorageFull,
    ActionMessage.fileFolder => l.filesDropFolder,
    ActionMessage.fileGone => l.filesErrorGone,
    ActionMessage.fileCorrupted => l.filesErrorCorrupted,
    ActionMessage.fileIo => l.filesErrorIo,
    ActionMessage.filesUnsupported => l.filesErrorUnsupported,
    ActionMessage.fileInterrupted => l.filesErrorInterrupted,
    ActionMessage.fileOpenFailed => l.filesErrorOpen,
    ActionMessage.weakParams => l.errorWeakParams,
    ActionMessage.failed => l.errorGeneric,
  };
}

/// Shows the standard toast for [r]; [onRetry] adds «Повторить» to errors.
void showResultToast(BuildContext context, ActionResult r,
    {VoidCallback? onRetry}) {
  final l = context.l10n;
  showAppToast(context, actionText(l, r),
      kind: !r.ok
          ? ToastKind.error
          : (r.notice ? ToastKind.info : ToastKind.success),
      icon: r.notice ? LucideIcons.info : null,
      actionLabel: !r.ok && onRetry != null ? l.toastRetry : null,
      onAction: onRetry);
}
