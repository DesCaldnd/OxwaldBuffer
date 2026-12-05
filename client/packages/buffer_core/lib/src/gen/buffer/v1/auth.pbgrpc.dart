// This is a generated file - do not edit.
//
// Generated from buffer/v1/auth.proto.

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

import 'auth.pb.dart' as $0;

export 'auth.pb.dart';

/// AuthService: namespace parameters, login, token refresh, logout.
/// GetNamespaceParams, Login and Refresh are called WITHOUT an
/// `authorization` header; Logout requires a valid access token.
@$pb.GrpcServiceName('buffer.v1.AuthService')
class AuthServiceClient extends $grpc.Client {
  /// The hostname for this service.
  static const $core.String defaultHost = '';

  /// OAuth scopes needed for the client.
  static const $core.List<$core.String> oauthScopes = [
    '',
  ];

  AuthServiceClient(super.channel, {super.options, super.interceptors});

  /// Returns the public Argon2id salt and parameters of a namespace.
  /// Unauthenticated. For an unknown namespace the server returns a
  /// deterministic fake salt and default parameters (indistinguishable from a
  /// real one), never NOT_FOUND.
  $grpc.ResponseFuture<$0.GetNamespaceParamsResponse> getNamespaceParams(
    $0.GetNamespaceParamsRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$getNamespaceParams, request, options: options);
  }

  /// Logs a device into a namespace with auth_secret derived from the password
  /// and registers (or re-registers) the device key and proof. Unauthenticated.
  /// Rate limited per IP and per namespace.
  $grpc.ResponseFuture<$0.LoginResponse> login(
    $0.LoginRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$login, request, options: options);
  }

  /// Exchanges a refresh token for a new token pair (rotation). The presented
  /// refresh token becomes used; presenting a used token again revokes the
  /// whole token family. Unauthenticated (the refresh token is the credential).
  $grpc.ResponseFuture<$0.RefreshResponse> refresh(
    $0.RefreshRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$refresh, request, options: options);
  }

  /// Revokes the caller's refresh token family (and, optionally, the device
  /// itself). Requires an access token.
  $grpc.ResponseFuture<$0.LogoutResponse> logout(
    $0.LogoutRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$logout, request, options: options);
  }

  /// Registers push notifications for the authenticated OxwaldPass device.
  $grpc.ResponseFuture<$0.SetPushRegistrationResponse> setPushRegistration(
    $0.SetPushRegistrationRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$setPushRegistration, request, options: options);
  }

  // method descriptors

  static final _$getNamespaceParams = $grpc.ClientMethod<
          $0.GetNamespaceParamsRequest, $0.GetNamespaceParamsResponse>(
      '/buffer.v1.AuthService/GetNamespaceParams',
      ($0.GetNamespaceParamsRequest value) => value.writeToBuffer(),
      $0.GetNamespaceParamsResponse.fromBuffer);
  static final _$login = $grpc.ClientMethod<$0.LoginRequest, $0.LoginResponse>(
      '/buffer.v1.AuthService/Login',
      ($0.LoginRequest value) => value.writeToBuffer(),
      $0.LoginResponse.fromBuffer);
  static final _$refresh =
      $grpc.ClientMethod<$0.RefreshRequest, $0.RefreshResponse>(
          '/buffer.v1.AuthService/Refresh',
          ($0.RefreshRequest value) => value.writeToBuffer(),
          $0.RefreshResponse.fromBuffer);
  static final _$logout =
      $grpc.ClientMethod<$0.LogoutRequest, $0.LogoutResponse>(
          '/buffer.v1.AuthService/Logout',
          ($0.LogoutRequest value) => value.writeToBuffer(),
          $0.LogoutResponse.fromBuffer);
  static final _$setPushRegistration = $grpc.ClientMethod<
          $0.SetPushRegistrationRequest, $0.SetPushRegistrationResponse>(
      '/buffer.v1.AuthService/SetPushRegistration',
      ($0.SetPushRegistrationRequest value) => value.writeToBuffer(),
      $0.SetPushRegistrationResponse.fromBuffer);
}

@$pb.GrpcServiceName('buffer.v1.AuthService')
abstract class AuthServiceBase extends $grpc.Service {
  $core.String get $name => 'buffer.v1.AuthService';

  AuthServiceBase() {
    $addMethod($grpc.ServiceMethod<$0.GetNamespaceParamsRequest,
            $0.GetNamespaceParamsResponse>(
        'GetNamespaceParams',
        getNamespaceParams_Pre,
        false,
        false,
        ($core.List<$core.int> value) =>
            $0.GetNamespaceParamsRequest.fromBuffer(value),
        ($0.GetNamespaceParamsResponse value) => value.writeToBuffer()));
    $addMethod($grpc.ServiceMethod<$0.LoginRequest, $0.LoginResponse>(
        'Login',
        login_Pre,
        false,
        false,
        ($core.List<$core.int> value) => $0.LoginRequest.fromBuffer(value),
        ($0.LoginResponse value) => value.writeToBuffer()));
    $addMethod($grpc.ServiceMethod<$0.RefreshRequest, $0.RefreshResponse>(
        'Refresh',
        refresh_Pre,
        false,
        false,
        ($core.List<$core.int> value) => $0.RefreshRequest.fromBuffer(value),
        ($0.RefreshResponse value) => value.writeToBuffer()));
    $addMethod($grpc.ServiceMethod<$0.LogoutRequest, $0.LogoutResponse>(
        'Logout',
        logout_Pre,
        false,
        false,
        ($core.List<$core.int> value) => $0.LogoutRequest.fromBuffer(value),
        ($0.LogoutResponse value) => value.writeToBuffer()));
    $addMethod($grpc.ServiceMethod<$0.SetPushRegistrationRequest,
            $0.SetPushRegistrationResponse>(
        'SetPushRegistration',
        setPushRegistration_Pre,
        false,
        false,
        ($core.List<$core.int> value) =>
            $0.SetPushRegistrationRequest.fromBuffer(value),
        ($0.SetPushRegistrationResponse value) => value.writeToBuffer()));
  }

  $async.Future<$0.GetNamespaceParamsResponse> getNamespaceParams_Pre(
      $grpc.ServiceCall $call,
      $async.Future<$0.GetNamespaceParamsRequest> $request) async {
    return getNamespaceParams($call, await $request);
  }

  $async.Future<$0.GetNamespaceParamsResponse> getNamespaceParams(
      $grpc.ServiceCall call, $0.GetNamespaceParamsRequest request);

  $async.Future<$0.LoginResponse> login_Pre(
      $grpc.ServiceCall $call, $async.Future<$0.LoginRequest> $request) async {
    return login($call, await $request);
  }

  $async.Future<$0.LoginResponse> login(
      $grpc.ServiceCall call, $0.LoginRequest request);

  $async.Future<$0.RefreshResponse> refresh_Pre($grpc.ServiceCall $call,
      $async.Future<$0.RefreshRequest> $request) async {
    return refresh($call, await $request);
  }

  $async.Future<$0.RefreshResponse> refresh(
      $grpc.ServiceCall call, $0.RefreshRequest request);

  $async.Future<$0.LogoutResponse> logout_Pre(
      $grpc.ServiceCall $call, $async.Future<$0.LogoutRequest> $request) async {
    return logout($call, await $request);
  }

  $async.Future<$0.LogoutResponse> logout(
      $grpc.ServiceCall call, $0.LogoutRequest request);

  $async.Future<$0.SetPushRegistrationResponse> setPushRegistration_Pre(
      $grpc.ServiceCall $call,
      $async.Future<$0.SetPushRegistrationRequest> $request) async {
    return setPushRegistration($call, await $request);
  }

  $async.Future<$0.SetPushRegistrationResponse> setPushRegistration(
      $grpc.ServiceCall call, $0.SetPushRegistrationRequest request);
}
