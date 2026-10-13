import 'file_io.dart';
import 'models.dart';

/// The files feed as seen by the UI (README §7.5, CONTRACT.md §11).
///
/// Obtain it from `BufferClient.files` (follows the active namespace) or,
/// in widget tests, use `FakeBufferFiles`.
///
/// * [state] / [states]: the feed ([FilesState.items], newest first, own
///   pending uploads on top), each item with its [FileItem.status] and
///   current [FileItem.transfer] (progress), plus quota and limits.
/// * [events]: toasts (file added/deleted, download saved, failures).
/// * Errors are [FileFailure]s: [FileTooLargeException],
///   [FilesQuotaExceededException], [FileGoneException],
///   [FileCorruptedException], [FileKeyMissingException],
///   [FileTransferCancelledException], [FileTransferInterruptedException],
///   [FileIoException], [FilesUnsupportedException], [FileStorageFullException],
///   [FileServerException].
abstract interface class BufferFiles {
  FilesState get state;
  Stream<FilesState> get states;
  Stream<FileEvent> get events;

  /// Folder for [download] calls without `directory`/`exactPath`
  /// (settings: default "Загрузки"; iOS: app Documents).
  String? get defaultDirectory;
  set defaultDirectory(String? directory);

  /// Encrypts and uploads [source] (streamed, never fully in memory). The
  /// pending item appears at once with [FileItemStatus.uploading] and
  /// progress. Size and quota are checked before anything is sent (throws
  /// [FileTooLargeException] / [FilesQuotaExceededException]). Network
  /// interruptions retry after reconnect: on a v1.2 server with
  /// `upload_resume_seconds > 0` the upload resumes from the server's
  /// `next_chunk` (same file id; also after an app restart for
  /// [ReopenableFileSource]s), otherwise it restarts with a new file id.
  /// Completes with the committed item ([FileItem.signature] = verified
  /// when the upload was signed).
  Future<FileItem> upload(FileSource source);

  /// Downloads, verifies and saves [fileId]; returns the saved path.
  ///
  /// * [exactPath]: a path from a native "Save as…" dialog, used as is
  ///   (replaces an existing file; pre-fill the dialog with
  ///   [suggestedName]).
  /// * otherwise [directory] (or [defaultDirectory]): the sanitized name,
  ///   with " (1)", " (2)"… on collisions; never overwrites.
  ///
  /// Data goes to `<target>.bufferpart` first and is renamed only after the
  /// last chunk verified. On a v1.2 server the sender's signature is
  /// checked afterwards: see [FileItem.signature] (invalid = warn the user,
  /// never open automatically). Interrupted downloads resume from the verified
  /// prefix automatically after reconnect (also after an app restart).
  /// Calling it again while running returns the same future.
  Future<String> download(String fileId, {String? directory, String? exactPath});

  /// Cancels an upload or download of [fileId] (its future completes with
  /// [FileTransferCancelledException]; a partial download is deleted).
  Future<void> cancel(String fileId);

  /// Forgets a completed download of [fileId] (its saved copy was deleted
  /// or moved outside the app): the item's [FileItem.transfer] is cleared
  /// so it shows as not downloaded again. No-op for any other transfer.
  void forgetDownload(String fileId);

  /// Deletes the file for everyone (idempotent). For a pending/failed own
  /// upload this just cancels/removes it.
  Future<void> delete(String fileId);

  /// Restarts a failed own upload ([FileItemStatus.uploadFailed]).
  Future<FileItem> retryUpload(String fileId);

  /// Re-lists the feed (pull-to-refresh). Normally automatic.
  Future<void> refresh();

  /// Sanitized file name for a save dialog (spec §13.6); null if the name
  /// is not known (no key / corrupted).
  String? suggestedName(String fileId);
}
