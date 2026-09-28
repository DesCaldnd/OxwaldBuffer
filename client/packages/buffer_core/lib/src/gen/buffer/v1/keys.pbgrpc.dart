// This is a generated file - do not edit.
//
// Generated from buffer/v1/keys.proto.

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

import 'keys.pb.dart' as $0;

export 'keys.pb.dart';

/// KeyService: device management and distribution of the namespace key K_ns.
/// All RPCs require an access token; the namespace is taken from the token.
@$pb.GrpcServiceName('buffer.v1.KeyService')
class KeyServiceClient extends $grpc.Client {
  /// The hostname for this service.
  static const $core.String defaultHost = '';

  /// OAuth scopes needed for the client.
  static const $core.List<$core.String> oauthScopes = [
    '',
  ];

  KeyServiceClient(super.channel, {super.options, super.interceptors});

  /// Lists devices of the caller's namespace plus epoch state.
  $grpc.ResponseFuture<$0.ListDevicesResponse> listDevices(
    $0.ListDevicesRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$listDevices, request, options: options);
  }

  /// Creates a new key epoch with compare-and-set semantics: succeeds only if
  /// request.epoch == current_epoch + 1. Envelopes for other devices can be
  /// stored atomically in the same call.
  $grpc.ResponseFuture<$0.CreateEpochResponse> createEpoch(
    $0.CreateEpochRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$createEpoch, request, options: options);
  }

  /// Stores envelopes (K_ns of some existing epoch wrapped for recipients).
  /// Each recipient gets an EnvelopeAvailable event.
  $grpc.ResponseFuture<$0.SubmitEnvelopesResponse> submitEnvelopes(
    $0.SubmitEnvelopesRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$submitEnvelopes, request, options: options);
  }

  /// Returns envelopes addressed to the calling device.
  $grpc.ResponseFuture<$0.GetEnvelopesResponse> getEnvelopes(
    $0.GetEnvelopesRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$getEnvelopes, request, options: options);
  }

  /// Asks online members to (re)send K_ns for an epoch to the caller by
  /// broadcasting a KeyRequested event. Used from the "waiting for key" screen
  /// and when a received envelope failed verification. Rate limited.
  $grpc.ResponseFuture<$0.RequestKeyResponse> requestKey(
    $0.RequestKeyRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$requestKey, request, options: options);
  }

  /// Revokes another device of the namespace: its tokens are invalidated, its
  /// streams closed, DeviceRevoked is broadcast and rotation_required is set.
  $grpc.ResponseFuture<$0.RevokeDeviceResponse> revokeDevice(
    $0.RevokeDeviceRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$revokeDevice, request, options: options);
  }

  /// Renames any device of the namespace (including the caller).
  $grpc.ResponseFuture<$0.RenameDeviceResponse> renameDevice(
    $0.RenameDeviceRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$renameDevice, request, options: options);
  }

  /// (v1.2) Registers or replaces the caller's Ed25519 signing key (for
  /// devices that logged in before v1.2; new logins use LoginRequest).
  /// Broadcasts DeviceUpdated. Errors: INVALID_KEY_MATERIAL (field
  /// "signing_public_key" / "signing_key_proof").
  $grpc.ResponseFuture<$0.RegisterSigningKeyResponse> registerSigningKey(
    $0.RegisterSigningKeyRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$registerSigningKey, request, options: options);
  }

  /// (v1.2) Lists key epoch metadata (created_at etc.) plus min_live_epoch.
  $grpc.ResponseFuture<$0.ListEpochsResponse> listEpochs(
    $0.ListEpochsRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$listEpochs, request, options: options);
  }

  // method descriptors

  static final _$listDevices =
      $grpc.ClientMethod<$0.ListDevicesRequest, $0.ListDevicesResponse>(
          '/buffer.v1.KeyService/ListDevices',
          ($0.ListDevicesRequest value) => value.writeToBuffer(),
          $0.ListDevicesResponse.fromBuffer);
  static final _$createEpoch =
      $grpc.ClientMethod<$0.CreateEpochRequest, $0.CreateEpochResponse>(
          '/buffer.v1.KeyService/CreateEpoch',
          ($0.CreateEpochRequest value) => value.writeToBuffer(),
          $0.CreateEpochResponse.fromBuffer);
  static final _$submitEnvelopes =
      $grpc.ClientMethod<$0.SubmitEnvelopesRequest, $0.SubmitEnvelopesResponse>(
          '/buffer.v1.KeyService/SubmitEnvelopes',
          ($0.SubmitEnvelopesRequest value) => value.writeToBuffer(),
          $0.SubmitEnvelopesResponse.fromBuffer);
  static final _$getEnvelopes =
      $grpc.ClientMethod<$0.GetEnvelopesRequest, $0.GetEnvelopesResponse>(
          '/buffer.v1.KeyService/GetEnvelopes',
          ($0.GetEnvelopesRequest value) => value.writeToBuffer(),
          $0.GetEnvelopesResponse.fromBuffer);
  static final _$requestKey =
      $grpc.ClientMethod<$0.RequestKeyRequest, $0.RequestKeyResponse>(
          '/buffer.v1.KeyService/RequestKey',
          ($0.RequestKeyRequest value) => value.writeToBuffer(),
          $0.RequestKeyResponse.fromBuffer);
  static final _$revokeDevice =
      $grpc.ClientMethod<$0.RevokeDeviceRequest, $0.RevokeDeviceResponse>(
          '/buffer.v1.KeyService/RevokeDevice',
          ($0.RevokeDeviceRequest value) => value.writeToBuffer(),
          $0.RevokeDeviceResponse.fromBuffer);
  static final _$renameDevice =
      $grpc.ClientMethod<$0.RenameDeviceRequest, $0.RenameDeviceResponse>(
          '/buffer.v1.KeyService/RenameDevice',
          ($0.RenameDeviceRequest value) => value.writeToBuffer(),
          $0.RenameDeviceResponse.fromBuffer);
  static final _$registerSigningKey = $grpc.ClientMethod<
          $0.RegisterSigningKeyRequest, $0.RegisterSigningKeyResponse>(
      '/buffer.v1.KeyService/RegisterSigningKey',
      ($0.RegisterSigningKeyRequest value) => value.writeToBuffer(),
      $0.RegisterSigningKeyResponse.fromBuffer);
  static final _$listEpochs =
      $grpc.ClientMethod<$0.ListEpochsRequest, $0.ListEpochsResponse>(
          '/buffer.v1.KeyService/ListEpochs',
          ($0.ListEpochsRequest value) => value.writeToBuffer(),
          $0.ListEpochsResponse.fromBuffer);
}

@$pb.GrpcServiceName('buffer.v1.KeyService')
abstract class KeyServiceBase extends $grpc.Service {
  $core.String get $name => 'buffer.v1.KeyService';

  KeyServiceBase() {
    $addMethod(
        $grpc.ServiceMethod<$0.ListDevicesRequest, $0.ListDevicesResponse>(
            'ListDevices',
            listDevices_Pre,
            false,
            false,
            ($core.List<$core.int> value) =>
                $0.ListDevicesRequest.fromBuffer(value),
            ($0.ListDevicesResponse value) => value.writeToBuffer()));
    $addMethod(
        $grpc.ServiceMethod<$0.CreateEpochRequest, $0.CreateEpochResponse>(
            'CreateEpoch',
            createEpoch_Pre,
            false,
            false,
            ($core.List<$core.int> value) =>
                $0.CreateEpochRequest.fromBuffer(value),
            ($0.CreateEpochResponse value) => value.writeToBuffer()));
    $addMethod($grpc.ServiceMethod<$0.SubmitEnvelopesRequest,
            $0.SubmitEnvelopesResponse>(
        'SubmitEnvelopes',
        submitEnvelopes_Pre,
        false,
        false,
        ($core.List<$core.int> value) =>
            $0.SubmitEnvelopesRequest.fromBuffer(value),
        ($0.SubmitEnvelopesResponse value) => value.writeToBuffer()));
    $addMethod(
        $grpc.ServiceMethod<$0.GetEnvelopesRequest, $0.GetEnvelopesResponse>(
            'GetEnvelopes',
            getEnvelopes_Pre,
            false,
            false,
            ($core.List<$core.int> value) =>
                $0.GetEnvelopesRequest.fromBuffer(value),
            ($0.GetEnvelopesResponse value) => value.writeToBuffer()));
    $addMethod($grpc.ServiceMethod<$0.RequestKeyRequest, $0.RequestKeyResponse>(
        'RequestKey',
        requestKey_Pre,
        false,
        false,
        ($core.List<$core.int> value) => $0.RequestKeyRequest.fromBuffer(value),
        ($0.RequestKeyResponse value) => value.writeToBuffer()));
    $addMethod(
        $grpc.ServiceMethod<$0.RevokeDeviceRequest, $0.RevokeDeviceResponse>(
            'RevokeDevice',
            revokeDevice_Pre,
            false,
            false,
            ($core.List<$core.int> value) =>
                $0.RevokeDeviceRequest.fromBuffer(value),
            ($0.RevokeDeviceResponse value) => value.writeToBuffer()));
    $addMethod(
        $grpc.ServiceMethod<$0.RenameDeviceRequest, $0.RenameDeviceResponse>(
            'RenameDevice',
            renameDevice_Pre,
            false,
            false,
            ($core.List<$core.int> value) =>
                $0.RenameDeviceRequest.fromBuffer(value),
            ($0.RenameDeviceResponse value) => value.writeToBuffer()));
    $addMethod($grpc.ServiceMethod<$0.RegisterSigningKeyRequest,
            $0.RegisterSigningKeyResponse>(
        'RegisterSigningKey',
        registerSigningKey_Pre,
        false,
        false,
        ($core.List<$core.int> value) =>
            $0.RegisterSigningKeyRequest.fromBuffer(value),
        ($0.RegisterSigningKeyResponse value) => value.writeToBuffer()));
    $addMethod($grpc.ServiceMethod<$0.ListEpochsRequest, $0.ListEpochsResponse>(
        'ListEpochs',
        listEpochs_Pre,
        false,
        false,
        ($core.List<$core.int> value) => $0.ListEpochsRequest.fromBuffer(value),
        ($0.ListEpochsResponse value) => value.writeToBuffer()));
  }

  $async.Future<$0.ListDevicesResponse> listDevices_Pre($grpc.ServiceCall $call,
      $async.Future<$0.ListDevicesRequest> $request) async {
    return listDevices($call, await $request);
  }

  $async.Future<$0.ListDevicesResponse> listDevices(
      $grpc.ServiceCall call, $0.ListDevicesRequest request);

  $async.Future<$0.CreateEpochResponse> createEpoch_Pre($grpc.ServiceCall $call,
      $async.Future<$0.CreateEpochRequest> $request) async {
    return createEpoch($call, await $request);
  }

  $async.Future<$0.CreateEpochResponse> createEpoch(
      $grpc.ServiceCall call, $0.CreateEpochRequest request);

  $async.Future<$0.SubmitEnvelopesResponse> submitEnvelopes_Pre(
      $grpc.ServiceCall $call,
      $async.Future<$0.SubmitEnvelopesRequest> $request) async {
    return submitEnvelopes($call, await $request);
  }

  $async.Future<$0.SubmitEnvelopesResponse> submitEnvelopes(
      $grpc.ServiceCall call, $0.SubmitEnvelopesRequest request);

  $async.Future<$0.GetEnvelopesResponse> getEnvelopes_Pre(
      $grpc.ServiceCall $call,
      $async.Future<$0.GetEnvelopesRequest> $request) async {
    return getEnvelopes($call, await $request);
  }

  $async.Future<$0.GetEnvelopesResponse> getEnvelopes(
      $grpc.ServiceCall call, $0.GetEnvelopesRequest request);

  $async.Future<$0.RequestKeyResponse> requestKey_Pre($grpc.ServiceCall $call,
      $async.Future<$0.RequestKeyRequest> $request) async {
    return requestKey($call, await $request);
  }

  $async.Future<$0.RequestKeyResponse> requestKey(
      $grpc.ServiceCall call, $0.RequestKeyRequest request);

  $async.Future<$0.RevokeDeviceResponse> revokeDevice_Pre(
      $grpc.ServiceCall $call,
      $async.Future<$0.RevokeDeviceRequest> $request) async {
    return revokeDevice($call, await $request);
  }

  $async.Future<$0.RevokeDeviceResponse> revokeDevice(
      $grpc.ServiceCall call, $0.RevokeDeviceRequest request);

  $async.Future<$0.RenameDeviceResponse> renameDevice_Pre(
      $grpc.ServiceCall $call,
      $async.Future<$0.RenameDeviceRequest> $request) async {
    return renameDevice($call, await $request);
  }

  $async.Future<$0.RenameDeviceResponse> renameDevice(
      $grpc.ServiceCall call, $0.RenameDeviceRequest request);

  $async.Future<$0.RegisterSigningKeyResponse> registerSigningKey_Pre(
      $grpc.ServiceCall $call,
      $async.Future<$0.RegisterSigningKeyRequest> $request) async {
    return registerSigningKey($call, await $request);
  }

  $async.Future<$0.RegisterSigningKeyResponse> registerSigningKey(
      $grpc.ServiceCall call, $0.RegisterSigningKeyRequest request);

  $async.Future<$0.ListEpochsResponse> listEpochs_Pre($grpc.ServiceCall $call,
      $async.Future<$0.ListEpochsRequest> $request) async {
    return listEpochs($call, await $request);
  }

  $async.Future<$0.ListEpochsResponse> listEpochs(
      $grpc.ServiceCall call, $0.ListEpochsRequest request);
}
