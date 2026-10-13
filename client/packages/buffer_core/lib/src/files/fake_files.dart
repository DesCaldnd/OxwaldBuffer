import 'dart:async';
import 'dart:typed_data';

import 'package:fixnum/fixnum.dart';
import 'package:protobuf/well_known_types/google/protobuf/timestamp.pb.dart';

import '../crypto/file_crypto.dart';
import '../crypto/uuid.dart';
import '../gen/buffer/v1/common.pbenum.dart';
import '../gen/buffer/v1/events.pbenum.dart';
import '../gen/buffer/v1/files.pb.dart';
import 'buffer_files.dart';
import 'file_io.dart';
import 'files_engine.dart';
import 'models.dart';

Timestamp _ts(DateTime t) {
  final us = t.toUtc().microsecondsSinceEpoch;
  return Timestamp(seconds: Int64(us ~/ 1000000), nanos: (us % 1000000) * 1000);
}

/// In-memory [BufferFiles] for widget tests, goldens and UI development
/// without a server. Behaves like the real engine at the API level:
/// pending upload items with progress, size/quota checks, downloads into
/// [storage] with sanitized names and " (n)" collision suffixes, cancel,
/// delete, events.
///
/// ```dart
/// final files = FakeBufferFiles()
///   ..addRemote('Отчёт.pdf', bytes, mime: 'application/pdf', sender: 'Pixel')
///   ..addRemote('broken', const [], status: FileItemStatus.corrupted);
/// files.failNext['upload'] = const FilesQuotaExceededException(
///     size: 1, usedBytes: 2, quotaBytes: 2);
/// ```
class FakeBufferFiles implements BufferFiles {
  FakeBufferFiles({
    FilesState? initial,
    MemoryFileStorage? storage,
    this.step = Duration.zero,
    this.progressSteps = 4,
    DateTime Function()? clock,
  })  : storage = storage ?? MemoryFileStorage(),
        _clock = clock ?? DateTime.now,
        _state = initial ??
            const FilesState(
              supported: true,
              maxFileBytes: 100 << 20,
              fileTtl: Duration(days: 7),
              quota: FilesQuota(usedBytes: 0, quotaBytes: 2048 << 20),
              defaultDirectory: '/Downloads',
            );

  /// Where downloads are "saved".
  final MemoryFileStorage storage;

  /// Delay between progress updates of simulated transfers.
  Duration step;

  /// Number of progress updates per transfer.
  int progressSteps;
  final DateTime Function() _clock;

  /// Content of remote files by id.
  final remoteBytes = <String, Uint8List>{};

  /// Method names called ('upload', 'download', 'cancel', 'delete',
  /// 'retryUpload', 'refresh', 'forgetDownload').
  final calls = <String>[];

  /// Error thrown by the next call of a method (by name, see [calls]).
  final failNext = <String, Object>{};

  final _statesCtl = StreamController<FilesState>.broadcast();
  final _eventsCtl = StreamController<FileEvent>.broadcast();
  final _cancelled = <String>{};
  final _sources = <String, FileSource>{};
  FilesState _state;

  @override
  FilesState get state => _state;
  @override
  Stream<FilesState> get states => _statesCtl.stream;
  @override
  Stream<FileEvent> get events => _eventsCtl.stream;

  /// Replaces the whole state (e.g. `supported: false`).
  void emit(FilesState s) {
    _state = s;
    _statesCtl.add(s);
  }

  void update(FilesState Function(FilesState) f) => emit(f(_state));
  void emitEvent(FileEvent e) => _eventsCtl.add(e);

  void _setItems(List<FileItem> items, {FilesQuota? quota}) {
    final sorted = [...items]..sort((a, b) {
        final pa = a.info.hasReceivedAt() ? 1 : 0;
        final pb = b.info.hasReceivedAt() ? 1 : 0;
        if (pa != pb) return pa - pb;
        return b.time.compareTo(a.time);
      });
    emit(_state.copyWith(items: List.unmodifiable(sorted), quota: quota));
  }

  void _replace(FileItem item) => _setItems(
      [for (final i in _state.items) if (i.id != item.id) i, item]);

  void _check(String method) {
    calls.add(method);
    final f = failNext.remove(method);
    if (f != null) throw f;
  }

  FileInfo _info(String id, String sender, int size,
      {DateTime? receivedAt, bool pending = false, Duration? ttl}) {
    final now = receivedAt ?? _clock();
    return FileInfo(
      header: FileHeader(
          fileId: id,
          epoch: 1,
          senderDeviceId: sender,
          plaintextSize: Int64(size),
          chunkSize: defaultFileChunkSize,
          chunkCount: size == 0 ? 1 : (size + defaultFileChunkSize - 1) ~/ defaultFileChunkSize,
          createdAt: _ts(now)),
      receivedAt: pending ? null : _ts(now),
      expiresAt:
          pending ? null : _ts(now.add(ttl ?? const Duration(days: 7))),
      senderDisplayName: sender,
      senderPlatform: Platform.PLATFORM_ANDROID,
    );
  }

  /// Adds a file "uploaded by another device" (no event unless [notify]).
  FileItem addRemote(
    String name,
    List<int> bytes, {
    String mime = 'application/octet-stream',
    String sender = 'Pixel 8',
    FileItemStatus status = FileItemStatus.available,
    DateTime? receivedAt,
    Duration ttl = const Duration(days: 7),
    bool fromSelf = false,
    bool notify = false,
  }) {
    final id = uuidV7(now: receivedAt ?? _clock());
    remoteBytes[id] = Uint8List.fromList(bytes);
    final known = status != FileItemStatus.noKey &&
        status != FileItemStatus.corrupted;
    final item = FileItem(
        info: _info(id, sender, bytes.length, receivedAt: receivedAt, ttl: ttl),
        status: status,
        meta: known ? FileMeta(name: name, mime: mime) : null,
        fromSelf: fromSelf);
    final q = _state.quota;
    _setItems([..._state.items, item],
        quota: FilesQuota(
            usedBytes: q.usedBytes + bytes.length, quotaBytes: q.quotaBytes));
    if (notify) emitEvent(FileAddedEvent(item));
    return item;
  }

  /// Simulates `FileDeleted` from the server.
  void removeRemote(String id,
      {FileDeletedReason reason = FileDeletedReason.FILE_DELETED_REASON_USER}) {
    final item = _state.byId(id);
    remoteBytes.remove(id);
    if (item == null) return;
    final q = _state.quota;
    _setItems([for (final i in _state.items) if (i.id != id) i],
        quota: FilesQuota(
            usedBytes: (q.usedBytes - item.size).clamp(0, q.usedBytes),
            quotaBytes: q.quotaBytes));
    emitEvent(FileDeletedEvent(id, reason, name: item.name));
  }

  Future<bool> _progress(String id, TransferDirection dir, int total) async {
    for (var i = 0; i <= progressSteps; i++) {
      if (_cancelled.remove(id)) return false;
      final item = _state.byId(id);
      if (item == null) return false;
      _replace(item.copyWith(
          transfer: FileTransfer(
              direction: dir,
              phase: TransferPhase.running,
              bytesDone: progressSteps == 0 ? total : total * i ~/ progressSteps,
              totalBytes: total)));
      if (step > Duration.zero) await Future<void>.delayed(step);
    }
    return !_cancelled.remove(id);
  }

  @override
  String? get defaultDirectory => _state.defaultDirectory;
  @override
  set defaultDirectory(String? d) => emit(FilesState(
      supported: _state.supported,
      items: _state.items,
      quota: _state.quota,
      maxFileBytes: _state.maxFileBytes,
      fileTtl: _state.fileTtl,
      loading: _state.loading,
      defaultDirectory: d));

  @override
  Future<FileItem> upload(FileSource source) async {
    _check('upload');
    if (_state.supported == false) throw const FilesUnsupportedException();
    final max = _state.maxFileBytes;
    if (max > 0 && source.size > max) {
      throw FileTooLargeException(source.size, max);
    }
    final q = _state.quota;
    if (q.quotaBytes > 0 && q.usedBytes + source.size > q.quotaBytes) {
      throw FilesQuotaExceededException(
          size: source.size, usedBytes: q.usedBytes, quotaBytes: q.quotaBytes);
    }
    final id = uuidV7(now: _clock());
    final bytes = BytesBuilder(copy: false);
    await source.openRead().forEach(bytes.add);
    final pending = FileItem(
        info: _info(id, 'Me', source.size, pending: true),
        status: FileItemStatus.uploading,
        meta: FilesEngine.senderMeta(source),
        transfer: FileTransfer(
            direction: TransferDirection.upload,
            phase: TransferPhase.queued,
            totalBytes: source.size),
        fromSelf: true);
    _replace(pending);
    if (!await _progress(id, TransferDirection.upload, source.size)) {
      _setItems([for (final i in _state.items) if (i.id != id) i]);
      throw FileTransferCancelledException(id);
    }
    remoteBytes[id] = bytes.toBytes();
    _sources[id] = source;
    final done = FileItem(
        info: _info(id, 'Me', source.size),
        status: FileItemStatus.available,
        meta: pending.meta,
        transfer: FileTransfer(
            direction: TransferDirection.upload,
            phase: TransferPhase.completed,
            bytesDone: source.size,
            totalBytes: source.size),
        fromSelf: true);
    _replace(done);
    emit(_state.copyWith(
        quota: FilesQuota(
            usedBytes: _state.quota.usedBytes + source.size,
            quotaBytes: _state.quota.quotaBytes)));
    emitEvent(FileUploadedEvent(done));
    return done;
  }

  /// Marks the pending upload [fileId] as failed with [failure] (UI states).
  void failUpload(String fileId, FileFailure failure, FileSource source) {
    final item = _state.byId(fileId);
    if (item == null) return;
    _sources[fileId] = source;
    _replace(item.copyWith(
        status: FileItemStatus.uploadFailed,
        transfer: FileTransfer(
            direction: TransferDirection.upload,
            phase: TransferPhase.failed,
            totalBytes: item.size,
            failure: failure)));
    emitEvent(FileTransferFailedEvent(fileId, TransferDirection.upload, failure));
  }

  @override
  Future<String> download(String fileId,
      {String? directory, String? exactPath}) async {
    _check('download');
    final item = _state.byId(fileId);
    if (item == null || !remoteBytes.containsKey(fileId)) {
      throw FileGoneException(fileId);
    }
    switch (item.status) {
      case FileItemStatus.corrupted:
        throw FileCorruptedException(fileId, 'meta');
      case FileItemStatus.noKey:
        throw FileKeyMissingException(item.epoch);
      case FileItemStatus.expired:
        throw FileGoneException(fileId);
      default:
    }
    final dir = directory ?? defaultDirectory;
    if (exactPath == null && dir == null) {
      throw ArgumentError('directory or exactPath required');
    }
    if (!await _progress(fileId, TransferDirection.download, item.size)) {
      final cur = _state.byId(fileId);
      if (cur != null) _replace(cur.copyWith(clearTransfer: true));
      throw FileTransferCancelledException(fileId);
    }
    var path = exactPath;
    if (path == null) {
      final name = sanitizeFileName(item.name!);
      path = storage.join(dir!, name);
      for (var n = 1; await storage.exists(path!); n++) {
        path = storage.join(dir, fileNameWithSuffix(name, n));
      }
    }
    storage.files[path] = remoteBytes[fileId]!;
    final cur = _state.byId(fileId) ?? item;
    final done = cur.copyWith(
        transfer: FileTransfer(
            direction: TransferDirection.download,
            phase: TransferPhase.completed,
            bytesDone: item.size,
            totalBytes: item.size,
            savedPath: path));
    _replace(done);
    emitEvent(FileDownloadedEvent(done, path));
    return path;
  }

  @override
  Future<void> cancel(String fileId) async {
    _check('cancel');
    final t = _state.byId(fileId)?.transfer;
    if (t != null && t.isActive) _cancelled.add(fileId);
  }

  @override
  void forgetDownload(String fileId) {
    calls.add('forgetDownload');
    final cur = _state.byId(fileId);
    final t = cur?.transfer;
    if (t == null ||
        t.direction != TransferDirection.download ||
        t.phase != TransferPhase.completed) {
      return;
    }
    _replace(cur!.copyWith(clearTransfer: true));
  }

  @override
  Future<void> delete(String fileId) async {
    _check('delete');
    _cancelled.add(fileId);
    removeRemote(fileId);
  }

  @override
  Future<FileItem> retryUpload(String fileId) {
    _check('retryUpload');
    final src = _sources.remove(fileId);
    if (src == null) return Future.error(StateError('no failed upload'));
    _setItems([for (final i in _state.items) if (i.id != fileId) i]);
    return upload(src);
  }

  @override
  Future<void> refresh() async => _check('refresh');

  @override
  String? suggestedName(String fileId) {
    final n = _state.byId(fileId)?.name;
    return n == null ? null : sanitizeFileName(n);
  }

  Future<void> dispose() async {
    await _statesCtl.close();
    await _eventsCtl.close();
  }
}
