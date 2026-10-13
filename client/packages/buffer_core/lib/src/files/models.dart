import 'dart:typed_data';

import '../crypto/file_crypto.dart';
import '../crypto/signing.dart' show SignatureStatus;
import '../gen/buffer/v1/events.pbenum.dart';
import '../gen/buffer/v1/files.pb.dart';

/// Display state of one entry of the files feed (README §7.5).
enum FileItemStatus {
  /// Name decrypted; can be downloaded.
  available,

  /// We lack `K_ns(epoch)` of this file: "Нет ключа" (a key request was
  /// sent automatically; the entry turns [available] when a key arrives).
  noKey,

  /// The encrypted meta does not open / decode: "Файл повреждён". Never
  /// download or save it (spec §13.3); deletion may be offered.
  corrupted,

  /// `expires_at` has passed; the server will remove it (list/download
  /// already treat it as gone).
  expired,

  /// Our own upload in progress (not yet committed on the server).
  uploading,

  /// Our own upload failed; [BufferFiles.retryUpload] starts a new one.
  uploadFailed,
}

enum TransferDirection { upload, download }

enum TransferPhase {
  /// Waiting for a free slot (2 uploads + 2 downloads run concurrently).
  queued,

  /// Bytes are moving.
  running,

  /// Interrupted by the network; resumes automatically after reconnect
  /// (downloads continue from the verified prefix; uploads continue from
  /// the server's `next_chunk` on a v1.2 server with resumable uploads,
  /// otherwise restart).
  waitingForNetwork,

  /// Done: upload committed / download verified and renamed.
  completed,

  /// Failed permanently; see [FileTransfer.failure].
  failed,

  /// Cancelled by the user.
  cancelled,
}

/// Progress of an upload or download of one file.
class FileTransfer {
  const FileTransfer({
    required this.direction,
    required this.phase,
    this.bytesDone = 0,
    this.totalBytes = 0,
    this.failure,
    this.savedPath,
    this.local = false,
  });

  final TransferDirection direction;
  final TransferPhase phase;

  /// Plaintext bytes sent / verified and written so far.
  final int bytesDone;
  final int totalBytes;

  /// Set when [phase] is [TransferPhase.failed] (a [FileFailure] or another
  /// exception).
  final Object? failure;

  /// Final path of a completed download.
  final String? savedPath;

  /// A download running directly from a nearby device (LAN, spec/lan.md)
  /// instead of the server.
  final bool local;

  /// 0…1 (1 for empty files once completed).
  double get progress => totalBytes == 0
      ? (phase == TransferPhase.completed ? 1 : 0)
      : bytesDone / totalBytes;

  bool get isActive =>
      phase == TransferPhase.queued ||
      phase == TransferPhase.running ||
      phase == TransferPhase.waitingForNetwork;

  FileTransfer copyWith({
    TransferPhase? phase,
    int? bytesDone,
    int? totalBytes,
    Object? failure,
    String? savedPath,
    bool? local,
  }) => FileTransfer(
    direction: direction,
    phase: phase ?? this.phase,
    bytesDone: bytesDone ?? this.bytesDone,
    totalBytes: totalBytes ?? this.totalBytes,
    failure: failure ?? this.failure,
    savedPath: savedPath ?? this.savedPath,
    local: local ?? this.local,
  );

  @override
  String toString() =>
      'FileTransfer(${direction.name}, ${phase.name}, $bytesDone/$totalBytes'
      '${local ? ', local' : ''})';
}

/// One entry of the files feed.
class FileItem {
  const FileItem({
    required this.info,
    required this.status,
    this.meta,
    this.transfer,
    this.fromSelf = false,
    this.signature,
    this.digest,
  });

  /// Server metadata (for pending uploads: a local stand-in without
  /// `received_at`).
  final FileInfo info;
  final FileItemStatus status;

  /// Decrypted name/mime/mtime (null for [FileItemStatus.noKey] /
  /// [FileItemStatus.corrupted]).
  final FileMeta? meta;

  /// Current or last upload/download of this file.
  final FileTransfer? transfer;
  final bool fromSelf;

  /// Sender signature check of the last completed download (contract v1.2,
  /// spec §15.4; own uploads: [SignatureStatus.verified] when signed). Null
  /// until known. [SignatureStatus.invalid]: show a security warning and
  /// never open/save the file automatically.
  final SignatureStatus? signature;

  /// Authenticated content digest (own upload, or a verified download):
  /// lets this device serve the file to nearby devices by re-encrypting
  /// its local copy (spec/lan.md). Null = not known.
  final FileDigest? digest;

  /// The server reports a signature trailer for this file (`FileInfo.signed`).
  bool get signed => info.signed;

  String get id => info.header.fileId;

  /// Name as sent by the sender (UNTRUSTED for paths: downloads sanitize).
  String? get name => meta?.name;
  String? get mime => meta?.mime;
  int get size => info.header.plaintextSize.toInt();
  int get epoch => info.header.epoch;
  String get senderName => info.senderDisplayName;
  String get senderDeviceId => info.header.senderDeviceId;

  /// Server commit time (feed order); the client creation time for pending
  /// uploads.
  DateTime get time => info.hasReceivedAt()
      ? info.receivedAt.toDateTime()
      : info.header.createdAt.toDateTime();

  /// When the server deletes the file (null for pending uploads).
  DateTime? get expiresAt =>
      info.hasExpiresAt() ? info.expiresAt.toDateTime() : null;

  /// Whole days until expiry ("удалится через N дн."), rounded up; null
  /// when unknown.
  int? daysLeft(DateTime now) {
    final e = expiresAt;
    if (e == null) return null;
    final ms = e.difference(now).inMilliseconds;
    if (ms <= 0) return 0;
    return (ms + Duration.millisecondsPerDay - 1) ~/ Duration.millisecondsPerDay;
  }

  bool get canDownload => status == FileItemStatus.available;

  FileItem copyWith({
    FileInfo? info,
    FileItemStatus? status,
    FileMeta? meta,
    FileTransfer? transfer,
    bool clearTransfer = false,
    SignatureStatus? signature,
    FileDigest? digest,
  }) => FileItem(
    info: info ?? this.info,
    status: status ?? this.status,
    meta: meta ?? this.meta,
    transfer: clearTransfer ? null : (transfer ?? this.transfer),
    fromSelf: fromSelf,
    signature: signature ?? this.signature,
    digest: digest ?? this.digest,
  );

  @override
  String toString() => 'FileItem($id, ${status.name}, $name, $transfer)';
}

/// Bytes counted against the namespace quota (`ListFilesResponse`).
class FilesQuota {
  const FilesQuota({required this.usedBytes, required this.quotaBytes});
  final int usedBytes;

  /// 0 = unknown.
  final int quotaBytes;

  int get freeBytes =>
      quotaBytes == 0 ? 0 : (quotaBytes - usedBytes).clamp(0, quotaBytes);

  @override
  bool operator ==(Object other) =>
      other is FilesQuota &&
      other.usedBytes == usedBytes &&
      other.quotaBytes == quotaBytes;

  @override
  int get hashCode => Object.hash(usedBytes, quotaBytes);

  @override
  String toString() => 'FilesQuota($usedBytes/$quotaBytes)';
}

/// Snapshot of the files feed for the UI.
class FilesState {
  const FilesState({
    this.supported,
    this.items = const [],
    this.quota = const FilesQuota(usedBytes: 0, quotaBytes: 0),
    this.maxFileBytes = 0,
    this.fileTtl = Duration.zero,
    this.loading = false,
    this.defaultDirectory,
  });

  /// `null` = not known yet; `false` = pre-v1.1 server (hide the feature).
  final bool? supported;

  /// Pending own uploads first, then newest `received_at` first.
  final List<FileItem> items;
  final FilesQuota quota;

  /// `ServerLimits.max_file_bytes` (0 = unknown).
  final int maxFileBytes;
  final Duration fileTtl;

  /// A (re)listing is in progress.
  final bool loading;

  /// Folder used by downloads without an explicit directory/path.
  final String? defaultDirectory;

  FileItem? byId(String id) {
    for (final i in items) {
      if (i.id == id) return i;
    }
    return null;
  }

  FilesState copyWith({
    bool? supported,
    List<FileItem>? items,
    FilesQuota? quota,
    int? maxFileBytes,
    Duration? fileTtl,
    bool? loading,
    String? defaultDirectory,
  }) =>
      FilesState(
        supported: supported ?? this.supported,
        items: items ?? this.items,
        quota: quota ?? this.quota,
        maxFileBytes: maxFileBytes ?? this.maxFileBytes,
        fileTtl: fileTtl ?? this.fileTtl,
        loading: loading ?? this.loading,
        defaultDirectory: defaultDirectory ?? this.defaultDirectory,
      );
}

/// Notifications for toasts.
sealed class FileEvent {
  const FileEvent();
}

/// A file appeared in the feed (also our own, see [FileItem.fromSelf]).
class FileAddedEvent extends FileEvent {
  const FileAddedEvent(this.item);
  final FileItem item;
}

/// A file disappeared (user deletion, TTL, namespace removal).
class FileDeletedEvent extends FileEvent {
  const FileDeletedEvent(this.fileId, this.reason, {this.name});
  final String fileId;
  final FileDeletedReason reason;

  /// Decrypted name if it was known.
  final String? name;
}

/// A download finished and was saved at [path].
class FileDownloadedEvent extends FileEvent {
  const FileDownloadedEvent(this.item, this.path);
  final FileItem item;
  final String path;
}

/// An upload was committed.
class FileUploadedEvent extends FileEvent {
  const FileUploadedEvent(this.item);
  final FileItem item;
}

/// A transfer failed permanently.
class FileTransferFailedEvent extends FileEvent {
  const FileTransferFailedEvent(this.fileId, this.direction, this.failure);
  final String fileId;
  final TransferDirection direction;
  final Object failure;
}

// ------------------------------------------------------------- failures

/// Typed errors of file operations (thrown by [BufferFiles] methods and
/// stored in [FileTransfer.failure]).
sealed class FileFailure implements Exception {
  const FileFailure();
}

/// The server does not support files (`max_file_bytes == 0` /
/// UNIMPLEMENTED).
class FilesUnsupportedException extends FileFailure {
  const FilesUnsupportedException();
  @override
  String toString() => 'FilesUnsupportedException';
}

/// `FILE_TOO_LARGE` (checked locally before upload, too).
class FileTooLargeException extends FileFailure {
  const FileTooLargeException(this.size, this.maxBytes);
  final int size;
  final int maxBytes;
  @override
  String toString() => 'FileTooLargeException($size > $maxBytes)';
}

/// `FILES_QUOTA_EXCEEDED` (checked locally before upload, too).
class FilesQuotaExceededException extends FileFailure {
  const FilesQuotaExceededException(
      {required this.size, required this.usedBytes, required this.quotaBytes});
  final int size;
  final int usedBytes;
  final int quotaBytes;
  @override
  String toString() =>
      'FilesQuotaExceededException($usedBytes + $size > $quotaBytes)';
}

/// `STORAGE_FULL`: the server's disk has no room for the file (not the
/// namespace quota).
class FileStorageFullException extends FileFailure {
  const FileStorageFullException();
  @override
  String toString() => 'FileStorageFullException';
}

/// The file was deleted or expired (`FILE_NOT_FOUND`).
class FileGoneException extends FileFailure {
  const FileGoneException(this.fileId);
  final String fileId;
  @override
  String toString() => 'FileGoneException($fileId)';
}

/// Authentication/sequence/meta failure: the file is untrusted, the
/// partial download was deleted.
class FileCorruptedException extends FileFailure {
  const FileCorruptedException(this.fileId, this.cause);
  final String fileId;
  final Object cause;
  @override
  String toString() => 'FileCorruptedException($fileId: $cause)';
}

/// We do not hold `K_ns(epoch)`; a key request was sent.
class FileKeyMissingException extends FileFailure {
  const FileKeyMissingException(this.epoch);
  final int epoch;
  @override
  String toString() => 'FileKeyMissingException(epoch $epoch)';
}

/// The user cancelled the transfer.
class FileTransferCancelledException extends FileFailure {
  const FileTransferCancelledException(this.fileId);
  final String fileId;
  @override
  String toString() => 'FileTransferCancelledException($fileId)';
}

/// The network failed repeatedly while online; retry manually.
class FileTransferInterruptedException extends FileFailure {
  const FileTransferInterruptedException(this.cause);
  final Object cause;
  @override
  String toString() => 'FileTransferInterruptedException($cause)';
}

/// Reading the source or writing the target failed (includes a source
/// that changed size during upload).
class FileIoException extends FileFailure {
  const FileIoException(this.cause);
  final Object cause;
  @override
  String toString() => 'FileIoException($cause)';
}

/// Any other server error (e.g. `INVALID_FILE_HEADER`).
class FileServerException extends FileFailure {
  const FileServerException(this.cause);
  final Object cause;
  @override
  String toString() => 'FileServerException($cause)';
}

/// A files-feed entry as kept in the local cache (`FilesEngine.seed`): the
/// server's [info] (meta still encrypted under K_ns), whether we sent it
/// and the signature state of its last download.
class CachedFileEntry {
  const CachedFileEntry(
    this.info, {
    this.fromSelf = false,
    this.signature,
    this.digest,
  });
  final FileInfo info;
  final bool fromSelf;
  final SignatureStatus? signature;

  /// Content digest of a verified download / own upload (serving to peers).
  final FileDigest? digest;
}

/// What a device knows authentically about a file's ciphertext:
/// `chunks_hash` (spec/crypto.md §15.3) over the chunks it uploaded or
/// verified while downloading, and the signature trailer (if any). Used to
/// prove that a re-encryption of a local copy is byte-identical before any
/// of it is sent to a peer (same nonces: anything else would be nonce
/// reuse).
class FileDigest {
  FileDigest(this.chunksHash, {this.signature});
  final Uint8List chunksHash;
  final Uint8List? signature;

  @override
  bool operator ==(Object other) =>
      other is FileDigest &&
      _eq(other.chunksHash, chunksHash) &&
      _eq(other.signature, signature);

  @override
  int get hashCode => Object.hash(chunksHash.length, signature?.length);

  static bool _eq(List<int>? a, List<int>? b) {
    if (a == null || b == null) return a == b;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
