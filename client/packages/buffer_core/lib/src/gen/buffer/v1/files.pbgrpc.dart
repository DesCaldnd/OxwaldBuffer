// This is a generated file - do not edit.
//
// Generated from buffer/v1/files.proto.

// @dart = 3.3

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names
// ignore_for_file: curly_braces_in_flow_control_structures
// ignore_for_file: deprecated_member_use_from_same_package, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_relative_imports

import 'dart:async' as $async;
import 'dart:core' as $core;

import 'package:grpc/service_api.dart' as $grpc;
import 'package:protobuf/protobuf.dart' as $pb;

import 'files.pb.dart' as $0;

export 'files.pb.dart';

/// FileService: a per-namespace feed of encrypted files, separate from the
/// clip history. Files expire after ServerLimits.file_ttl_seconds; the total
/// size per namespace is capped by ServerLimits.files_quota_bytes.
/// All RPCs require an access token; the namespace is taken from the token.
/// A server without file support returns ServerLimits.max_file_bytes == 0
/// (clients then hide the feature) and UNIMPLEMENTED for these RPCs.
@$pb.GrpcServiceName('buffer.v1.FileService')
class FileServiceClient extends $grpc.Client {
  /// The hostname for this service.
  static const $core.String defaultHost = '';

  /// OAuth scopes needed for the client.
  static const $core.List<$core.String> oauthScopes = [
    '',
  ];

  FileServiceClient(super.channel, {super.options, super.interceptors});

  /// Uploads a file. First message MUST be `header`, followed by exactly
  /// header.chunk_count `chunk` messages with index 0, 1, ... in order; the
  /// last one has is_last = true. The server writes the chunks to a temporary
  /// area and commits the file atomically only after the client half-closes
  /// the stream after the last chunk; then it emits FileAdded and responds.
  /// A broken stream leaves nothing behind. There is no upload resume in v1:
  /// a failed upload is retried from chunk 0 with a NEW file_id and fresh
  /// nonces (re-encrypt). Errors: INVALID_FILE_HEADER, INVALID_FILE_META,
  /// INVALID_CHUNK_SEQUENCE, FILE_TOO_LARGE, FILES_QUOTA_EXCEEDED,
  /// FILE_ALREADY_EXISTS, STALE_EPOCH, NO_EPOCH, SENDER_MISMATCH, INVALID_ID.
  $grpc.ResponseFuture<$0.UploadResponse> upload(
    $async.Stream<$0.UploadRequest> request, {
    $grpc.CallOptions? options,
  }) {
    return $createStreamingCall(_$upload, request, options: options).single;
  }

  /// Lists files of the namespace, newest (received_at) first, paginated.
  /// Metadata only (encrypted name/mime included), no chunk data.
  $grpc.ResponseFuture<$0.ListFilesResponse> listFiles(
    $0.ListFilesRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$listFiles, request, options: options);
  }

  /// Downloads a file: first message is `info`, followed by the chunks
  /// from_chunk, from_chunk+1, ..., chunk_count-1 in index order. Unknown or
  /// expired id -> NOT_FOUND / ERROR_REASON_FILE_NOT_FOUND; from_chunk >=
  /// chunk_count -> INVALID_ARGUMENT / ERROR_REASON_MALFORMED_REQUEST
  /// (metadata field = "from_chunk").
  $grpc.ResponseStream<$0.DownloadResponse> download(
    $0.DownloadRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createStreamingCall(
        _$download, $async.Stream.fromIterable([request]),
        options: options);
  }

  /// Deletes a file for everybody. Any member may delete any file.
  /// Broadcasts FileDeleted (reason USER). Unknown id -> NOT_FOUND /
  /// ERROR_REASON_FILE_NOT_FOUND.
  $grpc.ResponseFuture<$0.DeleteFileResponse> deleteFile(
    $0.DeleteFileRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$deleteFile, request, options: options);
  }

  /// (v1.2) State of an upload started by the caller, for resume
  /// (CONTRACT.md §13.8). Only the uploading device sees its partial
  /// uploads. Unknown/expired/other device's partial -> NOT_FOUND /
  /// ERROR_REASON_UPLOAD_NOT_FOUND. A committed file returns
  /// state = COMMITTED with its FileInfo. Servers with
  /// ServerLimits.upload_resume_seconds == 0 answer UNIMPLEMENTED or
  /// UPLOAD_NOT_FOUND.
  $grpc.ResponseFuture<$0.GetUploadStatusResponse> getUploadStatus(
    $0.GetUploadStatusRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$getUploadStatus, request, options: options);
  }

  // method descriptors

  static final _$upload =
      $grpc.ClientMethod<$0.UploadRequest, $0.UploadResponse>(
          '/buffer.v1.FileService/Upload',
          ($0.UploadRequest value) => value.writeToBuffer(),
          $0.UploadResponse.fromBuffer);
  static final _$listFiles =
      $grpc.ClientMethod<$0.ListFilesRequest, $0.ListFilesResponse>(
          '/buffer.v1.FileService/ListFiles',
          ($0.ListFilesRequest value) => value.writeToBuffer(),
          $0.ListFilesResponse.fromBuffer);
  static final _$download =
      $grpc.ClientMethod<$0.DownloadRequest, $0.DownloadResponse>(
          '/buffer.v1.FileService/Download',
          ($0.DownloadRequest value) => value.writeToBuffer(),
          $0.DownloadResponse.fromBuffer);
  static final _$deleteFile =
      $grpc.ClientMethod<$0.DeleteFileRequest, $0.DeleteFileResponse>(
          '/buffer.v1.FileService/DeleteFile',
          ($0.DeleteFileRequest value) => value.writeToBuffer(),
          $0.DeleteFileResponse.fromBuffer);
  static final _$getUploadStatus =
      $grpc.ClientMethod<$0.GetUploadStatusRequest, $0.GetUploadStatusResponse>(
          '/buffer.v1.FileService/GetUploadStatus',
          ($0.GetUploadStatusRequest value) => value.writeToBuffer(),
          $0.GetUploadStatusResponse.fromBuffer);
}

@$pb.GrpcServiceName('buffer.v1.FileService')
abstract class FileServiceBase extends $grpc.Service {
  $core.String get $name => 'buffer.v1.FileService';

  FileServiceBase() {
    $addMethod($grpc.ServiceMethod<$0.UploadRequest, $0.UploadResponse>(
        'Upload',
        upload,
        true,
        false,
        ($core.List<$core.int> value) => $0.UploadRequest.fromBuffer(value),
        ($0.UploadResponse value) => value.writeToBuffer()));
    $addMethod($grpc.ServiceMethod<$0.ListFilesRequest, $0.ListFilesResponse>(
        'ListFiles',
        listFiles_Pre,
        false,
        false,
        ($core.List<$core.int> value) => $0.ListFilesRequest.fromBuffer(value),
        ($0.ListFilesResponse value) => value.writeToBuffer()));
    $addMethod($grpc.ServiceMethod<$0.DownloadRequest, $0.DownloadResponse>(
        'Download',
        download_Pre,
        false,
        true,
        ($core.List<$core.int> value) => $0.DownloadRequest.fromBuffer(value),
        ($0.DownloadResponse value) => value.writeToBuffer()));
    $addMethod($grpc.ServiceMethod<$0.DeleteFileRequest, $0.DeleteFileResponse>(
        'DeleteFile',
        deleteFile_Pre,
        false,
        false,
        ($core.List<$core.int> value) => $0.DeleteFileRequest.fromBuffer(value),
        ($0.DeleteFileResponse value) => value.writeToBuffer()));
    $addMethod($grpc.ServiceMethod<$0.GetUploadStatusRequest,
            $0.GetUploadStatusResponse>(
        'GetUploadStatus',
        getUploadStatus_Pre,
        false,
        false,
        ($core.List<$core.int> value) =>
            $0.GetUploadStatusRequest.fromBuffer(value),
        ($0.GetUploadStatusResponse value) => value.writeToBuffer()));
  }

  $async.Future<$0.UploadResponse> upload(
      $grpc.ServiceCall call, $async.Stream<$0.UploadRequest> request);

  $async.Future<$0.ListFilesResponse> listFiles_Pre($grpc.ServiceCall $call,
      $async.Future<$0.ListFilesRequest> $request) async {
    return listFiles($call, await $request);
  }

  $async.Future<$0.ListFilesResponse> listFiles(
      $grpc.ServiceCall call, $0.ListFilesRequest request);

  $async.Stream<$0.DownloadResponse> download_Pre($grpc.ServiceCall $call,
      $async.Future<$0.DownloadRequest> $request) async* {
    yield* download($call, await $request);
  }

  $async.Stream<$0.DownloadResponse> download(
      $grpc.ServiceCall call, $0.DownloadRequest request);

  $async.Future<$0.DeleteFileResponse> deleteFile_Pre($grpc.ServiceCall $call,
      $async.Future<$0.DeleteFileRequest> $request) async {
    return deleteFile($call, await $request);
  }

  $async.Future<$0.DeleteFileResponse> deleteFile(
      $grpc.ServiceCall call, $0.DeleteFileRequest request);

  $async.Future<$0.GetUploadStatusResponse> getUploadStatus_Pre(
      $grpc.ServiceCall $call,
      $async.Future<$0.GetUploadStatusRequest> $request) async {
    return getUploadStatus($call, await $request);
  }

  $async.Future<$0.GetUploadStatusResponse> getUploadStatus(
      $grpc.ServiceCall call, $0.GetUploadStatusRequest request);
}
