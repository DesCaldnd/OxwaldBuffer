import 'dart:async';
import 'dart:convert';
import 'dart:io' show FileSystemException;
import 'dart:typed_data';

import 'package:grpc/grpc.dart';

import '../api/errors.dart';
import '../api/transport_meter.dart' show TransportMeter;
import '../auth/auth_manager.dart';
import '../crypto/bytes.dart' show constantTimeEquals;
import '../crypto/envelope.dart' show CryptoFormatException;
import '../crypto/file_crypto.dart';
import '../crypto/primitives.dart' show CryptoAuthException;
import '../crypto/signing.dart';
import '../crypto/uuid.dart';
import '../gen/buffer/v1/clips.pb.dart' show ContentSignature;
import '../gen/buffer/v1/errors.pbenum.dart';
import '../gen/buffer/v1/events.pb.dart';
import '../gen/buffer/v1/files.pbgrpc.dart';
import '../keys/key_manager.dart';
import '../sync/sync_engine.dart';
import 'buffer_files.dart';
import 'download_journal.dart';
import 'file_io.dart';
import 'models.dart';
import 'upload_journal.dart';

export 'upload_journal.dart';

part 'files_download.dart';

/// Re-opens the source of a journaled upload after an app restart (null =
/// not available any more: the upload is dropped).
typedef UploadSourceResolver = Future<FileSource?> Function(
    UploadRecord record);

/// Files feed engine for one namespace session: listing with decrypted
/// names, live events, streaming uploads/downloads with progress,
/// cancellation, concurrency limits, resume (README §7.5; CONTRACT.md §11;
/// spec/crypto.md §13).
///
/// Contract v1.2: uploads carry a signature trailer when the device has a
/// registered signing key and downloads verify it ([FileItem.signature]);
/// interrupted uploads resume from the server's `next_chunk` when
/// `ServerLimits.upload_resume_seconds > 0` (CONTRACT.md §13.8), also after
/// an app restart via [uploadJournal] + [resolveUploadSource].
class FilesEngine implements BufferFiles, FileFeedListener {
  FilesEngine({
    required this.auth,
    required this.keys,
    required FileServiceClient client,
    this.storage = const LocalFileStorage(),
    DownloadJournal? journal,
    UploadJournal? uploadJournal,
    UploadSourceResolver? resolveUploadSource,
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
        uploadJournal = uploadJournal ?? MemoryUploadJournal(),
        resolveUploadSource = resolveUploadSource ?? defaultUploadSource,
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

  /// Write-ahead journal of resumable uploads (spec §13.8).
  final UploadJournal uploadJournal;

  /// Re-opens journaled upload sources after a restart.
  final UploadSourceResolver resolveUploadSource;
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
  /// Resumable uploads are available (v1.2 server,
  /// `upload_resume_seconds > 0`).
  bool get uploadResumeSupported =>
      auth.supportsV12 && (auth.limits?.uploadResumeSeconds ?? 0) > 0;

  /// Signing seed when content is signed (registered key, spec §15.4).
  Uint8List? get _signingSeed =>
      auth.supportsV12 && auth.signingKeyRegistered ? auth.signingSeed : null;

  /// Default [UploadSourceResolver]: [UploadRecord.sourceKey] is a
  /// filesystem path whose size and mtime must be unchanged.
  static Future<FileSource?> defaultUploadSource(UploadRecord r) async {
    final key = r.sourceKey;
    if (key == null) return null;
    try {
      final src = await LocalFileSource.open(key, name: r.name, mime: r.mime);
      if (src.size != r.size || src.mtimeMs != r.mtimeMs) return null;
      return src;
    } on Object {
      return null;
    }
  }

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
    await _resumeUploadsFromJournal();
  }

  /// Shows the feed restored from the local cache until the first listing
  /// ([resync] replaces it: files deleted meanwhile disappear). Names are
  /// decrypted again with K_ns; expired files are skipped. Ignored once
  /// the feed was listed or has items. No events are emitted.
  Future<void> seed(Iterable<CachedFileEntry> files, {FilesQuota? quota}) async {
    if (_listed || _items.isNotEmpty || _disposed) return;
    final next = <String, FileItem>{};
    for (final f in files) {
      final id = f.info.header.fileId;
      if (_gone.contains(id) || !f.info.hasReceivedAt()) continue;
      final item = await _classify(f.info, fromSelf: f.fromSelf);
      if (item.status == FileItemStatus.expired) continue;
      next[id] = f.signature == null
          ? item
          : item.copyWith(signature: f.signature);
    }
    if (_listed || _items.isNotEmpty || _disposed) return;
    _items.addAll(next);
    _publish(supported: true, quota: quota);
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
      e is _OffsetMismatch ||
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
    if (e is _Truncated || e is TimeoutException || e is _OffsetMismatch) {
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

  FileInfo _pendingInfo(String id, int size, [FileHeader? header]) {
    final h = header ??
        newFileHeader(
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

  Future<void> _dropUploadRecord(String fileId) async {
    try {
      await uploadJournal.remove(fileId);
    } on Object {
      // best effort: a stale record is dropped at the next resume attempt
    }
  }

  /// Releases the server's kept partial upload [fileId] and its quota
  /// reservation (a cancelled or abandoned upload that will not be resumed).
  /// The server answers FILE_NOT_FOUND either way; best effort: otherwise
  /// the partial expires with the resume window.
  Future<void> _abortServerPartial(String fileId) async {
    if (_disposed || !uploadResumeSupported) return;
    try {
      await auth.call(
          () => _client.deleteFile(DeleteFileRequest(fileId: fileId)));
    } on Object {
      // FILE_NOT_FOUND (expected), offline, …
    }
  }

  bool _resumingUploads = false;

  /// After a listing: continues journaled uploads of a previous session
  /// (spec §13.8) whose source can be re-opened; drops the others and
  /// those already committed.
  Future<void> _resumeUploadsFromJournal() async {
    if (_disposed || !_listed || _resumingUploads) return;
    _resumingUploads = true;
    try {
      final Map<String, UploadRecord> recs;
      try {
        recs = await uploadJournal.load();
      } on Object {
        return;
      }
      for (final r in recs.values) {
        if (_disposed) return;
        final id = r.fileId;
        if (_uploads.containsKey(id) || _failedUploads.containsKey(id)) {
          continue;
        }
        final listed = _items[id];
        if ((listed != null && listed.info.hasReceivedAt()) ||
            !uploadResumeSupported) {
          await _dropUploadRecord(id);
          continue;
        }
        FileSource? src;
        try {
          src = await resolveUploadSource(r);
        } on Object {
          src = null;
        }
        if (src == null || src.size != r.size || _disposed) {
          await _dropUploadRecord(id);
          unawaited(_abortServerPartial(id));
          continue;
        }
        if (_uploads.containsKey(id)) continue;
        final job = _UploadJob(
            src, FileMeta(name: r.name, mime: r.mime, mtimeMs: r.mtimeMs))
          ..fileId = id
          ..resumeId = id
          ..header = r.header
          ..hashes = [...r.chunkHashes]
          ..persisted = true;
        unawaited(_runUpload(job).then((_) {}, onError: (Object _) {}));
      }
    } finally {
      _resumingUploads = false;
    }
  }

  Future<FileItem> _runUpload(_UploadJob job) async {
    final size = job.source.size;
    while (true) {
      final resumeId = job.resumeId;
      final String id;
      if (resumeId != null) {
        id = job.fileId = resumeId;
      } else {
        final prevId = job.fileId;
        id = job.fileId = uuidV7(now: _clock());
        if (prevId != null) {
          _items.remove(prevId);
          _uploads.remove(prevId);
          unawaited(_dropUploadRecord(prevId));
        }
      }
      _uploads[id] = job;
      _put(FileItem(
          info: _pendingInfo(
              id, size, resumeId != null ? job.header : null),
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
        // Disposed (session closed): keep the journal for the next session.
        if (job.cancelled) {
          await _dropUploadRecord(id);
          unawaited(_abortServerPartial(id));
        }
        throw FileTransferCancelledException(id);
      }
      final committed = _items[id]?.info.hasReceivedAt() ?? false;
      if (committed) return _uploadDone(job, _items[id]!.info);
      if (error is _RestartUpload) {
        // Not resumable (source changed, partial gone, header differs):
        // new file id + fresh nonces, immediately.
        job
          ..resumeId = null
          ..header = null
          ..hashes = []
          ..persisted = false
          ..offsetMismatches = 0;
        continue;
      }
      if (_isTransient(error!)) {
        final progressed = job.progressed;
        job.progressed = false;
        job.attempts = progressed ? 1 : job.attempts + 1;
        job.resumeId = uploadResumeSupported &&
                job.persisted &&
                job.header?.fileId == id
            ? id
            : null;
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
            if (job.cancelled) {
              await _dropUploadRecord(id);
              unawaited(_abortServerPartial(id));
            }
            throw FileTransferCancelledException(id);
          }
          continue;
        }
      }
      final failure = _map(error, id, size);
      _uploads.remove(id);
      await _dropUploadRecord(id);
      unawaited(_abortServerPartial(id));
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

  Future<FileItem> _uploadDone(_UploadJob job, FileInfo info) async {
    final id = info.header.fileId;
    _uploads.remove(id);
    await _dropUploadRecord(id);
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
        fromSelf: true,
        signature: job.signed || info.signed
            ? SignatureStatus.verified
            : SignatureStatus.unverified);
    if (!_gone.contains(id)) {
      _put(item);
      if (!wasKnown) _adjustUsed(item.size);
    }
    _emit(FileUploadedEvent(item));
    return item;
  }

  /// `GetUploadStatus` (null = nothing to resume: unknown / expired partial,
  /// or a server without the RPC).
  Future<GetUploadStatusResponse?> _uploadStatus(String id) async {
    try {
      return await auth.call(() =>
          _client.getUploadStatus(GetUploadStatusRequest(fileId: id)));
    } on BufferApiException catch (e) {
      if (e.has(ErrorReason.ERROR_REASON_UPLOAD_NOT_FOUND) ||
          e.code == StatusCode.unimplemented ||
          e.code == StatusCode.notFound) {
        return null;
      }
      rethrow;
    }
  }

  /// One attempt. A fresh attempt uses a new header + nonces (spec §13.4);
  /// a resumed one (spec §13.8) re-uses the persisted header after
  /// `GetUploadStatus` confirmed it bit-exactly and re-sends from
  /// `next_chunk`, checking every re-encrypted chunk against its persisted
  /// hash before it is sent.
  Future<FileInfo> _uploadOnce(_UploadJob job, String id,
      {bool retried = false}) async {
    final resume = job.resumeId == id && job.header?.fileId == id;
    final size = job.source.size;
    final FileHeader h;
    final Uint8List key;
    var from = 0;
    if (resume) {
      final st = await _uploadStatus(id);
      if (st == null) throw const _RestartUpload();
      if (st.state == UploadState.UPLOAD_STATE_COMMITTED && st.hasFile()) {
        return st.file;
      }
      final hh = job.header!;
      final k = keys.keyFor(hh.epoch);
      if (st.state != UploadState.UPLOAD_STATE_PARTIAL ||
          st.header != hh ||
          st.nextChunk > job.hashes.length ||
          st.nextChunk > hh.chunkCount ||
          k == null) {
        throw const _RestartUpload();
      }
      h = hh;
      key = k;
      from = st.nextChunk;
    } else {
      final k = keys.currentKey;
      if (k == null) throw FileKeyMissingException(keys.currentEpoch);
      key = k;
      h = newFileHeader(
          fileId: id,
          epoch: keys.currentEpoch,
          senderDeviceId: auth.deviceId!,
          plaintextSize: size,
          chunkSize: chunkSize,
          createdAt: _clock());
      await encryptFileMeta(key, _ns, h, job.meta);
      job
        ..header = null
        ..hashes = []
        ..persisted = false;
    }
    final persist = resume || uploadResumeSupported;
    final seed = _signingSeed;
    job
      ..sourceError = null
      ..stalled = null
      ..mismatch = false
      ..signed = seed != null;
    var sent = from * h.chunkSize;
    if (sent > size) sent = size;
    _setTransfer(
        id,
        FileTransfer(
            direction: TransferDirection.upload,
            phase: TransferPhase.running,
            bytesDone: sent,
            totalBytes: size));

    Stream<UploadRequest> requests() async* {
      try {
        if (resume) {
          yield UploadRequest(
              resume: UploadResume(fileId: id, fromChunk: from));
        } else {
          if (persist) {
            // Write-ahead: the header is durable before it is sent.
            final src = job.source;
            await uploadJournal.put(UploadRecord(
                fileId: id,
                header: h,
                name: job.meta.name,
                mime: job.meta.mime,
                size: size,
                mtimeMs: src.mtimeMs,
                sourceKey: src is ReopenableFileSource ? src.reopenKey : null));
            job
              ..header = h
              ..persisted = true;
          }
          yield UploadRequest(header: h);
        }
        final hasher = ChunkHasher();
        for (var i = 0; i < from; i++) {
          hasher.addHash(job.hashes[i]);
        }
        if (from < h.chunkCount) {
          final enc = FileEncryptor(namespace: _ns, key: key, header: h);
          await for (final c in enc.encryptStream(job.source.openRead(),
              fromChunk: from)) {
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
            final ch = await hasher.add(c.ciphertext);
            if (c.index < job.hashes.length) {
              // Resumed: identical ciphertext only (nonce safety).
              if (!constantTimeEquals(ch, job.hashes[c.index])) {
                job.mismatch = true;
                unawaited(job.call?.cancel());
                return;
              }
            } else if (job.persisted) {
              await uploadJournal.addChunkHash(id, c.index, ch);
              job.hashes.add(ch);
            }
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
        }
        if (seed != null) {
          final sig = await signFileHash(seed, _ns, h, await hasher.sum());
          yield UploadRequest(signature: ContentSignature(signature: sig));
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
      if (job.mismatch) throw const _RestartUpload();
      job.offsetMismatches = 0;
      return r.file;
    } on BufferApiException catch (e) {
      final src = job.sourceError;
      if (src != null) {
        if (resume && src is FileSourceChangedException) {
          throw const _RestartUpload();
        }
        throw FileIoException(src);
      }
      if (job.mismatch) throw const _RestartUpload();
      if (job.cancelled) rethrow;
      final stalled = job.stalled;
      if (stalled != null) throw stalled;
      if (!retried && e.isTokenRetryable) {
        await auth.refresh();
        return _uploadOnce(job, id, retried: true);
      }
      if (resume) {
        if (e.has(ErrorReason.ERROR_REASON_UPLOAD_NOT_FOUND)) {
          throw const _RestartUpload();
        }
        if (e.has(ErrorReason.ERROR_REASON_FILE_ALREADY_EXISTS)) {
          final st = await _uploadStatus(id);
          if (st != null &&
              st.state == UploadState.UPLOAD_STATE_COMMITTED &&
              st.hasFile()) {
            return st.file;
          }
          throw const _RestartUpload();
        }
        if (e.has(ErrorReason.ERROR_REASON_UPLOAD_OFFSET_MISMATCH)) {
          // Another stream of this upload is still open on the server
          // (e.g. our broken one not yet detected): retry a few times.
          if (++job.offsetMismatches >= 3) throw const _RestartUpload();
          throw _OffsetMismatch(e);
        }
      }
      final stale = e.has(ErrorReason.ERROR_REASON_STALE_EPOCH) ||
          e.has(ErrorReason.ERROR_REASON_NO_EPOCH);
      if (stale && !retried) {
        await keys.refreshDevices();
        await keys.syncEnvelopes();
        // The partial (if any) was discarded: new header with the new key.
        job.resumeId = null;
        return _uploadOnce(job, id, retried: true);
      }
      await auth.handleError(e);
      rethrow;
    } catch (e) {
      final src = job.sourceError;
      if (src != null && e is! FileIoException && e is! _RestartUpload) {
        throw FileIoException(src);
      }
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
      unawaited(_dropUploadRecord(fileId));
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
  void forgetDownload(String fileId) {
    final t = _items[fileId]?.transfer;
    if (t == null ||
        t.direction != TransferDirection.download ||
        t.phase != TransferPhase.completed) {
      return;
    }
    _patch(fileId, (i) => i.copyWith(clearTransfer: true));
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

  /// Resume this file id in the next attempt (spec §13.8).
  String? resumeId;

  /// Header of the current file id, persisted in the journal.
  FileHeader? header;

  /// Persisted `chunk_hash_i` of [header] (index order).
  List<Uint8List> hashes = [];

  /// [header] and [hashes] are in the upload journal.
  bool persisted = false;

  /// A re-encrypted chunk did not match its persisted hash.
  bool mismatch = false;

  /// This attempt sends a signature trailer.
  bool signed = false;

  /// Consecutive `UPLOAD_OFFSET_MISMATCH` answers.
  int offsetMismatches = 0;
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

/// A resumable upload cannot be resumed safely: restart with a new file id
/// and fresh nonces (spec §13.8).
class _RestartUpload implements Exception {
  const _RestartUpload();
}

/// `UPLOAD_OFFSET_MISMATCH` (a concurrent / stale resume stream): retried.
class _OffsetMismatch implements Exception {
  const _OffsetMismatch(this.error);
  final BufferApiException error;
  @override
  String toString() => 'upload offset mismatch: $error';
}
