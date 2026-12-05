import 'dart:async';

import 'package:buffer_core/api.dart';
import 'package:fixnum/fixnum.dart';
import 'package:grpc/grpc.dart';

import 'fake_server.dart';
import 'services.dart' show checkTrailer;

GrpcError _e(int c, ErrorReason r, [Map<String, String> md = const {}]) =>
    apiError(c, r, md);

/// FileService of the fake server (CONTRACT.md §11, simplified).
class FakeFileService extends FileServiceBase {
  FakeFileService(this.s);
  final FakeBufferServer s;

  @override
  Future<GetUploadStatusResponse> getUploadStatus(
    ServiceCall call,
    GetUploadStatusRequest r,
  ) async {
    if (!s.v12) throw GrpcError.unimplemented('GetUploadStatus');
    await s.hook('GetUploadStatus');
    final (ns, me) = s.authorize(call);
    _janitor(ns);
    final p = ns.partials[r.fileId];
    if (p != null && p.owner == me.info.deviceId) {
      return GetUploadStatusResponse(
        state: UploadState.UPLOAD_STATE_PARTIAL,
        header: p.header,
        nextChunk: p.chunks.length,
        expiresAt: ts(p.expiresAt),
      );
    }
    final f = ns.files.where((f) => f.header.fileId == r.fileId).firstOrNull;
    if (f != null && f.header.senderDeviceId == me.info.deviceId) {
      return GetUploadStatusResponse(
        state: UploadState.UPLOAD_STATE_COMMITTED,
        header: f.header,
        file: f,
      );
    }
    throw _e(StatusCode.notFound, ErrorReason.ERROR_REASON_UPLOAD_NOT_FOUND);
  }

  /// Removes expired partial uploads (no event).
  void _janitor(FakeNamespace ns) {
    final now = s.now();
    for (final id in [
      for (final e in ns.partials.entries)
        if (!e.value.expiresAt.isAfter(now) && !e.value.active) e.key,
    ]) {
      ns.reservedBytes -= ns.partials.remove(id)!.reserved;
    }
  }

  bool _resumeEnabled(FakeNamespace ns) =>
      s.v12 && ns.limits.uploadResumeSeconds > 0;

  @override
  Future<UploadResponse> upload(
    ServiceCall call,
    Stream<UploadRequest> request,
  ) async {
    await s.hook('Upload');
    final (ns, me) = s.authorize(call);
    _janitor(ns);
    FileHeader? h;
    var chunks = <EncryptedChunk>[];
    List<int>? signature;
    var reserved = 0;
    PartialUpload? resumed;
    // Broken after a valid header: keep the partial (§13.8).
    var keep = false;
    var committed = false;
    try {
      try {
        await for (final m in request) {
          if (h == null) {
            if (s.v12 && m.hasResume()) {
              final p = ns.partials[m.resume.fileId];
              if (p == null || p.owner != me.info.deviceId) {
                if (ns.files.any((f) => f.header.fileId == m.resume.fileId)) {
                  throw _e(
                    StatusCode.alreadyExists,
                    ErrorReason.ERROR_REASON_FILE_ALREADY_EXISTS,
                  );
                }
                throw _e(
                  StatusCode.notFound,
                  ErrorReason.ERROR_REASON_UPLOAD_NOT_FOUND,
                );
              }
              if (p.active || m.resume.fromChunk != p.chunks.length) {
                throw _e(
                  StatusCode.failedPrecondition,
                  ErrorReason.ERROR_REASON_UPLOAD_OFFSET_MISMATCH,
                  {'next_chunk': '${p.chunks.length}'},
                );
              }
              ns.resumes.add((m.resume.fileId, m.resume.fromChunk));
              p.active = true;
              resumed = p;
              h = p.header;
              chunks = p.chunks;
              reserved = p.reserved;
              keep = true;
              continue;
            }
            if (!m.hasHeader()) {
              throw _e(
                StatusCode.invalidArgument,
                ErrorReason.ERROR_REASON_INVALID_FILE_HEADER,
              );
            }
            final hh = h = m.header;
            if (hh.epoch != ns.currentEpoch) {
              throw _e(
                StatusCode.failedPrecondition,
                ErrorReason.ERROR_REASON_STALE_EPOCH,
                {'current_epoch': '${ns.currentEpoch}'},
              );
            }
            if (hh.senderDeviceId != me.info.deviceId) {
              throw _e(
                StatusCode.permissionDenied,
                ErrorReason.ERROR_REASON_SENDER_MISMATCH,
              );
            }
            if (hh.plaintextSize > ns.limits.maxFileBytes) {
              throw _e(
                StatusCode.resourceExhausted,
                ErrorReason.ERROR_REASON_FILE_TOO_LARGE,
                {'max_bytes': '${ns.limits.maxFileBytes}'},
              );
            }
            final size = hh.plaintextSize.toInt();
            final quota = ns.limits.filesQuotaBytes.toInt();
            if (ns.usedFileBytes + size > quota) {
              throw _e(
                StatusCode.resourceExhausted,
                ErrorReason.ERROR_REASON_FILES_QUOTA_EXCEEDED,
                {'quota_bytes': '$quota', 'used_bytes': '${ns.usedFileBytes}'},
              );
            }
            if (hh.metaNonce.length != 12 ||
                hh.encryptedMeta.length < 33 ||
                hh.encryptedMeta.length > 4096) {
              throw _e(
                StatusCode.invalidArgument,
                ErrorReason.ERROR_REASON_INVALID_FILE_META,
              );
            }
            if (ns.files.any((f) => f.header.fileId == hh.fileId) ||
                ns.partials.containsKey(hh.fileId)) {
              throw _e(
                StatusCode.alreadyExists,
                ErrorReason.ERROR_REASON_FILE_ALREADY_EXISTS,
              );
            }
            reserved = size;
            ns.reservedBytes += size;
            keep = _resumeEnabled(ns);
            continue;
          }
          if (s.v12 && m.hasSignature()) {
            signature = checkTrailer(
              signature,
              chunks.length,
              h.chunkCount,
              m.signature,
            );
            continue;
          }
          final gate = ns.uploadChunkGate;
          if (gate != null) await gate(h.fileId);
          if (signature != null ||
              !m.hasChunk() ||
              m.chunk.index != chunks.length) {
            throw _e(
              StatusCode.invalidArgument,
              ErrorReason.ERROR_REASON_INVALID_CHUNK_SEQUENCE,
            );
          }
          chunks.add(m.chunk);
          ns.uploadLog.add((h.noncePrefix, m.chunk));
          final cut = ns.uploadCutAfter;
          if (cut != null && chunks.length >= cut) {
            ns.uploadCutAfter = null;
            throw GrpcError.unavailable('upload cut');
          }
        }
        if (call.isCanceled) throw GrpcError.cancelled('client cancelled');
      } on GrpcError catch (e) {
        // Validation errors discard everything; transport-like errors keep
        // the partial for resume.
        final transport =
            e.code == StatusCode.unavailable ||
            e.code == StatusCode.cancelled ||
            e.code == StatusCode.deadlineExceeded ||
            e.code == StatusCode.unknown ||
            e.code == StatusCode.internal;
        if (!transport) keep = false;
        rethrow;
      }
      if (h == null || chunks.length != h.chunkCount) {
        keep = false;
        throw _e(
          StatusCode.invalidArgument,
          ErrorReason.ERROR_REASON_INVALID_CHUNK_SEQUENCE,
        );
      }
      if (h.epoch != ns.currentEpoch) {
        keep = false;
        throw _e(
          StatusCode.failedPrecondition,
          ErrorReason.ERROR_REASON_STALE_EPOCH,
          {'current_epoch': '${ns.currentEpoch}'},
        );
      }
      committed = true;
    } finally {
      final hh = h;
      if (!committed &&
          keep &&
          hh != null &&
          !ns.abortedUploads.remove(hh.fileId)) {
        final p =
            resumed ??
            PartialUpload(me.info.deviceId, hh, chunks, reserved, s.now());
        p
          ..active = false
          ..expiresAt = s.now().add(
            Duration(seconds: ns.limits.uploadResumeSeconds),
          );
        ns.partials[hh.fileId] = p;
      } else {
        if (resumed != null) ns.partials.remove(h!.fileId);
        ns.reservedBytes -= reserved;
      }
    }
    final now = DateTime.now();
    final info = FileInfo(
      header: h,
      receivedAt: ts(now),
      expiresAt: ts(now.add(Duration(seconds: ns.limits.fileTtlSeconds))),
      senderDisplayName: me.info.displayName,
      senderPlatform: me.info.platform,
      ciphertextSize: h.plaintextSize + Int64(16 * h.chunkCount),
      signed: signature != null ? true : null,
    );
    ns.files.insert(0, info);
    ns.fileChunks[h.fileId] = chunks;
    if (signature != null) ns.fileSignatures[h.fileId] = signature;
    ns.emit(Event(fileAdded: FileAdded(file: info)));
    return UploadResponse(file: info);
  }

  @override
  Future<ListFilesResponse> listFiles(
    ServiceCall call,
    ListFilesRequest request,
  ) async {
    await s.hook('ListFiles');
    final (ns, _) = s.authorize(call);
    final size = request.pageSize == 0 ? 100 : request.pageSize;
    final start = request.pageToken.isEmpty ? 0 : int.parse(request.pageToken);
    final page = ns.files.skip(start).take(size).toList();
    final end = start + page.length;
    return ListFilesResponse(
      files: page,
      nextPageToken: end < ns.files.length ? '$end' : '',
      usedBytes: Int64(ns.usedFileBytes),
      quotaBytes: ns.limits.filesQuotaBytes,
    );
  }

  @override
  Stream<DownloadResponse> download(
    ServiceCall call,
    DownloadRequest request,
  ) async* {
    await s.hook('Download');
    final (ns, _) = s.authorize(call);
    ns.downloadFrom.add(request.fromChunk);
    final info = ns.files
        .where((f) => f.header.fileId == request.fileId)
        .firstOrNull;
    if (info == null) {
      throw _e(StatusCode.notFound, ErrorReason.ERROR_REASON_FILE_NOT_FOUND);
    }
    if (request.fromChunk >= info.header.chunkCount) {
      throw _e(
        StatusCode.invalidArgument,
        ErrorReason.ERROR_REASON_MALFORMED_REQUEST,
        {'field': 'from_chunk'},
      );
    }
    yield DownloadResponse(info: info);
    final chunks = ns.fileChunks[request.fileId]!;
    var sent = 0;
    for (final c in chunks.skip(request.fromChunk)) {
      final cut = ns.downloadCutAfter;
      if (cut != null && sent >= cut) {
        ns.downloadCutAfter = null;
        throw GrpcError.unavailable('cut');
      }
      var out = c;
      if (ns.tamperChunk == c.index) {
        final ct = List<int>.of(c.ciphertext)..[0] ^= 1;
        out = EncryptedChunk(index: c.index, isLast: c.isLast, ciphertext: ct);
      }
      yield DownloadResponse(chunk: out);
      sent++;
    }
    final sig = ns.fileSignatures[request.fileId];
    if (s.v12 && request.includeSignature && sig != null) {
      yield DownloadResponse(
        signature: ContentSignature(signature: ns.tamperSignature ?? sig),
      );
    }
  }

  @override
  Future<DeleteFileResponse> deleteFile(
    ServiceCall call,
    DeleteFileRequest request,
  ) async {
    await s.hook('DeleteFile');
    final (ns, me) = s.authorize(call);
    final before = ns.files.length;
    if (!request.partialUploadOnly) {
      ns.files.removeWhere((f) => f.header.fileId == request.fileId);
    }
    if (ns.files.length == before) {
      // Like the server: the caller's own partial upload is released
      // (an active one when its stream ends); still FILE_NOT_FOUND.
      final p = ns.partials[request.fileId];
      if (p != null && p.owner == me.info.deviceId && !p.active) {
        ns.reservedBytes -= ns.partials.remove(request.fileId)!.reserved;
      } else if (p == null) {
        ns.abortedUploads.add(request.fileId);
      }
      if (request.partialUploadOnly) return DeleteFileResponse();
      throw _e(StatusCode.notFound, ErrorReason.ERROR_REASON_FILE_NOT_FOUND);
    }
    ns.fileChunks.remove(request.fileId);
    ns.fileSignatures.remove(request.fileId);
    ns.emit(
      Event(
        fileDeleted: FileDeleted(
          fileId: request.fileId,
          reason: FileDeletedReason.FILE_DELETED_REASON_USER,
          deletedByDeviceId: me.info.deviceId,
        ),
      ),
    );
    ns.updateMinLiveEpoch();
    return DeleteFileResponse();
  }
}
