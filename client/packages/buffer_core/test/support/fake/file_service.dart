import 'dart:async';

import 'package:buffer_core/api.dart';
import 'package:fixnum/fixnum.dart';
import 'package:grpc/grpc.dart';

import 'fake_server.dart';

GrpcError _e(int c, ErrorReason r, [Map<String, String> md = const {}]) =>
    apiError(c, r, md);

/// FileService of the fake server (CONTRACT.md §11, simplified).
class FakeFileService extends FileServiceBase {
  FakeFileService(this.s);
  final FakeBufferServer s;

  // Contract v1.2 resumable uploads are not simulated yet.
  @override
  Future<GetUploadStatusResponse> getUploadStatus(
          ServiceCall call, GetUploadStatusRequest request) =>
      throw GrpcError.unimplemented('GetUploadStatus');

  @override
  Future<UploadResponse> upload(
      ServiceCall call, Stream<UploadRequest> request) async {
    await s.hook('Upload');
    final (ns, me) = s.authorize(call);
    FileHeader? h;
    final chunks = <EncryptedChunk>[];
    var reserved = 0;
    try {
      await for (final m in request) {
        if (h == null) {
          if (!m.hasHeader()) {
            throw _e(StatusCode.invalidArgument,
                ErrorReason.ERROR_REASON_INVALID_FILE_HEADER);
          }
          final hh = h = m.header;
          if (hh.epoch != ns.currentEpoch) {
            throw _e(StatusCode.failedPrecondition,
                ErrorReason.ERROR_REASON_STALE_EPOCH,
                {'current_epoch': '${ns.currentEpoch}'});
          }
          if (hh.senderDeviceId != me.info.deviceId) {
            throw _e(StatusCode.permissionDenied,
                ErrorReason.ERROR_REASON_SENDER_MISMATCH);
          }
          if (hh.plaintextSize > ns.limits.maxFileBytes) {
            throw _e(StatusCode.resourceExhausted,
                ErrorReason.ERROR_REASON_FILE_TOO_LARGE,
                {'max_bytes': '${ns.limits.maxFileBytes}'});
          }
          final size = hh.plaintextSize.toInt();
          final quota = ns.limits.filesQuotaBytes.toInt();
          if (ns.usedFileBytes + size > quota) {
            throw _e(StatusCode.resourceExhausted,
                ErrorReason.ERROR_REASON_FILES_QUOTA_EXCEEDED,
                {'quota_bytes': '$quota', 'used_bytes': '${ns.usedFileBytes}'});
          }
          if (hh.metaNonce.length != 12 ||
              hh.encryptedMeta.length < 33 ||
              hh.encryptedMeta.length > 4096) {
            throw _e(StatusCode.invalidArgument,
                ErrorReason.ERROR_REASON_INVALID_FILE_META);
          }
          if (ns.files.any((f) => f.header.fileId == hh.fileId)) {
            throw _e(StatusCode.alreadyExists,
                ErrorReason.ERROR_REASON_FILE_ALREADY_EXISTS);
          }
          reserved = size;
          ns.reservedBytes += size;
          continue;
        }
        final gate = ns.uploadChunkGate;
        if (gate != null) await gate(h.fileId);
        if (!m.hasChunk() || m.chunk.index != chunks.length) {
          throw _e(StatusCode.invalidArgument,
              ErrorReason.ERROR_REASON_INVALID_CHUNK_SEQUENCE);
        }
        chunks.add(m.chunk);
      }
      if (call.isCanceled) throw GrpcError.cancelled("client cancelled");
      if (h == null || chunks.length != h.chunkCount) {
        throw _e(StatusCode.invalidArgument,
            ErrorReason.ERROR_REASON_INVALID_CHUNK_SEQUENCE);
      }
    } finally {
      ns.reservedBytes -= reserved;
    }
    final now = DateTime.now();
    final info = FileInfo(
      header: h,
      receivedAt: ts(now),
      expiresAt: ts(now.add(Duration(seconds: ns.limits.fileTtlSeconds))),
      senderDisplayName: me.info.displayName,
      senderPlatform: me.info.platform,
      ciphertextSize: h.plaintextSize + Int64(16 * h.chunkCount),
    );
    ns.files.insert(0, info);
    ns.fileChunks[h.fileId] = chunks;
    ns.emit(Event(fileAdded: FileAdded(file: info)));
    return UploadResponse(file: info);
  }

  @override
  Future<ListFilesResponse> listFiles(
      ServiceCall call, ListFilesRequest request) async {
    await s.hook('ListFiles');
    final (ns, _) = s.authorize(call);
    final size = request.pageSize == 0 ? 100 : request.pageSize;
    final start =
        request.pageToken.isEmpty ? 0 : int.parse(request.pageToken);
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
      ServiceCall call, DownloadRequest request) async* {
    await s.hook('Download');
    final (ns, _) = s.authorize(call);
    ns.downloadFrom.add(request.fromChunk);
    final info =
        ns.files.where((f) => f.header.fileId == request.fileId).firstOrNull;
    if (info == null) {
      throw _e(StatusCode.notFound, ErrorReason.ERROR_REASON_FILE_NOT_FOUND);
    }
    if (request.fromChunk >= info.header.chunkCount) {
      throw _e(StatusCode.invalidArgument,
          ErrorReason.ERROR_REASON_MALFORMED_REQUEST, {'field': 'from_chunk'});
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
  }

  @override
  Future<DeleteFileResponse> deleteFile(
      ServiceCall call, DeleteFileRequest request) async {
    await s.hook('DeleteFile');
    final (ns, me) = s.authorize(call);
    final before = ns.files.length;
    ns.files.removeWhere((f) => f.header.fileId == request.fileId);
    if (ns.files.length == before) {
      throw _e(StatusCode.notFound, ErrorReason.ERROR_REASON_FILE_NOT_FOUND);
    }
    ns.fileChunks.remove(request.fileId);
    ns.emit(Event(
        fileDeleted: FileDeleted(
            fileId: request.fileId,
            reason: FileDeletedReason.FILE_DELETED_REASON_USER,
            deletedByDeviceId: me.info.deviceId)));
    return DeleteFileResponse();
  }
}
