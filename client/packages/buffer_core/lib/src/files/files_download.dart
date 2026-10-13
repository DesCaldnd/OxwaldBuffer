part of 'files_engine.dart';

/// Suffix of temporary download files (`<target>.bufferpart`).
const partSuffix = '.bufferpart';

class _DownloadJob {
  _DownloadJob(this.fileId, {this.directory, this.exactPath, this.auto = false});
  final String fileId;
  final String? directory;
  final String? exactPath;

  /// Started from the journal (resume after restart), not by the user.
  final bool auto;
  final completer = Completer<String>();

  /// Signature check of the completed download (spec §15.4).
  SignatureStatus? signature;

  /// Content digest of the completed download (serving to nearby devices).
  FileDigest? digest;
  bool cancelled = false;
  bool gone = false;
  bool waiting = false;
  bool progressed = false;
  int attempts = 0;
  ResponseStream<DownloadResponse>? call;

  /// Closes a running download from a nearby device.
  Future<void> Function()? abort;

  /// Nearby device of the running attempt (null = server).
  String? peer;

  /// Peers that refused / failed since the last server attempt.
  final triedPeers = <String>{};

  /// Peers whose data did not verify: never asked again for this file.
  final bannedPeers = <String>{};
  Completer<void>? wakeup;
  Completer<bool>? slot;

  void wake() {
    final w = wakeup;
    if (w != null && !w.isCompleted) w.complete();
  }
}

/// Chunk hashes are persisted with the download record every this many
/// chunks (and when a download is interrupted).
const _hashCheckpoint = 32;

extension _Downloads on FilesEngine {
  Future<Map<String, DownloadRecord>> _loadJournal() async =>
      _journal ??= await journal.load();

  Future<void> _putRecord(DownloadRecord r) async {
    (await _loadJournal())[r.fileId] = r;
    await journal.put(r);
  }

  /// Deletes the partial file and forgets the record.
  Future<void> _dropRecord(String fileId) async {
    final r = (await _loadJournal()).remove(fileId);
    if (r == null) return;
    await journal.remove(fileId);
    try {
      await storage.delete(r.tempPath);
    } on Object {
      // best effort
    }
  }

  /// After a listing / new key: resume journaled downloads of live files,
  /// drop those of files that are gone (spec §13.5 stale temp files).
  void _resumeFromJournal() {
    final j = _journal;
    if (j == null || !_listed || _disposed) return;
    for (final r in j.values.toList()) {
      if (_downloads.containsKey(r.fileId)) continue;
      final item = _items[r.fileId];
      if (item == null || item.status == FileItemStatus.expired ||
          item.status == FileItemStatus.corrupted) {
        unawaited(_dropRecord(r.fileId));
      } else if (item.status == FileItemStatus.available) {
        unawaited(_start(_DownloadJob(r.fileId, auto: true))
            .then((_) {}, onError: (Object _) {}));
      }
    }
  }

  Future<String> _start(_DownloadJob job) {
    _downloads[job.fileId] = job;
    _setTransfer(
        job.fileId,
        FileTransfer(
            direction: TransferDirection.download,
            phase: TransferPhase.queued,
            totalBytes: _items[job.fileId]?.size ?? 0));
    unawaited(_runDownload(job));
    return job.completer.future;
  }

  FileTransfer _dl(TransferPhase p, int done, int total,
          {Object? failure, String? path, bool local = false}) =>
      FileTransfer(
          direction: TransferDirection.download,
          phase: p,
          bytesDone: done,
          totalBytes: total,
          failure: failure,
          savedPath: path,
          local: local);

  Future<void> _runDownload(_DownloadJob job) async {
    final id = job.fileId;
    while (true) {
      final slot = job.slot = _downloadSlots.acquire();
      final granted = await slot.future;
      job.slot = null;
      Object? error;
      String? path;
      try {
        if (granted && !job.cancelled && !job.gone && !_disposed) {
          path = await _downloadOnce(job);
        }
      } catch (e) {
        error = e;
      } finally {
        if (granted) _downloadSlots.release();
        job.call = null;
        job.abort = null;
      }
      if (path != null) {
        _downloads.remove(id);
        final size = _items[id]?.size ?? 0;
        final sig = job.signature;
        if (sig != null || job.digest != null) {
          _patch(id, (i) => i.copyWith(signature: sig, digest: job.digest));
        }
        _setTransfer(
            id,
            _dl(TransferPhase.completed, size, size,
                path: path, local: job.peer != null));
        final item = _items[id];
        if (item != null) _emit(FileDownloadedEvent(item, path));
        job.completer.complete(path);
        return;
      }
      if (error is _Restart) continue;
      if (_disposed && !job.cancelled) {
        // Session closed: keep the partial file for the next session.
        _downloads.remove(id);
        job.completer.completeError(FileTransferInterruptedException(
            error ?? StateError('session closed')));
        return;
      }
      if (job.cancelled) {
        _downloads.remove(id);
        await _dropRecord(id);
        _patch(id, (i) => i.copyWith(clearTransfer: true));
        job.completer.completeError(FileTransferCancelledException(id));
        return;
      }
      if (error is _PeerFailed && !job.gone) {
        // Transparent fallback: another peer or the server, from the
        // verified chunks on.
        final p = job.peer;
        if (p != null) (error.banned ? job.bannedPeers : job.triedPeers).add(p);
        continue;
      }
      final e = job.gone ? FileGoneException(id) : error!;
      if (FilesEngine._isTransient(e)) {
        if (e is BufferApiException && e.isTokenRetryable) {
          try {
            await auth.refresh();
            continue;
          } on Object catch (re) {
            error = re;
          }
        }
        final progressed = job.progressed;
        job.progressed = false;
        job.attempts = progressed ? 1 : job.attempts + 1;
        if (error is! SessionEndedException &&
            (!_online || job.attempts <= maxOnlineRetries)) {
          final cur = _items[id]?.transfer;
          _setTransfer(
              id,
              _dl(TransferPhase.waitingForNetwork, cur?.bytesDone ?? 0,
                  cur?.totalBytes ?? 0));
          job.waiting = true;
          final w = job.wakeup = Completer<void>();
          // The server failed: nearby peers may be asked again.
          job.triedPeers.clear();
          await _waitRetry(job.attempts, w,
              peerPossible: _pickPeer(job, _items[id]) != null);
          job.wakeup = null;
          job.waiting = false;
          continue;
        }
      }
      final failure = _map(e, id, _items[id]?.size ?? 0);
      if (failure is FileGoneException || failure is FileCorruptedException) {
        await _dropRecord(id);
      }
      if (failure is FileCorruptedException) {
        _patch(id, (i) => i.copyWith(status: FileItemStatus.corrupted));
      }
      _downloads.remove(id);
      final cur = _items[id]?.transfer;
      _setTransfer(
          id,
          _dl(TransferPhase.failed, cur?.bytesDone ?? 0, cur?.totalBytes ?? 0,
              failure: failure));
      _emit(FileTransferFailedEvent(id, TransferDirection.download, failure));
      job.completer.completeError(failure);
      return;
    }
  }

  /// Picks a free name in [dir]: the sanitized name, then " (n)" suffixes
  /// (spec §13.6); also avoids targets of other running downloads.
  Future<String> _freeTarget(String dir, String name) async {
    final taken = {
      for (final r in (_journal ?? const {}).values) r.targetPath,
    };
    for (var n = 0; n < 100000; n++) {
      final cand = storage.join(dir, n == 0 ? name : fileNameWithSuffix(name, n));
      if (taken.contains(cand)) continue;
      if (await storage.exists(cand)) continue;
      if (await storage.exists(_tempFor(dir, cand, ''))) continue;
      return cand;
    }
    throw FileIoException(StateError('no free file name in the folder'));
  }

  /// `<target>.bufferpart`, or a hidden id-based name if that would exceed
  /// 255 bytes.
  String _tempFor(String dir, String target, String fileId) {
    final base = target.substring(target.lastIndexOf(RegExp(r'[/\\]')) + 1);
    if (utf8.encode(base).length + partSuffix.length <= maxSavedFileNameBytes ||
        fileId.isEmpty) {
      return '$target$partSuffix';
    }
    return storage.join(dir, '.$fileId$partSuffix');
  }

  Future<String> _downloadOnce(_DownloadJob job) async {
    final id = job.fileId;
    var rec = (await _loadJournal())[id];
    if (rec != null && !job.auto) {
      final wantDir = job.exactPath == null ? (job.directory ?? defaultDirectory) : null;
      final same = job.exactPath != null
          ? rec.exactPath && rec.targetPath == job.exactPath
          : !rec.exactPath &&
              rec.targetPath.startsWith(storage.join(wantDir ?? '', ''));
      if (!same) {
        await _dropRecord(id);
        rec = null;
      }
    }
    final listed = _items[id]?.info;
    if (rec != null && listed != null && listed.hasReceivedAt()) {
      // Cheap pre-check against the listed header (avoids opening and
      // abandoning a stream); the FileInfo of the stream is checked again.
      final a = await fileHeaderFingerprint(_ns, rec.header);
      final b = await fileHeaderFingerprint(_ns, listed.header);
      if (!constantTimeEquals(a, b)) {
        await _dropRecord(id);
        rec = null;
      }
    }
    var from = 0;
    if (rec != null) {
      final len = await storage.length(rec.tempPath) ?? 0;
      from = resumeChunk(rec.header, len);
      // chunks_hash needs the hash of every earlier chunk (spec §15.4).
      if (from > rec.chunkHashes.length) from = rec.chunkHashes.length;
    }
    // A nearby copy (spec/lan.md), verified exactly like a server
    // download; any failure falls back to another peer or the server.
    final known = _items[id];
    final holder = job.peer = _pickPeer(job, known);
    final viaPeer = holder != null;
    // Peers send the trailer they hold; the server only when asked.
    final withSig = viaPeer || auth.signaturesExpected; // sticky
    final Stream<DownloadResponse> source;
    ResponseStream<DownloadResponse>? call;
    if (viaPeer) {
      source = peers!.openFile(holder, id, from);
    } else {
      source = call = job.call = _client.download(DownloadRequest(
          fileId: id,
          fromChunk: from,
          includeSignature: auth.signaturesExpected ? true : null));
    }
    final it = StreamIterator(source);
    job.abort = it.cancel;
    Future<bool> next() async {
      if (!viaPeer) return _next(it);
      // Timeouts: the transport's (first answer after the holder's
      // verification pass, then per frame).
      try {
        return await it.moveNext();
      } on Object catch (e) {
        throw _PeerFailed(e);
      }
    }

    Never peerFailed(Object e, {bool banned = false}) =>
        throw _PeerFailed(e, banned: banned);
    FileSink? sink;
    var finished = false;
    final hashes = <Uint8List>[];
    var saved = 0;
    try {
      if (!await next()) {
        if (viaPeer) peerFailed(const _Truncated());
        throw const _Truncated();
      }
      final first = it.current;
      if (!first.hasInfo()) throw FileSequenceException('missing FileInfo');
      final info = first.info;
      final h = info.header;
      validateFileHeader(h);
      if (h.fileId != id) throw FileSequenceException('file id mismatch');
      if (viaPeer) {
        // Exactly the file we know (header incl. meta).
        final k = known?.info.header;
        if (k != null &&
            !constantTimeEquals(await fileHeaderFingerprint(_ns, k),
                await fileHeaderFingerprint(_ns, h))) {
          throw FileSequenceException('peer header differs');
        }
      }
      final key = keys.keyFor(h.epoch);
      if (key == null) {
        _requestKey(h.epoch);
        throw FileKeyMissingException(h.epoch);
      }
      final meta = await decryptFileMeta(key, _ns, h);
      if (rec != null) {
        final a = await fileHeaderFingerprint(_ns, rec.header);
        final b = await fileHeaderFingerprint(_ns, h);
        if (!constantTimeEquals(a, b)) {
          await _dropRecord(id);
          throw const _Restart();
        }
      } else {
        if (from != 0) throw const _Restart();
        final String target;
        final String dir;
        final exact = job.exactPath;
        final name = sanitizeFileName(meta.name);
        if (exact != null) {
          target = exact;
          final cut = exact.lastIndexOf(RegExp(r'[/\\]'));
          dir = cut < 0 ? '' : exact.substring(0, cut);
        } else {
          dir = job.directory ?? defaultDirectory!;
          target = await _freeTarget(dir, name);
        }
        rec = DownloadRecord(
            fileId: id,
            header: h,
            tempPath: _tempFor(dir, target, id),
            targetPath: target,
            exactPath: exact != null,
            name: name);
        await _putRecord(rec);
      }
      final size = h.plaintextSize.toInt();
      var done = from * h.chunkSize;
      _setTransfer(id, _dl(TransferPhase.running, done, size, local: viaPeer));
      sink = await storage.openAppend(rec.tempPath, truncateTo: done);
      final dec = FileDecryptor(
          namespace: _ns, key: key, header: h, fromChunk: from);
      hashes.addAll(rec.chunkHashes.take(from));
      saved = hashes.length;
      List<int>? signature;
      while (await next()) {
        final m = it.current;
        if (withSig && m.hasSignature()) {
          // Once, directly after the last chunk (CONTRACT.md §13.3).
          if (!dec.isComplete || signature != null) {
            throw FileSequenceException('misplaced signature');
          }
          signature = m.signature.signature;
          continue;
        }
        if (!m.hasChunk() || signature != null) {
          throw FileSequenceException('unexpected message');
        }
        // Hashed (off-isolate for full chunks) while decrypting/writing.
        final hash = chunkHash(m.chunk.ciphertext);
        final Uint8List pt;
        try {
          pt = await dec.open(m.chunk);
        } catch (_) {
          unawaited(hash.then((_) {}, onError: (Object _) {}));
          rethrow;
        }
        await sink.add(pt);
        hashes.add(await hash);
        done += pt.length;
        job.progressed = true;
        _setProgress(
            id, _dl(TransferPhase.running, done, size, local: viaPeer));
        if (hashes.length - saved >= _hashCheckpoint) {
          await sink.flush();
          rec = rec!.withHashes(hashes);
          await _putRecord(rec);
          saved = hashes.length;
        }
      }
      if (!dec.isComplete) {
        if (viaPeer) peerFailed(const _Truncated());
        throw const _Truncated();
      }
      await sink.flush();
      await sink.close();
      sink = null;
      // Decided only after every chunk authenticated (spec §15.4).
      final sum = await chunksHashOf(hashes);
      job.signature = await keys.verifyContent(
          signature: signature,
          message: signature == null
              ? const []
              : await fileSignatureMessageFor(_ns, h, sum),
          senderDeviceId: h.senderDeviceId,
          createdAt: h.createdAt.toDateTime());
      final sigStatus = job.signature;
      if (viaPeer &&
          (sigStatus == SignatureStatus.missing ||
              sigStatus == SignatureStatus.invalid ||
              // Listed as signed (or so announced): a peer must not turn
              // it into an unsigned one, whatever the sender's key state.
              (signature == null && (known?.info.signed ?? false)))) {
        // Trailer stripped / forged by the peer: get the last chunk and
        // the signature from the server (resume keeps the rest).
        job.signature = null;
        peerFailed('signature ${sigStatus?.name}', banned: true);
      }
      job.digest = FileDigest(sum,
          signature: signature != null && sigStatus == SignatureStatus.verified
              ? Uint8List.fromList(signature)
              : null);
      finished = true;
      final path = await _finalize(rec!, meta);
      (await _loadJournal()).remove(id);
      await journal.remove(id);
      return path;
    } on CryptoAuthException catch (e) {
      // From a peer: its data, not the file, is bad (verified prefix kept).
      if (viaPeer) peerFailed(e, banned: true);
      await _dropRecord(id);
      rethrow;
    } on FileSequenceException catch (e) {
      if (viaPeer) peerFailed(e, banned: true);
      await _dropRecord(id);
      rethrow;
    } on CryptoFormatException catch (e) {
      if (viaPeer) peerFailed(e, banned: true);
      await _dropRecord(id);
      rethrow;
    } on BufferApiException catch (e) {
      // Announced by a nearby device, not uploaded yet: wait, not gone.
      final cur = _items[id];
      if (e.has(ErrorReason.ERROR_REASON_FILE_NOT_FOUND) &&
          cur != null &&
          !cur.info.hasReceivedAt() &&
          _peerAnnounced.contains(id)) {
        throw const _NotOnServer();
      }
      rethrow;
    } finally {
      await sink?.close();
      if (!finished) {
        await call?.cancel();
        // Keep the hashes of the verified prefix for the next resume.
        final r = rec;
        if (r != null &&
            hashes.length > saved &&
            (_journal?.containsKey(id) ?? false)) {
          try {
            await _putRecord(r.withHashes(hashes));
          } on Object {
            // best effort: resume restarts earlier
          }
        }
      }
      await it.cancel();
    }
  }

  /// Converts transport errors of the download stream.
  /// Nothing for [FilesEngine.idleTimeout] → [TimeoutException] (transient;
  /// the caller cancels the call). No deadline on the whole stream.
  Future<bool> _next(StreamIterator<DownloadResponse> it) async {
    try {
      return await it.moveNext().timeout(idleTimeout);
    } on GrpcError catch (e) {
      final ex = BufferApiException.fromGrpc(e);
      if (!ex.isTransient && !ex.isTokenRetryable) await auth.handleError(ex);
      throw ex;
    }
  }

  /// Renames the verified temp file to its final name (never overwriting
  /// unless the path came from a save dialog).
  Future<String> _finalize(DownloadRecord rec, FileMeta meta) async {
    String path;
    if (rec.exactPath) {
      await storage.move(rec.tempPath, rec.targetPath, replace: true);
      path = rec.targetPath;
    } else {
      final cut = rec.targetPath.lastIndexOf(RegExp(r'[/\\]'));
      final dir = cut < 0 ? '' : rec.targetPath.substring(0, cut);
      path = rec.targetPath;
      for (var n = 1; !await storage.move(rec.tempPath, path); n++) {
        path = storage.join(dir, fileNameWithSuffix(rec.name, n));
        if (n > 100000) throw FileIoException(StateError('no free name'));
      }
    }
    if (meta.mtimeMs > 0) {
      try {
        await storage.setModified(
            path, DateTime.fromMillisecondsSinceEpoch(meta.mtimeMs));
      } on Object {
        // optional (spec §13.3: MAY apply)
      }
    }
    return path;
  }
}
