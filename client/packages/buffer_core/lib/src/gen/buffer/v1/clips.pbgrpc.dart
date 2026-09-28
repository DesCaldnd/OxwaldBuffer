// This is a generated file - do not edit.
//
// Generated from buffer/v1/clips.proto.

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

import 'clips.pb.dart' as $0;

export 'clips.pb.dart';

/// ClipService: upload, download, history and deletion of encrypted clips.
/// All RPCs require an access token; the namespace is taken from the token.
@$pb.GrpcServiceName('buffer.v1.ClipService')
class ClipServiceClient extends $grpc.Client {
  /// The hostname for this service.
  static const $core.String defaultHost = '';

  /// OAuth scopes needed for the client.
  static const $core.List<$core.String> oauthScopes = [
    '',
  ];

  ClipServiceClient(super.channel, {super.options, super.interceptors});

  /// Uploads a clip. First message MUST be `header`, followed by exactly
  /// header.chunk_count `chunk` messages with index 0, 1, ... in order; the
  /// last one has is_last = true. The clip becomes visible (ClipAdded event,
  /// history) only after the client half-closes the stream and all chunks were
  /// validated. Any violation -> INVALID_ARGUMENT /
  /// ERROR_REASON_INVALID_CLIP_HEADER or ERROR_REASON_INVALID_CHUNK_SEQUENCE.
  $grpc.ResponseFuture<$0.PushResponse> push(
    $async.Stream<$0.PushRequest> request, {
    $grpc.CallOptions? options,
  }) {
    return $createStreamingCall(_$push, request, options: options).single;
  }

  /// Downloads a clip: first message is `info`, followed by all chunks in
  /// index order. clip_id empty -> the latest clip of the namespace
  /// (NOT_FOUND / ERROR_REASON_CLIP_NOT_FOUND if history is empty).
  $grpc.ResponseStream<$0.FetchResponse> fetch(
    $0.FetchRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createStreamingCall(_$fetch, $async.Stream.fromIterable([request]),
        options: options);
  }

  /// Lists metadata of the stored clips, newest first. No ciphertext.
  $grpc.ResponseFuture<$0.ListHistoryResponse> listHistory(
    $0.ListHistoryRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$listHistory, request, options: options);
  }

  /// Deletes a clip for everybody ("Delete for all"). Any member may delete
  /// any clip. Broadcasts ClipDeleted. Unknown id -> NOT_FOUND /
  /// ERROR_REASON_CLIP_NOT_FOUND.
  $grpc.ResponseFuture<$0.DeleteClipResponse> deleteClip(
    $0.DeleteClipRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$deleteClip, request, options: options);
  }

  /// (v1.2) Pins or unpins a clip for everybody. Pinned clips are exempt from
  /// history_size eviction and from the clip TTL (not from a sensitive
  /// expiry). Idempotent (no event when nothing changes). Broadcasts
  /// ClipPinned. Errors: CLIP_NOT_FOUND; pinning beyond
  /// ServerLimits.max_pinned -> RESOURCE_EXHAUSTED /
  /// ERROR_REASON_TOO_MANY_PINNED (metadata "max_pinned").
  $grpc.ResponseFuture<$0.PinClipResponse> pinClip(
    $0.PinClipRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$pinClip, request, options: options);
  }

  // method descriptors

  static final _$push = $grpc.ClientMethod<$0.PushRequest, $0.PushResponse>(
      '/buffer.v1.ClipService/Push',
      ($0.PushRequest value) => value.writeToBuffer(),
      $0.PushResponse.fromBuffer);
  static final _$fetch = $grpc.ClientMethod<$0.FetchRequest, $0.FetchResponse>(
      '/buffer.v1.ClipService/Fetch',
      ($0.FetchRequest value) => value.writeToBuffer(),
      $0.FetchResponse.fromBuffer);
  static final _$listHistory =
      $grpc.ClientMethod<$0.ListHistoryRequest, $0.ListHistoryResponse>(
          '/buffer.v1.ClipService/ListHistory',
          ($0.ListHistoryRequest value) => value.writeToBuffer(),
          $0.ListHistoryResponse.fromBuffer);
  static final _$deleteClip =
      $grpc.ClientMethod<$0.DeleteClipRequest, $0.DeleteClipResponse>(
          '/buffer.v1.ClipService/DeleteClip',
          ($0.DeleteClipRequest value) => value.writeToBuffer(),
          $0.DeleteClipResponse.fromBuffer);
  static final _$pinClip =
      $grpc.ClientMethod<$0.PinClipRequest, $0.PinClipResponse>(
          '/buffer.v1.ClipService/PinClip',
          ($0.PinClipRequest value) => value.writeToBuffer(),
          $0.PinClipResponse.fromBuffer);
}

@$pb.GrpcServiceName('buffer.v1.ClipService')
abstract class ClipServiceBase extends $grpc.Service {
  $core.String get $name => 'buffer.v1.ClipService';

  ClipServiceBase() {
    $addMethod($grpc.ServiceMethod<$0.PushRequest, $0.PushResponse>(
        'Push',
        push,
        true,
        false,
        ($core.List<$core.int> value) => $0.PushRequest.fromBuffer(value),
        ($0.PushResponse value) => value.writeToBuffer()));
    $addMethod($grpc.ServiceMethod<$0.FetchRequest, $0.FetchResponse>(
        'Fetch',
        fetch_Pre,
        false,
        true,
        ($core.List<$core.int> value) => $0.FetchRequest.fromBuffer(value),
        ($0.FetchResponse value) => value.writeToBuffer()));
    $addMethod(
        $grpc.ServiceMethod<$0.ListHistoryRequest, $0.ListHistoryResponse>(
            'ListHistory',
            listHistory_Pre,
            false,
            false,
            ($core.List<$core.int> value) =>
                $0.ListHistoryRequest.fromBuffer(value),
            ($0.ListHistoryResponse value) => value.writeToBuffer()));
    $addMethod($grpc.ServiceMethod<$0.DeleteClipRequest, $0.DeleteClipResponse>(
        'DeleteClip',
        deleteClip_Pre,
        false,
        false,
        ($core.List<$core.int> value) => $0.DeleteClipRequest.fromBuffer(value),
        ($0.DeleteClipResponse value) => value.writeToBuffer()));
    $addMethod($grpc.ServiceMethod<$0.PinClipRequest, $0.PinClipResponse>(
        'PinClip',
        pinClip_Pre,
        false,
        false,
        ($core.List<$core.int> value) => $0.PinClipRequest.fromBuffer(value),
        ($0.PinClipResponse value) => value.writeToBuffer()));
  }

  $async.Future<$0.PushResponse> push(
      $grpc.ServiceCall call, $async.Stream<$0.PushRequest> request);

  $async.Stream<$0.FetchResponse> fetch_Pre(
      $grpc.ServiceCall $call, $async.Future<$0.FetchRequest> $request) async* {
    yield* fetch($call, await $request);
  }

  $async.Stream<$0.FetchResponse> fetch(
      $grpc.ServiceCall call, $0.FetchRequest request);

  $async.Future<$0.ListHistoryResponse> listHistory_Pre($grpc.ServiceCall $call,
      $async.Future<$0.ListHistoryRequest> $request) async {
    return listHistory($call, await $request);
  }

  $async.Future<$0.ListHistoryResponse> listHistory(
      $grpc.ServiceCall call, $0.ListHistoryRequest request);

  $async.Future<$0.DeleteClipResponse> deleteClip_Pre($grpc.ServiceCall $call,
      $async.Future<$0.DeleteClipRequest> $request) async {
    return deleteClip($call, await $request);
  }

  $async.Future<$0.DeleteClipResponse> deleteClip(
      $grpc.ServiceCall call, $0.DeleteClipRequest request);

  $async.Future<$0.PinClipResponse> pinClip_Pre($grpc.ServiceCall $call,
      $async.Future<$0.PinClipRequest> $request) async {
    return pinClip($call, await $request);
  }

  $async.Future<$0.PinClipResponse> pinClip(
      $grpc.ServiceCall call, $0.PinClipRequest request);
}
