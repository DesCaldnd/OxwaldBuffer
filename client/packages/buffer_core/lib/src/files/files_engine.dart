import 'dart:async';
import 'dart:convert';
import 'dart:io' show FileSystemException;

import 'package:grpc/grpc.dart';

import '../api/errors.dart';
import '../api/transport_meter.dart' show TransportMeter;
import '../auth/auth_manager.dart';
import '../crypto/bytes.dart' show constantTimeEquals;
import '../crypto/envelope.dart' show CryptoFormatException;
import '../crypto/file_crypto.dart';
import '../crypto/primitives.dart' show CryptoAuthException;
import '../crypto/uuid.dart';
import '../gen/buffer/v1/errors.pbenum.dart';
import '../gen/buffer/v1/events.pb.dart';
import '../gen/buffer/v1/files.pbgrpc.dart';
import '../keys/key_manager.dart';
import '../sync/sync_engine.dart';
import 'buffer_files.dart';
import 'download_journal.dart';
import 'file_io.dart';
import 'models.dart';

part 'files_download.dart';

/// Files feed engine for one namespace session: listing with decrypted
/// names, live events, streaming uploads/downloads with progress,
/// cancellation, concurrency limits, resume (README §7.5; CONTRACT.md §11;
/// spec/crypto.md §13).
class FilesEngine implements BufferFiles, FileFeedListener {
  FilesEngine({
    required this.auth,
    required this.keys,
    required FileServiceClient client,
    this.storage = const LocalFileStorage(),
    DownloadJournal? journal,
    int uploadConcurrency = 2,
    int downloadConcurrency = 2,
    this.chunkSize = defaultFileChunkSize,
    this.pageSize = 100,
    this.maxOnlineRetries = 5,
    Delay? delay,
    DateTime Function()? clock,
    Stream<ConnectionStatus>? connection,
    ConnectionStatus? initialConnection,
    String? defaultDirectory,
    this.meter,
    this.idleTimeout = const Duration(seconds: 60),
    this.progressInterval = const Duration(milliseconds: 100),
  })  : _client = client,
        journal = journal ?? MemoryDownloadJournal(),
        _uploadSlots = _Slots(uploadConcurrency),
        _downloadSlots = _Slots(downloadConcurrency),
        _delay = delay ?? ((d) => Future<void>.delayed(d)),
        _clock = clock ?? DateTime.now,
        _online = connection == null ||
            (initialConnection ?? ConnectionStatus.online) ==
                ConnectionStatus.online,
        _defaultDir = defaultDirectory,
        _state = FilesState(defaultDirectory: defaultDirectory) {
    _subs.add(keys.keyAdded.listen(_onKeyAdded));
    if (connection != null) _subs.add(connection.listen(onConnection));
    _state = _state.copyWith(
        supported: _limitsSupport, maxFileBytes: _maxFileBytes, fileTtl: _ttl);
  }

  final AuthManager auth;
  final KeyManager keys;
  final FileStorage storage;
  final DownloadJournal journal;
  final FileServiceClient _client;
  final int chunkSize;
  final int pageSize;

  /// Upload backpressure: chunks are produced only while at most a few MiB
  /// are queued unsent (grpc-dart buffers request streams without limit).
  /// Null = no pacing (in-memory fakes).
  final TransportMeter? meter;

  /// Transfers have no overall deadline (4 GiB may take hours); a download
  /// that receives nothing, or an upload whose socket accepts nothing, for
  /// this long is aborted and retried as a network failure.
  final Duration idleTimeout;

  /// Transient failures tolerated per transfer while online (backoff
  /// 1 s → 30 s) before it fails with [FileTransferInterruptedException].
  final int maxOnlineRetries;
  final _Slots _uploadSlots;
  final _Slots _downloadSlots;
  final Delay _delay;
  final DateTime Function() _clock;

  final _subs = <StreamSubscription<Object?>>[];
  final _statesCtl = StreamController<FilesState>.broadcast();
  final _eventsCtl = StreamController<FileEvent>.broadcast();
  FilesState _state;
  final _items = <String, FileItem>{};
  final _gone = <String>{};
  final _requestedEpochs = <int>{};
  final _uploads = <String, _UploadJob>{};
  final _failedUploads = <String, FileSource>{};
  final _downloads = <String, _DownloadJob>{};
  final _waiters = <Completer<void>>{};
  Map<String, DownloadRecord>? _journal;
  bool _online;
  bool _disposed = false;
  bool _listed = false;
  Future<void>? _resyncing;

  @override
  FilesState get state => _state;
  @override
  Stream<FilesState> get states => _statesCtl.stream;
  @override
  Stream<FileEvent> get events => _eventsCtl.stream;

  String? _defaultDir;
  @override
  String? get defaultDirectory => _defaultDir;
  @override
  set defaultDirectory(String? d) {
    _defaultDir = d;
    _publish();
  }

  /// Epochs of live files (for the key-holder duty, contract v1.1 §5).
  Set<int> get liveEpochs => {
        for (final i in _items.values)
          if (i.info.hasReceivedAt()) i.epoch
      };

  String get _ns => auth.namespace;
  int get _maxFileBytes => auth.limits?.maxFileBytes.toInt() ?? 0;
  Duration get _ttl => Duration(seconds: auth.limits?.fileTtlSeconds ?? 0);
  bool? get _limitsSupport {
    final l = auth.limits;
    if (l == null) return null;
    return l.maxFileBytes.toInt() > 0;
  }

  // ------------------------------------------------------------ state

  void _publish({
    bool? supported,
    FilesQuota? quota,
    bool? loading,
  }) {
    if (_disposed) return;
    final list = _items.values.toList()
      ..sort((a, b) {
        final pa = a.info.hasReceivedAt() ? 1 : 0;
        final pb = b.info.hasReceivedAt() ? 1 : 0;
        if (pa != pb) return pa - pb;
        final t = b.time.compareTo(a.time);
        return t != 0 ? t : b.id.compareTo(a.id);
      });
    _state = FilesState(
      supported: supported ?? _state.supported,
      items: List.unmodifiable(list),
      quota: quota ?? _state.quota,
      maxFileBytes: _maxFileBytes,
      fileTtl: _ttl,
      loading: loading ?? _state.loading,
      defaultDirectory: _defaultDir,
    );
    _statesCtl.add(_state);
  }

  void _put(FileItem item) {
    _items[item.id] = item;
    _publish();
  }

  void _patch(String id, FileItem Function(FileItem) f) {
    final cur = _items[id];
    if (cur != null) _put(f(cur));
  }

  void _setTransfer(String id, FileTransfer t) =>
      _patch(id, (i) => i.copyWith(transfer: t));

  /// Running-transfer progress: stored at once, published at most every
  /// [progressInterval] (a 4 GiB file = 4096 chunks; each publish sorts the
  /// feed and rebuilds the UI). Phase changes publish immediately.
  void _setProgress(String id, FileTransfer t) {
    final cur = _items[id];
    if (cur == null) return;
    _items[id] = cur.copyWith(transfer: t);
    if (!_progressClock.isRunning ||
        _progressClock.elapsed >= progressInterval) {
      _progressClock
        ..reset()
        ..start();
      _progressTimer?.cancel();
      _progressTimer = null;
      _publish();
      return;
    }
    _progressTimer ??= Timer(progressInterval - _progressClock.elapsed, () {
      _progressTimer = null;
      _progressClock
        ..reset()
        ..start();
      _publish();
    });
  }

  /// Throttle of progress publications (zero = every chunk, tests).
  final Duration progressInterval;
  final _progressClock = Stopwatch();
  Timer? _progressTimer;

  void _emit(FileEvent e) {
    if (!_eventsCtl.isClosed) _eventsCtl.add(e);
  }

  void _adjustUsed(int delta) {
    final q = _state.quota;
    _publish(
        quota: FilesQuota(
            usedBytes: (q.usedBytes + delta) < 0 ? 0 : q.usedBytes + delta,
            quotaBytes: q.quotaBytes));
  }

  void _checkSupported() {
    if (_state.supported == false) throw const FilesUnsupportedException();
  }

  // ------------------------------------------------------------ classify

  void _requestKey(int epoch) {
    if (!_requestedEpochs.add(epoch)) return;
    unawaited(keys.requestKey(epoch: epoch).then((_) {}, onError: (Object _) {
      _requestedEpochs.remove(epoch);
    }));
  }

  /// Decrypts the meta of [info] and derives the display status.
  Future<FileItem> _classify(FileInfo info,
      {FileTransfer? transfer, bool? fromSelf, FileMeta? knownMeta}) async {
    final h = info.header;
    final prev = _items[h.fileId];
    final self = fromSelf ?? prev?.fromSelf ?? h.senderDeviceId == auth.deviceId;
    FileItem mk(FileItemStatus st, [FileMeta? m]) => FileItem(
        info: info,
        status: st,
        meta: m,
        transfer: transfer ?? prev?.transfer,
        fromSelf: self);
    var meta = knownMeta ?? prev?.meta;
    if (meta == null) {
      try {
        validateFileHeader(h);
      } on CryptoFormatException {
        return mk(FileItemStatus.corrupted);
      }
      final key = keys.keyFor(h.epoch);
      if (key == null) {
        _requestKey(h.epoch);
        return mk(FileItemStatus.noKey);
      }
      try {
        meta = await decryptFileMeta(key, _ns, h);
      } on Exception {
        return mk(FileItemStatus.corrupted);
      }
    }
    final exp = info.hasExpiresAt() ? info.expiresAt.toDateTime() : null;
    final expired = exp != null && !exp.isAfter(_clock());
    return mk(expired ? FileItemStatus.expired : FileItemStatus.available, meta);
  }

  Future<void> _onKeyAdded(int epoch) async {
    _requestedEpochs.remove(epoch);
    for (final i in _items.values.toList()) {
      if (i.status == FileItemStatus.noKey && i.epoch == epoch) {
        final c = await _classify(i.info);
        if (_items.containsKey(i.id)) _put(c);
      }
    }
    _resumeFromJournal();
  }

  // ------------------------------------------------------------ list

  @override
  Future<void> refresh() => resync(rethrowErrors: true);

  /// Lists every page of the feed; keeps pending uploads and transfer
  /// states. Called after each non-resumed Welcome ([FileFeedListener]).
  @override
  Future<void> resync({bool rethrowErrors = false}) {
    final running = _resyncing;
    if (running != null) return running;
    final f = _resyncing = _resync(rethrowErrors).whenComplete(() {
      _resyncing = null;
    });
    return f;
  }

  Future<void> _resync(bool rethrowErrors) async {
    if (_disposed) return;
    if (_limitsSupport == false) {
      _publish(supported: false);
      return;
    }
    _publish(loading: true);
    final infos = <FileInfo>[];
    ListFilesResponse? last;
    try {
      var token = '';
      for (var page = 0; page < 10000; page++) {
        final r = await auth.call(() => _client.listFiles(
            ListFilesRequest(pageSize: pageSize, pageToken: token)));
        infos.addAll(r.files);
        last = r;
        token = r.nextPageToken;
        if (token.isEmpty) break;
      }
    } on BufferApiException catch (e) {
      final unsupported = e.code == StatusCode.unimplemented;
      _publish(loading: false, supported: unsupported ? false : null);
      if (rethrowErrors && !unsupported) rethrow;
      if (rethrowErrors) throw const FilesUnsupportedException();
      return;
    }
    _requestedEpochs.clear();
    final ids = <String>{};
    final next = <String, FileItem>{};
    for (final info in infos) {
      final id = info.header.fileId;
      ids.add(id);
      _gone.remove(id);
      next[id] = await _classify(info);
    }
    if (_disposed) return;
    // Keep own pending uploads (not on the server yet).
    for (final i in _items.values) {
      if (!ids.contains(i.id) && !i.info.hasReceivedAt()) next[i.id] = i;
    }
    _items
      ..clear()
      ..addAll(next);
    _listed = true;
    _publish(
        loading: false,
        supported: true,
        quota: FilesQuota(
            usedBytes: last!.usedBytes.toInt(),
            quotaBytes: last.quotaBytes.toInt()));
    await _loadJournal();
    _resumeFromJournal();
  }

  // ------------------------------------------------------------ events

  @override
  void onFileAdded(FileInfo info) {
    final id = info.header.fileId;
    if (_gone.contains(id) || _disposed) return;
    unawaited(_classify(info).then((item) {
      if (_gone.contains(id) || _disposed) return;
      final prev = _items[id];
      final known = prev != null && prev.info.hasReceivedAt();
      var out = item;
      if (prev != null && prev.status == FileItemStatus.uploading) {
        // Our upload committed; its future finishes via the response.
        out = item.copyWith(meta: prev.meta, status: FileItemStatus.available);
      }
      _put(out);
      if (!known) {
        _adjustUsed(item.size);
        _emit(FileAddedEvent(out));
      }
    }));
  }

  @override
  void onFileDeleted(FileDeleted event) {
    final id = event.fileId;
    _gone.add(id);
    final item = _items.remove(id);
    if (item != null) {
      if (item.info.hasReceivedAt()) _adjustUsed(-item.size);
      _publish();
      _emit(FileDeletedEvent(id, event.reason, name: item.name));
    }
    final job = _downloads[id];
    if (job != null && job.waiting) job.gone = true;
    job?.wake();
    if (job == null) unawaited(_dropRecord(id));
  }

  /// Connection state of the session (from `SyncEngine.connectionChanges`):
  /// going online wakes every transfer waiting for the network.
  void onConnection(ConnectionStatus c) {
    _online = c == ConnectionStatus.online;
    if (_online) {
      for (final j in _downloads.values) {
        j.attempts = 0;
      }
      for (final j in _uploads.values) {
        j.attempts = 0;
      }
      for (final w in _waiters.toList()) {
        if (!w.isCompleted) w.complete();
      }
      _waiters.clear();
    }
  }

  /// Waits before retry attempt [attempt]: until online, then a backoff
  /// delay (1 s → 30 s). [wake] completes early (cancel / dispose).
  Future<void> _waitRetry(int attempt, Completer<void> wake) async {
    if (!_online) {
      _waiters.add(wake);
      await wake.future;
      return;
    }
    final secs = attempt <= 1 ? 1 : (1 << (attempt - 1)).clamp(1, 30);
    await Future.any([_delay(Duration(seconds: secs)), wake.future]);
  }

  // ------------------------------------------------------------ errors

  static bool _isTransient(Object e) =>
      e is _Truncated ||
      (e is BufferApiException && (e.isTransient || e.isTokenRetryable)) ||
      e is TimeoutException;

  FileFailure _map(Object e, String fileId, int size) {
    if (e is FileFailure) return e;
    if (e is BufferApiException) {
      if (e.isStorageFull) return const FileStorageFullException();
      switch (e.reason) {
        case ErrorReason.ERROR_REASON_FILE_TOO_LARGE:
          return FileTooLargeException(size, e.maxBytes ?? _maxFileBytes);
        case ErrorReason.ERROR_REASON_FILES_QUOTA_EXCEEDED:
          return FilesQuotaExceededException(
              size: size,
              usedBytes: int.tryParse(e.metadata['used_bytes'] ?? '') ??
                  _state.quota.usedBytes,
              quotaBytes: int.tryParse(e.metadata['quota_bytes'] ?? '') ??
                  _state.quota.quotaBytes);
        case ErrorReason.ERROR_REASON_FILE_NOT_FOUND:
          return FileGoneException(fileId);
        default:
          if (e.code == StatusCode.unimplemented) {
            return const FilesUnsupportedException();
          }
          return _isTransient(e)
              ? FileTransferInterruptedException(e)
              : FileServerException(e);
      }
    }
    if (e is CryptoAuthException ||
        e is FileSequenceException ||
        e is CryptoFormatException) {
      return FileCorruptedException(fileId, e);
    }
    if (e is FileSourceChangedException || e is FileSystemException) {
      return FileIoException(e);
    }
    if (e is _Truncated || e is TimeoutException) {
      return FileTransferInterruptedException(e);
    }
    return FileIoException(e);
  }

  // ------------------------------------------------------------ upload

  /// Meta sent for [src]: base name 1…1024 bytes, printable-ASCII mime.
  static FileMeta senderMeta(FileSource src) {
    var name = src.name;
    final slash = name.lastIndexOf(RegExp(r'[/\\]'));
    if (slash >= 0 && slash < name.length - 1) name = name.substring(slash + 1);
    name = String.fromCharCodes(
        name.runes.map((r) => r >= 0xd800 && r <= 0xdfff ? 0xfffd : r));
    if (name.isEmpty) name = fallbackFileName;
    if (utf8.encode(name).length > maxFileNameBytes) {
      final (stem, ext) = splitFileExtension(name);
      final sb = StringBuffer();
      var len = utf8.encode(ext).length;
      for (final r in stem.runes) {
        final n = utf8.encode(String.fromCharCode(r)).length;
        if (len + n > maxFileNameBytes) break;
        len += n;
        sb.writeCharCode(r);
      }
      name = '$sb$ext';
    }
    var mime = src.mime;
    if (mime.length > maxFileMimeBytes ||
        mime.codeUnits.any((c) => c < 0x20 || c > 0x7e)) {
      mime = 'application/octet-stream';
    }
    return FileMeta(name: name, mime: mime, mtimeMs: src.mtimeMs < 0 ? 0 : src.mtimeMs);
  }

  @override
  Future<FileItem> upload(FileSource source) async {
    _checkSupported();
    final size = source.size;
    final max = _maxFileBytes;
    if (max > 0 && size > max) throw FileTooLargeException(size, max);
    final q = _state.quota;
    if (q.quotaBytes > 0) {
      final pending =
          _uploads.values.fold<int>(0, (s, j) => s + j.source.size);
      if (q.usedBytes + pending + size > q.quotaBytes) {
        throw FilesQuotaExceededException(
            size: size, usedBytes: q.usedBytes + pending, quotaBytes: q.quotaBytes);
      }
    }
    if (keys.currentKey == null) throw FileKeyMissingException(keys.currentEpoch);
    return _runUpload(_UploadJob(source, senderMeta(source)));
  }

  @override
  Future<FileItem> retryUpload(String fileId) {
    final src = _failedUploads.remove(fileId);
    if (src == null) {
      return Future.error(StateError('no failed upload $fileId'));
    }
    _items.remove(fileId);
    _publish();
    return upload(src);
  }

  FileInfo _pendingInfo(String id, int size) {
    final h = newFileHeader(
        fileId: id,
        epoch: keys.currentEpoch,
        senderDeviceId: auth.deviceId ?? '',
        plaintextSize: size,
        chunkSize: chunkSize,
        createdAt: _clock());
    return FileInfo(
        header: h,
        senderDisplayName: auth.device.displayName,
        senderPlatform: auth.device.platform);
  }

  Future<FileItem> _runUpload(_UploadJob job) async {
    final size = job.source.size;
    while (true) {
      final prevId = job.fileId;
      final id = job.fileId = uuidV7(now: _clock());
      if (prevId != null) {
        _items.remove(prevId);
        _uploads.remove(prevId);
      }
      _uploads[id] = job;
      _put(FileItem(
          info: _pendingInfo(id, size),
          status: FileItemStatus.uploading,
          meta: job.meta,
          transfer: FileTransfer(
              direction: TransferDirection.upload,
              phase: TransferPhase.queued,
              totalBytes: size),
          fromSelf: true));
      final slot = job.slot = _uploadSlots.acquire();
      final granted = await slot.future;
      job.slot = null;
      Object? error;
      FileInfo? done;
      try {
        if (granted && !job.cancelled && !_disposed) {
          done = await _uploadOnce(job, id);
        }
      } catch (e) {
        error = e;
      } finally {
        if (granted) _uploadSlots.release();
      }
      if (done != null) return _uploadDone(job, done);
      if (job.cancelled || _disposed) {
        _uploads.remove(id);
        _items.remove(id);
        _publish();
        throw FileTransferCancelledException(id);
      }
      final committed = _items[id]?.info.hasReceivedAt() ?? false;
      if (committed) return _uploadDone(job, _items[id]!.info);
      if (_isTransient(error!)) {
        final progressed = job.progressed;
        job.progressed = false;
        job.attempts = progressed ? 1 : job.attempts + 1;
        if (!_online || job.attempts <= maxOnlineRetries) {
          _setTransfer(
              id,
              FileTransfer(
                  direction: TransferDirection.upload,
                  phase: TransferPhase.waitingForNetwork,
                  totalBytes: size));
          final w = job.wakeup = Completer<void>();
          await _waitRetry(job.attempts, w);
          job.wakeup = null;
          if (job.cancelled || _disposed) {
            _uploads.remove(id);
            _items.remove(id);
            _publish();
            throw FileTransferCancelledException(id);
          }
          continue;
        }
      }
      final failure = _map(error, id, size);
      _uploads.remove(id);
      _failedUploads[id] = job.source;
      _patch(
          id,
          (i) => i.copyWith(
              status: FileItemStatus.uploadFailed,
              transfer: FileTransfer(
                  direction: TransferDirection.upload,
                  phase: TransferPhase.failed,
                  totalBytes: size,
                  failure: failure)));
      _emit(FileTransferFailedEvent(id, TransferDirection.upload, failure));
      throw failure;
    }
  }

  FileItem _uploadDone(_UploadJob job, FileInfo info) {
    final id = info.header.fileId;
    _uploads.remove(id);
    final wasKnown = _items[id]?.info.hasReceivedAt() ?? false;
    final item = FileItem(
        info: info,
        status: FileItemStatus.available,
        meta: job.meta,
        transfer: FileTransfer(
            direction: TransferDirection.upload,
            phase: TransferPhase.completed,
            bytesDone: job.source.size,
            totalBytes: job.source.size),
        fromSelf: true);
    if (!_gone.contains(id)) {
      _put(item);
      if (!wasKnown) _adjustUsed(item.size);
    }
    _emit(FileUploadedEvent(item));
    return item;
  }

  /// One attempt: fresh header + nonces every time (spec §13.4).
  Future<FileInfo> _uploadOnce(_UploadJob job, String id,
      {bool retried = false}) async {
    final key = keys.currentKey;
    if (key == null) throw FileKeyMissingException(keys.currentEpoch);
    final size = job.source.size;
    final h = newFileHeader(
        fileId: id,
        epoch: keys.currentEpoch,
        senderDeviceId: auth.deviceId!,
        plaintextSize: size,
        chunkSize: chunkSize,
        createdAt: _clock());
    await encryptFileMeta(key, _ns, h, job.meta);
    job.sourceError = null;
    job.stalled = null;
    var sent = 0;
    void progress(TransferPhase p) => _setTransfer(
        id,
        FileTransfer(
            direction: TransferDirection.upload,
            phase: p,
            bytesDone: sent,
            totalBytes: size));
    progress(TransferPhase.running);

    Stream<UploadRequest> requests() async* {
      yield UploadRequest(header: h);
      final enc = FileEncryptor(namespace: _ns, key: key, header: h);
      try {
        await for (final c in enc.encryptStream(job.source.openRead())) {
          final m = meter;
          if (m != null) {
            try {
              await m.reserve(c.ciphertext.length, stall: idleTimeout);
            } on TimeoutException catch (e) {
              job.stalled = e;
              unawaited(job.call?.cancel());
              return;
            }
          }
          if (job.cancelled) return;
          sent += c.ciphertext.length - 16;
          job.progressed = true;
          _setProgress(
              id,
              FileTransfer(
                  direction: TransferDirection.upload,
                  phase: TransferPhase.running,
                  bytesDone: sent,
                  totalBytes: size));
          yield UploadRequest(chunk: c);
        }
      } catch (e) {
        // Not rethrown (would surface as an unhandled transport error):
        // abort the call and report after it failed.
        job.sourceError = e;
        unawaited(job.call?.cancel());
      }
    }

    try {
      final call = job.call = _client.upload(requests());
      final r = await guardGrpc(() => call);
      return r.file;
    } on BufferApiException catch (e) {
      final src = job.sourceError;
      if (src != null) throw FileIoException(src);
      if (job.cancelled) rethrow;
      final stalled = job.stalled;
      if (stalled != null) throw stalled;
      if (!retried && e.isTokenRetryable) {
        await auth.refresh();
        return _uploadOnce(job, id, retried: true);
      }
      final stale = e.has(ErrorReason.ERROR_REASON_STALE_EPOCH) ||
          e.has(ErrorReason.ERROR_REASON_NO_EPOCH);
      if (stale && !retried) {
        await keys.refreshDevices();
        await keys.syncEnvelopes();
        return _uploadOnce(job, id, retried: true);
      }
      await auth.handleError(e);
      rethrow;
    } catch (e) {
      final src = job.sourceError;
      if (src != null && e is! FileIoException) throw FileIoException(src);
      rethrow;
    } finally {
      job.call = null;
    }
  }

  // ------------------------------------------------------------ actions

  @override
  Future<void> cancel(String fileId) async {
    final up = _uploads[fileId];
    if (up != null) {
      up.cancelled = true;
      _uploadSlots.abandon(up.slot);
      up.call?.cancel();
      up.wake();
      return;
    }
    if (_failedUploads.remove(fileId) != null) {
      _items.remove(fileId);
      _publish();
      return;
    }
    final dl = _downloads[fileId];
    if (dl != null) {
      dl.cancelled = true;
      _downloadSlots.abandon(dl.slot);
      await dl.call?.cancel();
      dl.wake();
      return;
    }
    await _dropRecord(fileId);
  }

  @override
  Future<void> delete(String fileId) async {
    final item = _items[fileId];
    if (_uploads.containsKey(fileId) ||
        _failedUploads.containsKey(fileId) ||
        (item != null && !item.info.hasReceivedAt())) {
      await cancel(fileId);
      _items.remove(fileId);
      _publish();
      return;
    }
    _checkSupported();
    try {
      await auth.call(
          () => _client.deleteFile(DeleteFileRequest(fileId: fileId)));
    } on BufferApiException catch (e) {
      if (!e.has(ErrorReason.ERROR_REASON_FILE_NOT_FOUND)) rethrow;
    }
    if (_downloads.containsKey(fileId)) await cancel(fileId);
    _gone.add(fileId);
    final removed = _items.remove(fileId);
    if (removed != null && removed.info.hasReceivedAt()) {
      _adjustUsed(-removed.size);
    }
    _publish();
  }

  @override
  Future<String> download(String fileId,
      {String? directory, String? exactPath}) {
    try {
      return _download(fileId, directory: directory, exactPath: exactPath);
    } on Object catch (e) {
      return Future.error(e);
    }
  }

  Future<String> _download(String fileId,
      {String? directory, String? exactPath}) {
    final running = _downloads[fileId];
    if (running != null) return running.completer.future;
    _checkSupported();
    final item = _items[fileId];
    switch (item?.status) {
      case FileItemStatus.corrupted:
        throw FileCorruptedException(fileId, 'meta does not open');
      case FileItemStatus.noKey:
        _requestKey(item!.epoch);
        throw FileKeyMissingException(item.epoch);
      case FileItemStatus.expired:
        throw FileGoneException(fileId);
      case FileItemStatus.uploading || FileItemStatus.uploadFailed:
        throw StateError('file $fileId is not uploaded yet');
      case FileItemStatus.available || null:
        break;
    }
    if (_gone.contains(fileId)) throw FileGoneException(fileId);
    if (exactPath == null && (directory ?? defaultDirectory) == null) {
      throw ArgumentError('directory or exactPath (or defaultDirectory) required');
    }
    return _start(
        _DownloadJob(fileId, directory: directory, exactPath: exactPath));
  }

  @override
  String? suggestedName(String fileId) {
    final n = _items[fileId]?.meta?.name;
    return n == null ? null : sanitizeFileName(n);
  }

  /// Stops transfers without deleting partial downloads (they resume in
  /// the next session from the journal).
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _progressTimer?.cancel();
    for (final s in _subs) {
      await s.cancel();
    }
    for (final j in _uploads.values.toList()) {
      _uploadSlots.abandon(j.slot);
      j.call?.cancel();
      j.wake();
    }
    for (final j in _downloads.values.toList()) {
      _downloadSlots.abandon(j.slot);
      await j.call?.cancel();
      j.wake();
    }
    for (final w in _waiters) {
      if (!w.isCompleted) w.complete();
    }
    _waiters.clear();
    await _statesCtl.close();
    await _eventsCtl.close();
  }
}

class _UploadJob {
  _UploadJob(this.source, this.meta);
  final FileSource source;
  final FileMeta meta;
  String? fileId;
  bool cancelled = false;
  bool progressed = false;
  int attempts = 0;
  Object? sourceError;

  /// The socket accepted nothing for [FilesEngine.idleTimeout].
  TimeoutException? stalled;
  ResponseFuture<UploadResponse>? call;
  Completer<void>? wakeup;
  Completer<bool>? slot;

  void wake() {
    final w = wakeup;
    if (w != null && !w.isCompleted) w.complete();
  }
}

/// Counting semaphore (FIFO) whose waiters can be abandoned.
class _Slots {
  _Slots(this._free);
  int _free;
  final _queue = <Completer<bool>>[];

  /// Completes with true when a slot is granted (call [release] later), or
  /// false when [abandon]ed while waiting.
  Completer<bool> acquire() {
    final c = Completer<bool>();
    if (_free > 0) {
      _free--;
      c.complete(true);
    } else {
      _queue.add(c);
    }
    return c;
  }

  void abandon(Completer<bool>? c) {
    if (c != null && _queue.remove(c)) c.complete(false);
  }

  void release() {
    if (_queue.isNotEmpty) {
      _queue.removeAt(0).complete(true);
    } else {
      _free++;
    }
  }
}

/// The download stream ended before the last chunk (resumable).
class _Truncated implements Exception {
  const _Truncated();
  @override
  String toString() => 'download stream truncated';
}

/// The resumed FileInfo differs from the first attempt: restart from 0.
class _Restart implements Exception {
  const _Restart();
}
