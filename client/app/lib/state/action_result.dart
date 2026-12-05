import 'package:buffer_core/buffer_core.dart';

/// Outcome kinds of user actions, mapped to toast texts by
/// `ui/util/action_text.dart`.
enum ActionMessage {
  pushed,
  // contract v1.2 pushes / copies
  pushedSecret,
  pushedPlain,
  pushedNotSecret,
  pulledSecret,
  /// «Copy latest» refused: its signature is invalid / from a revoked device.
  untrustedNotCopied,
  pinned,
  unpinned,
  tooManyPinned,
  pinningUnsupported,
  queued,
  duplicate,
  pulled,
  madeCurrent,
  deleted,
  retried,
  saved,
  revoked,
  renamed,
  rotated,
  keyRequested,
  loggedOut,
  removed,
  updated,
  // text actions (links / phones / codes in text clips)
  opened,
  codeCopied,
  numberCopied,
  openFailed,
  // files (S16–S19)
  filesSending,
  fileDeleted,
  fileSaved,
  fileHandedOff,
  // errors
  localEmpty,

  /// The system clipboard could not be read (not the same as empty).
  clipboardReadFailed,
  tooLarge,
  missingKey,
  sessionEnded,
  unavailable,
  rateLimited,
  fileTooLarge,
  filesQuota,
  storageFull,
  fileFolder,
  fileGone,
  fileCorrupted,
  fileIo,
  filesUnsupported,
  fileInterrupted,
  fileOpenFailed,

  /// The server demands Argon2 params below the client floor (refused).
  weakParams,
  failed,
}

/// Result of an action (never throws to the UI).
class ActionResult {
  const ActionResult(this.message,
      {this.ok = true, this.args = const {}, this.error, this.notice = false});

  const ActionResult.fail(this.message, {this.args = const {}, this.error})
      : ok = false,
        notice = false;

  final ActionMessage message;
  final bool ok;

  /// Succeeded with a caveat (downgrade): shown as an info toast.
  final bool notice;

  /// e.g. {'ns': 'Семья'}, {'size': 1234, 'max': 999}, {'seconds': 42}.
  final Map<String, Object> args;
  final Object? error;

  @override
  String toString() => 'ActionResult($message, ok=$ok, $args)';
}

/// Maps an exception from buffer_core to a failed [ActionResult].
ActionResult failureOf(Object e) {
  if (e is FileFailure) return fileFailureOf(e);
  if (e is TooManyPinnedException) {
    return ActionResult.fail(ActionMessage.tooManyPinned,
        args: {'max': e.maxPinned}, error: e);
  }
  if (e is PinningUnsupportedException) {
    return ActionResult.fail(ActionMessage.pinningUnsupported, error: e);
  }
  if (e is ClipTooLargeException) {
    return ActionResult.fail(ActionMessage.tooLarge,
        args: {'size': e.size, 'max': e.max}, error: e);
  }
  if (e is EmptyClipException) {
    return ActionResult.fail(ActionMessage.localEmpty, error: e);
  }
  if (e is MissingKeyException) {
    return ActionResult.fail(ActionMessage.missingKey, error: e);
  }
  if (e is SessionEndedException || e is StateError) {
    return ActionResult.fail(ActionMessage.sessionEnded, error: e);
  }
  if (e is ServerUnavailableException) {
    return ActionResult.fail(ActionMessage.unavailable, error: e);
  }
  if (e is WeakParamsException) {
    return ActionResult.fail(ActionMessage.weakParams, error: e);
  }
  if (e is BufferApiException) {
    if (e.isStorageFull) {
      return ActionResult.fail(ActionMessage.storageFull, error: e);
    }
    if (e.reason == ErrorReason.ERROR_REASON_RATE_LIMITED) {
      return ActionResult.fail(ActionMessage.rateLimited,
          args: {'seconds': e.retryAfterSeconds ?? 0}, error: e);
    }
    if (e.reason == ErrorReason.ERROR_REASON_CLIP_TOO_LARGE) {
      return ActionResult.fail(ActionMessage.tooLarge,
          args: {'size': 0, 'max': e.maxBytes ?? 0}, error: e);
    }
  }
  return ActionResult.fail(ActionMessage.failed, error: e);
}

/// Maps a [FileFailure] (files feed) to a failed [ActionResult].
ActionResult fileFailureOf(FileFailure e) => switch (e) {
      FileTooLargeException(:final size, :final maxBytes) => ActionResult.fail(
          ActionMessage.fileTooLarge,
          args: {'size': size, 'max': maxBytes},
          error: e),
      FilesQuotaExceededException(:final usedBytes, :final quotaBytes) =>
        ActionResult.fail(ActionMessage.filesQuota,
            args: {
              'free': (quotaBytes - usedBytes).clamp(0, quotaBytes),
              'total': quotaBytes
            },
            error: e),
      FileStorageFullException() =>
        ActionResult.fail(ActionMessage.storageFull, error: e),
      FileGoneException() => ActionResult.fail(ActionMessage.fileGone, error: e),
      FileCorruptedException() =>
        ActionResult.fail(ActionMessage.fileCorrupted, error: e),
      FileKeyMissingException() =>
        ActionResult.fail(ActionMessage.missingKey, error: e),
      FileIoException() => ActionResult.fail(ActionMessage.fileIo, error: e),
      FilesUnsupportedException() =>
        ActionResult.fail(ActionMessage.filesUnsupported, error: e),
      FileTransferInterruptedException() =>
        ActionResult.fail(ActionMessage.fileInterrupted, error: e),
      FileServerException() => ActionResult.fail(ActionMessage.failed, error: e),
      FileTransferCancelledException() =>
        ActionResult.fail(ActionMessage.failed, error: e),
    };
