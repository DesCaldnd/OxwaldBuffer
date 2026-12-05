// This is a generated file - do not edit.
//
// Generated from buffer/v1/auth.proto.

// @dart = 3.3

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names
// ignore_for_file: curly_braces_in_flow_control_structures
// ignore_for_file: deprecated_member_use_from_same_package, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_relative_imports

import 'dart:core' as $core;

import 'package:protobuf/protobuf.dart' as $pb;
import 'package:protobuf/well_known_types/google/protobuf/timestamp.pb.dart'
    as $2;

import 'common.pb.dart' as $1;

export 'package:protobuf/protobuf.dart' show GeneratedMessageGenericExtensions;

/// Request for AuthService.GetNamespaceParams.
class GetNamespaceParamsRequest extends $pb.GeneratedMessage {
  factory GetNamespaceParamsRequest({
    $core.String? namespace,
  }) {
    final result = GetNamespaceParamsRequest._();
    if (namespace != null) result.namespace = namespace;
    return result;
  }

  GetNamespaceParamsRequest._();

  factory GetNamespaceParamsRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetNamespaceParamsRequest()..mergeFromBuffer(data, registry);
  factory GetNamespaceParamsRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetNamespaceParamsRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'GetNamespaceParamsRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: GetNamespaceParamsRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'namespace')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetNamespaceParamsRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetNamespaceParamsRequest copyWith(
          void Function(GetNamespaceParamsRequest) updates) =>
      super.copyWith((message) => updates(message as GetNamespaceParamsRequest))
          as GetNamespaceParamsRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use GetNamespaceParamsRequest() / GetNamespaceParamsRequest.new instead')
  static GetNamespaceParamsRequest create() => GetNamespaceParamsRequest._();
  static $pb.GeneratedMessage $_createMessage() =>
      GetNamespaceParamsRequest._();
  @$core.override
  GetNamespaceParamsRequest createEmptyInstance() =>
      GetNamespaceParamsRequest._();
  @$core.pragma('dart2js:noInline')
  static GetNamespaceParamsRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<GetNamespaceParamsRequest>(
          GetNamespaceParamsRequest.$_createMessage);
  static GetNamespaceParamsRequest? _defaultInstance;

  /// Namespace name (^[a-z0-9][a-z0-9._-]{0,62}$). An invalid format yields
  /// INVALID_ARGUMENT / ERROR_REASON_INVALID_NAMESPACE_NAME.
  @$pb.TagNumber(1)
  $core.String get namespace => $_getSZ(0);
  @$pb.TagNumber(1)
  set namespace($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasNamespace() => $_has(0);
  @$pb.TagNumber(1)
  void clearNamespace() => $_clearField(1);
}

/// Response for AuthService.GetNamespaceParams.
class GetNamespaceParamsResponse extends $pb.GeneratedMessage {
  factory GetNamespaceParamsResponse({
    $core.List<$core.int>? salt,
    $1.Argon2Params? argon2,
    $core.int? protocolVersion,
    $core.String? serverVersion,
    $core.int? contractRevision,
  }) {
    final result = GetNamespaceParamsResponse._();
    if (salt != null) result.salt = salt;
    if (argon2 != null) result.argon2 = argon2;
    if (protocolVersion != null) result.protocolVersion = protocolVersion;
    if (serverVersion != null) result.serverVersion = serverVersion;
    if (contractRevision != null) result.contractRevision = contractRevision;
    return result;
  }

  GetNamespaceParamsResponse._();

  factory GetNamespaceParamsResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetNamespaceParamsResponse()..mergeFromBuffer(data, registry);
  factory GetNamespaceParamsResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetNamespaceParamsResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'GetNamespaceParamsResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: GetNamespaceParamsResponse.$_createMessage)
    ..a<$core.List<$core.int>>(
        1, _omitFieldNames ? '' : 'salt', $pb.PbFieldType.OY)
    ..aOM<$1.Argon2Params>(2, _omitFieldNames ? '' : 'argon2',
        subBuilder: $1.Argon2Params.$_createMessage)
    ..aI(3, _omitFieldNames ? '' : 'protocolVersion',
        fieldType: $pb.PbFieldType.OU3)
    ..aOS(4, _omitFieldNames ? '' : 'serverVersion')
    ..aI(5, _omitFieldNames ? '' : 'contractRevision',
        fieldType: $pb.PbFieldType.OU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetNamespaceParamsResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetNamespaceParamsResponse copyWith(
          void Function(GetNamespaceParamsResponse) updates) =>
      super.copyWith(
              (message) => updates(message as GetNamespaceParamsResponse))
          as GetNamespaceParamsResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use GetNamespaceParamsResponse() / GetNamespaceParamsResponse.new instead')
  static GetNamespaceParamsResponse create() => GetNamespaceParamsResponse._();
  static $pb.GeneratedMessage $_createMessage() =>
      GetNamespaceParamsResponse._();
  @$core.override
  GetNamespaceParamsResponse createEmptyInstance() =>
      GetNamespaceParamsResponse._();
  @$core.pragma('dart2js:noInline')
  static GetNamespaceParamsResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<GetNamespaceParamsResponse>(
          GetNamespaceParamsResponse.$_createMessage);
  static GetNamespaceParamsResponse? _defaultInstance;

  /// 16-byte Argon2id salt of the namespace (salt_ns, spec/crypto.md §3).
  @$pb.TagNumber(1)
  $core.List<$core.int> get salt => $_getN(0);
  @$pb.TagNumber(1)
  set salt($core.List<$core.int> value) => $_setBytes(0, value);
  @$pb.TagNumber(1)
  $core.bool hasSalt() => $_has(0);
  @$pb.TagNumber(1)
  void clearSalt() => $_clearField(1);

  /// Argon2id parameters to use with the salt.
  @$pb.TagNumber(2)
  $1.Argon2Params get argon2 => $_getN(1);
  @$pb.TagNumber(2)
  set argon2($1.Argon2Params value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasArgon2() => $_has(1);
  @$pb.TagNumber(2)
  void clearArgon2() => $_clearField(2);
  @$pb.TagNumber(2)
  $1.Argon2Params ensureArgon2() => $_ensure(1);

  /// Protocol version spoken by the server. This contract is version 1.
  /// A client that does not support it shows "unsupported protocol version".
  @$pb.TagNumber(3)
  $core.int get protocolVersion => $_getIZ(2);
  @$pb.TagNumber(3)
  set protocolVersion($core.int value) => $_setUnsignedInt32(2, value);
  @$pb.TagNumber(3)
  $core.bool hasProtocolVersion() => $_has(2);
  @$pb.TagNumber(3)
  void clearProtocolVersion() => $_clearField(3);

  /// Human-readable server version ("1.0.0"), informational only.
  @$pb.TagNumber(4)
  $core.String get serverVersion => $_getSZ(3);
  @$pb.TagNumber(4)
  set serverVersion($core.String value) => $_setString(3, value);
  @$pb.TagNumber(4)
  $core.bool hasServerVersion() => $_has(3);
  @$pb.TagNumber(4)
  void clearServerVersion() => $_clearField(4);

  /// (v1.2) Contract revision within protocol_version 1: 0 = v1.0/v1.1
  /// server, 2 = v1.2 (pinning, sensitive/opaque/signed clips, rich text,
  /// resumable uploads, scheduled rotation). Clients MUST NOT use v1.2
  /// features with a server reporting < 2. Also in LoginResponse.
  @$pb.TagNumber(5)
  $core.int get contractRevision => $_getIZ(4);
  @$pb.TagNumber(5)
  set contractRevision($core.int value) => $_setUnsignedInt32(4, value);
  @$pb.TagNumber(5)
  $core.bool hasContractRevision() => $_has(4);
  @$pb.TagNumber(5)
  void clearContractRevision() => $_clearField(5);
}

/// Request for AuthService.Login.
class LoginRequest extends $pb.GeneratedMessage {
  factory LoginRequest({
    $core.String? namespace,
    $core.List<$core.int>? authSecret,
    $core.String? deviceId,
    $core.String? displayName,
    $1.Platform? platform,
    $core.List<$core.int>? publicKey,
    $core.List<$core.int>? deviceProof,
    $core.int? protocolVersion,
    $core.String? clientVersion,
    $core.List<$core.int>? signingPublicKey,
    $core.List<$core.int>? signingKeyProof,
  }) {
    final result = LoginRequest._();
    if (namespace != null) result.namespace = namespace;
    if (authSecret != null) result.authSecret = authSecret;
    if (deviceId != null) result.deviceId = deviceId;
    if (displayName != null) result.displayName = displayName;
    if (platform != null) result.platform = platform;
    if (publicKey != null) result.publicKey = publicKey;
    if (deviceProof != null) result.deviceProof = deviceProof;
    if (protocolVersion != null) result.protocolVersion = protocolVersion;
    if (clientVersion != null) result.clientVersion = clientVersion;
    if (signingPublicKey != null) result.signingPublicKey = signingPublicKey;
    if (signingKeyProof != null) result.signingKeyProof = signingKeyProof;
    return result;
  }

  LoginRequest._();

  factory LoginRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LoginRequest()..mergeFromBuffer(data, registry);
  factory LoginRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LoginRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'LoginRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: LoginRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'namespace')
    ..a<$core.List<$core.int>>(
        2, _omitFieldNames ? '' : 'authSecret', $pb.PbFieldType.OY)
    ..aOS(3, _omitFieldNames ? '' : 'deviceId')
    ..aOS(4, _omitFieldNames ? '' : 'displayName')
    ..aE<$1.Platform>(5, _omitFieldNames ? '' : 'platform',
        enumValues: $1.Platform.values)
    ..a<$core.List<$core.int>>(
        6, _omitFieldNames ? '' : 'publicKey', $pb.PbFieldType.OY)
    ..a<$core.List<$core.int>>(
        7, _omitFieldNames ? '' : 'deviceProof', $pb.PbFieldType.OY)
    ..aI(8, _omitFieldNames ? '' : 'protocolVersion',
        fieldType: $pb.PbFieldType.OU3)
    ..aOS(9, _omitFieldNames ? '' : 'clientVersion')
    ..a<$core.List<$core.int>>(
        10, _omitFieldNames ? '' : 'signingPublicKey', $pb.PbFieldType.OY)
    ..a<$core.List<$core.int>>(
        11, _omitFieldNames ? '' : 'signingKeyProof', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LoginRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LoginRequest copyWith(void Function(LoginRequest) updates) =>
      super.copyWith((message) => updates(message as LoginRequest))
          as LoginRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use LoginRequest() / LoginRequest.new instead')
  static LoginRequest create() => LoginRequest._();
  static $pb.GeneratedMessage $_createMessage() => LoginRequest._();
  @$core.override
  LoginRequest createEmptyInstance() => LoginRequest._();
  @$core.pragma('dart2js:noInline')
  static LoginRequest getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<LoginRequest>(
          LoginRequest.$_createMessage);
  static LoginRequest? _defaultInstance;

  /// Namespace name.
  @$pb.TagNumber(1)
  $core.String get namespace => $_getSZ(0);
  @$pb.TagNumber(1)
  set namespace($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasNamespace() => $_has(0);
  @$pb.TagNumber(1)
  void clearNamespace() => $_clearField(1);

  /// 32-byte auth_secret = HKDF(master, "buffer/v1/auth") (spec/crypto.md §4).
  @$pb.TagNumber(2)
  $core.List<$core.int> get authSecret => $_getN(1);
  @$pb.TagNumber(2)
  set authSecret($core.List<$core.int> value) => $_setBytes(1, value);
  @$pb.TagNumber(2)
  $core.bool hasAuthSecret() => $_has(1);
  @$pb.TagNumber(2)
  void clearAuthSecret() => $_clearField(2);

  /// Device UUIDv7, ALWAYS generated by the client before the first login
  /// (it is an input of device_proof, so it cannot be server-assigned).
  /// Re-login of an existing device reuses its device_id and public_key.
  /// If the device_id exists with a different public_key -> ALREADY_EXISTS /
  /// ERROR_REASON_DEVICE_ID_CONFLICT (client generates a new id and key pair).
  /// If the device_id was revoked -> PERMISSION_DENIED /
  /// ERROR_REASON_DEVICE_REVOKED (client wipes keys, generates a new identity).
  @$pb.TagNumber(3)
  $core.String get deviceId => $_getSZ(2);
  @$pb.TagNumber(3)
  set deviceId($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasDeviceId() => $_has(2);
  @$pb.TagNumber(3)
  void clearDeviceId() => $_clearField(3);

  /// Device display name (see naming rules in common.proto). Updates the stored
  /// name on re-login.
  @$pb.TagNumber(4)
  $core.String get displayName => $_getSZ(3);
  @$pb.TagNumber(4)
  set displayName($core.String value) => $_setString(3, value);
  @$pb.TagNumber(4)
  $core.bool hasDisplayName() => $_has(3);
  @$pb.TagNumber(4)
  void clearDisplayName() => $_clearField(4);

  /// Device platform.
  @$pb.TagNumber(5)
  $1.Platform get platform => $_getN(4);
  @$pb.TagNumber(5)
  set platform($1.Platform value) => $_setField(5, value);
  @$pb.TagNumber(5)
  $core.bool hasPlatform() => $_has(4);
  @$pb.TagNumber(5)
  void clearPlatform() => $_clearField(5);

  /// Raw 32-byte X25519 public key of the device.
  @$pb.TagNumber(6)
  $core.List<$core.int> get publicKey => $_getN(5);
  @$pb.TagNumber(6)
  set publicKey($core.List<$core.int> value) => $_setBytes(5, value);
  @$pb.TagNumber(6)
  $core.bool hasPublicKey() => $_has(5);
  @$pb.TagNumber(6)
  void clearPublicKey() => $_clearField(6);

  /// 32-byte device_proof (spec/crypto.md §5) for (namespace, device_id,
  /// public_key). Stored as-is (the server cannot verify it); replaces the
  /// stored proof on re-login (e.g. after a password change).
  @$pb.TagNumber(7)
  $core.List<$core.int> get deviceProof => $_getN(6);
  @$pb.TagNumber(7)
  set deviceProof($core.List<$core.int> value) => $_setBytes(6, value);
  @$pb.TagNumber(7)
  $core.bool hasDeviceProof() => $_has(6);
  @$pb.TagNumber(7)
  void clearDeviceProof() => $_clearField(7);

  /// Protocol version the client speaks; MUST be 1. Anything else ->
  /// FAILED_PRECONDITION / ERROR_REASON_UNSUPPORTED_PROTOCOL_VERSION.
  @$pb.TagNumber(8)
  $core.int get protocolVersion => $_getIZ(7);
  @$pb.TagNumber(8)
  set protocolVersion($core.int value) => $_setUnsignedInt32(7, value);
  @$pb.TagNumber(8)
  $core.bool hasProtocolVersion() => $_has(7);
  @$pb.TagNumber(8)
  void clearProtocolVersion() => $_clearField(8);

  /// Free-form client version string ("1.0.0"), informational.
  @$pb.TagNumber(9)
  $core.String get clientVersion => $_getSZ(8);
  @$pb.TagNumber(9)
  set clientVersion($core.String value) => $_setString(8, value);
  @$pb.TagNumber(9)
  $core.bool hasClientVersion() => $_has(8);
  @$pb.TagNumber(9)
  void clearClientVersion() => $_clearField(9);

  /// (v1.2) Optional raw 32-byte Ed25519 signing public key of the device
  /// (spec/crypto.md §15). Either both signing fields are empty or both are
  /// 32 bytes, else INVALID_ARGUMENT / ERROR_REASON_INVALID_KEY_MATERIAL
  /// (field "signing_public_key" / "signing_key_proof"). Empty on re-login
  /// keeps the stored signing key (and its proof); non-empty replaces them
  /// (DeviceUpdated). Clients keep one signing key per (device, namespace)
  /// for the device's lifetime and re-send it with a fresh proof on every
  /// login (the proof changes when the password changes).
  @$pb.TagNumber(10)
  $core.List<$core.int> get signingPublicKey => $_getN(9);
  @$pb.TagNumber(10)
  set signingPublicKey($core.List<$core.int> value) => $_setBytes(9, value);
  @$pb.TagNumber(10)
  $core.bool hasSigningPublicKey() => $_has(9);
  @$pb.TagNumber(10)
  void clearSigningPublicKey() => $_clearField(10);

  /// (v1.2) 32-byte signing_key_proof for (namespace, device_id,
  /// signing_public_key) (spec/crypto.md §15.1). Stored as-is.
  @$pb.TagNumber(11)
  $core.List<$core.int> get signingKeyProof => $_getN(10);
  @$pb.TagNumber(11)
  set signingKeyProof($core.List<$core.int> value) => $_setBytes(10, value);
  @$pb.TagNumber(11)
  $core.bool hasSigningKeyProof() => $_has(10);
  @$pb.TagNumber(11)
  void clearSigningKeyProof() => $_clearField(11);
}

/// Response for AuthService.Login.
class LoginResponse extends $pb.GeneratedMessage {
  factory LoginResponse({
    TokenPair? tokens,
    $core.String? deviceId,
    $core.int? currentEpoch,
    $core.Iterable<$1.DeviceInfo>? devices,
    $1.ServerLimits? limits,
    $core.bool? rotationRequired,
    $2.Timestamp? serverTime,
    $core.int? protocolVersion,
    $1.NamespaceOptions? options,
    $core.int? minLiveEpoch,
    $core.int? contractRevision,
  }) {
    final result = LoginResponse._();
    if (tokens != null) result.tokens = tokens;
    if (deviceId != null) result.deviceId = deviceId;
    if (currentEpoch != null) result.currentEpoch = currentEpoch;
    if (devices != null) result.devices.addAll(devices);
    if (limits != null) result.limits = limits;
    if (rotationRequired != null) result.rotationRequired = rotationRequired;
    if (serverTime != null) result.serverTime = serverTime;
    if (protocolVersion != null) result.protocolVersion = protocolVersion;
    if (options != null) result.options = options;
    if (minLiveEpoch != null) result.minLiveEpoch = minLiveEpoch;
    if (contractRevision != null) result.contractRevision = contractRevision;
    return result;
  }

  LoginResponse._();

  factory LoginResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LoginResponse()..mergeFromBuffer(data, registry);
  factory LoginResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LoginResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'LoginResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: LoginResponse.$_createMessage)
    ..aOM<TokenPair>(1, _omitFieldNames ? '' : 'tokens',
        subBuilder: TokenPair.$_createMessage)
    ..aOS(2, _omitFieldNames ? '' : 'deviceId')
    ..aI(3, _omitFieldNames ? '' : 'currentEpoch',
        fieldType: $pb.PbFieldType.OU3)
    ..pPM<$1.DeviceInfo>(4, _omitFieldNames ? '' : 'devices',
        subBuilder: $1.DeviceInfo.$_createMessage)
    ..aOM<$1.ServerLimits>(5, _omitFieldNames ? '' : 'limits',
        subBuilder: $1.ServerLimits.$_createMessage)
    ..aOB(6, _omitFieldNames ? '' : 'rotationRequired')
    ..aOM<$2.Timestamp>(7, _omitFieldNames ? '' : 'serverTime',
        subBuilder: $2.Timestamp.$_createMessage)
    ..aI(8, _omitFieldNames ? '' : 'protocolVersion',
        fieldType: $pb.PbFieldType.OU3)
    ..aOM<$1.NamespaceOptions>(9, _omitFieldNames ? '' : 'options',
        subBuilder: $1.NamespaceOptions.$_createMessage)
    ..aI(10, _omitFieldNames ? '' : 'minLiveEpoch',
        fieldType: $pb.PbFieldType.OU3)
    ..aI(11, _omitFieldNames ? '' : 'contractRevision',
        fieldType: $pb.PbFieldType.OU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LoginResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LoginResponse copyWith(void Function(LoginResponse) updates) =>
      super.copyWith((message) => updates(message as LoginResponse))
          as LoginResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use LoginResponse() / LoginResponse.new instead')
  static LoginResponse create() => LoginResponse._();
  static $pb.GeneratedMessage $_createMessage() => LoginResponse._();
  @$core.override
  LoginResponse createEmptyInstance() => LoginResponse._();
  @$core.pragma('dart2js:noInline')
  static LoginResponse getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<LoginResponse>(
          LoginResponse.$_createMessage);
  static LoginResponse? _defaultInstance;

  /// Fresh access + refresh tokens (a new refresh family; any previous families
  /// of this device are revoked).
  @$pb.TagNumber(1)
  TokenPair get tokens => $_getN(0);
  @$pb.TagNumber(1)
  set tokens(TokenPair value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasTokens() => $_has(0);
  @$pb.TagNumber(1)
  void clearTokens() => $_clearField(1);
  @$pb.TagNumber(1)
  TokenPair ensureTokens() => $_ensure(0);

  /// Echo of the device_id (always equals LoginRequest.device_id).
  @$pb.TagNumber(2)
  $core.String get deviceId => $_getSZ(1);
  @$pb.TagNumber(2)
  set deviceId($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasDeviceId() => $_has(1);
  @$pb.TagNumber(2)
  void clearDeviceId() => $_clearField(2);

  /// Current key epoch of the namespace; 0 = no epoch exists yet, in which case
  /// the client generates K_ns and calls KeyService.CreateEpoch(epoch = 1).
  @$pb.TagNumber(3)
  $core.int get currentEpoch => $_getIZ(2);
  @$pb.TagNumber(3)
  set currentEpoch($core.int value) => $_setUnsignedInt32(2, value);
  @$pb.TagNumber(3)
  $core.bool hasCurrentEpoch() => $_has(2);
  @$pb.TagNumber(3)
  void clearCurrentEpoch() => $_clearField(3);

  /// All non-revoked devices of the namespace, including the caller.
  @$pb.TagNumber(4)
  $pb.PbList<$1.DeviceInfo> get devices => $_getList(3);

  /// Limits for this namespace.
  @$pb.TagNumber(5)
  $1.ServerLimits get limits => $_getN(4);
  @$pb.TagNumber(5)
  set limits($1.ServerLimits value) => $_setField(5, value);
  @$pb.TagNumber(5)
  $core.bool hasLimits() => $_has(4);
  @$pb.TagNumber(5)
  void clearLimits() => $_clearField(5);
  @$pb.TagNumber(5)
  $1.ServerLimits ensureLimits() => $_ensure(4);

  /// True if the namespace key must be rotated (a device was revoked or the
  /// password changed since current_epoch was created). A client that holds
  /// K_ns for current_epoch SHOULD rotate (CONTRACT.md "Rotation").
  @$pb.TagNumber(6)
  $core.bool get rotationRequired => $_getBF(5);
  @$pb.TagNumber(6)
  set rotationRequired($core.bool value) => $_setBool(5, value);
  @$pb.TagNumber(6)
  $core.bool hasRotationRequired() => $_has(5);
  @$pb.TagNumber(6)
  void clearRotationRequired() => $_clearField(6);

  /// Server wall-clock time, lets the client estimate clock skew.
  @$pb.TagNumber(7)
  $2.Timestamp get serverTime => $_getN(6);
  @$pb.TagNumber(7)
  set serverTime($2.Timestamp value) => $_setField(7, value);
  @$pb.TagNumber(7)
  $core.bool hasServerTime() => $_has(6);
  @$pb.TagNumber(7)
  void clearServerTime() => $_clearField(7);
  @$pb.TagNumber(7)
  $2.Timestamp ensureServerTime() => $_ensure(6);

  /// Protocol version spoken by the server (1).
  @$pb.TagNumber(8)
  $core.int get protocolVersion => $_getIZ(7);
  @$pb.TagNumber(8)
  set protocolVersion($core.int value) => $_setUnsignedInt32(7, value);
  @$pb.TagNumber(8)
  $core.bool hasProtocolVersion() => $_has(7);
  @$pb.TagNumber(8)
  void clearProtocolVersion() => $_clearField(8);

  /// (v1.2) Namespace options (hide_metadata, key_rotation_days). Absent on
  /// pre-v1.2 servers = defaults.
  @$pb.TagNumber(9)
  $1.NamespaceOptions get options => $_getN(8);
  @$pb.TagNumber(9)
  set options($1.NamespaceOptions value) => $_setField(9, value);
  @$pb.TagNumber(9)
  $core.bool hasOptions() => $_has(8);
  @$pb.TagNumber(9)
  void clearOptions() => $_clearField(9);
  @$pb.TagNumber(9)
  $1.NamespaceOptions ensureOptions() => $_ensure(8);

  /// (v1.2) Oldest key epoch still referenced by a live clip or file of the
  /// namespace (current_epoch if none; 0 if no epoch). Clients MAY delete
  /// K_ns of older epochs (CONTRACT.md §13.6).
  @$pb.TagNumber(10)
  $core.int get minLiveEpoch => $_getIZ(9);
  @$pb.TagNumber(10)
  set minLiveEpoch($core.int value) => $_setUnsignedInt32(9, value);
  @$pb.TagNumber(10)
  $core.bool hasMinLiveEpoch() => $_has(9);
  @$pb.TagNumber(10)
  void clearMinLiveEpoch() => $_clearField(10);

  /// (v1.2) See GetNamespaceParamsResponse.contract_revision (2 in v1.2).
  @$pb.TagNumber(11)
  $core.int get contractRevision => $_getIZ(10);
  @$pb.TagNumber(11)
  set contractRevision($core.int value) => $_setUnsignedInt32(10, value);
  @$pb.TagNumber(11)
  $core.bool hasContractRevision() => $_has(10);
  @$pb.TagNumber(11)
  void clearContractRevision() => $_clearField(11);
}

/// Access + refresh token pair.
class TokenPair extends $pb.GeneratedMessage {
  factory TokenPair({
    $core.String? accessToken,
    $2.Timestamp? accessExpiresAt,
    $core.String? refreshToken,
    $2.Timestamp? refreshExpiresAt,
  }) {
    final result = TokenPair._();
    if (accessToken != null) result.accessToken = accessToken;
    if (accessExpiresAt != null) result.accessExpiresAt = accessExpiresAt;
    if (refreshToken != null) result.refreshToken = refreshToken;
    if (refreshExpiresAt != null) result.refreshExpiresAt = refreshExpiresAt;
    return result;
  }

  TokenPair._();

  factory TokenPair.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      TokenPair()..mergeFromBuffer(data, registry);
  factory TokenPair.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      TokenPair()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'TokenPair',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: TokenPair.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'accessToken')
    ..aOM<$2.Timestamp>(2, _omitFieldNames ? '' : 'accessExpiresAt',
        subBuilder: $2.Timestamp.$_createMessage)
    ..aOS(3, _omitFieldNames ? '' : 'refreshToken')
    ..aOM<$2.Timestamp>(4, _omitFieldNames ? '' : 'refreshExpiresAt',
        subBuilder: $2.Timestamp.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  TokenPair clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  TokenPair copyWith(void Function(TokenPair) updates) =>
      super.copyWith((message) => updates(message as TokenPair)) as TokenPair;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use TokenPair() / TokenPair.new instead')
  static TokenPair create() => TokenPair._();
  static $pb.GeneratedMessage $_createMessage() => TokenPair._();
  @$core.override
  TokenPair createEmptyInstance() => TokenPair._();
  @$core.pragma('dart2js:noInline')
  static TokenPair getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<TokenPair>(TokenPair.$_createMessage);
  static TokenPair? _defaultInstance;

  /// Access token: compact JWS (JWT, alg EdDSA). Sent as
  /// `authorization: Bearer <access_token>`. Opaque to the client.
  @$pb.TagNumber(1)
  $core.String get accessToken => $_getSZ(0);
  @$pb.TagNumber(1)
  set accessToken($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasAccessToken() => $_has(0);
  @$pb.TagNumber(1)
  void clearAccessToken() => $_clearField(1);

  /// Expiry of the access token (JWT exp claim).
  @$pb.TagNumber(2)
  $2.Timestamp get accessExpiresAt => $_getN(1);
  @$pb.TagNumber(2)
  set accessExpiresAt($2.Timestamp value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasAccessExpiresAt() => $_has(1);
  @$pb.TagNumber(2)
  void clearAccessExpiresAt() => $_clearField(2);
  @$pb.TagNumber(2)
  $2.Timestamp ensureAccessExpiresAt() => $_ensure(1);

  /// Refresh token: 32 random bytes, base64url without padding (43 chars).
  /// Opaque to the client; store in secure storage.
  @$pb.TagNumber(3)
  $core.String get refreshToken => $_getSZ(2);
  @$pb.TagNumber(3)
  set refreshToken($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasRefreshToken() => $_has(2);
  @$pb.TagNumber(3)
  void clearRefreshToken() => $_clearField(3);

  /// Expiry of the refresh token (sliding: each Refresh extends it).
  @$pb.TagNumber(4)
  $2.Timestamp get refreshExpiresAt => $_getN(3);
  @$pb.TagNumber(4)
  set refreshExpiresAt($2.Timestamp value) => $_setField(4, value);
  @$pb.TagNumber(4)
  $core.bool hasRefreshExpiresAt() => $_has(3);
  @$pb.TagNumber(4)
  void clearRefreshExpiresAt() => $_clearField(4);
  @$pb.TagNumber(4)
  $2.Timestamp ensureRefreshExpiresAt() => $_ensure(3);
}

/// Request for AuthService.Refresh.
class RefreshRequest extends $pb.GeneratedMessage {
  factory RefreshRequest({
    $core.String? refreshToken,
  }) {
    final result = RefreshRequest._();
    if (refreshToken != null) result.refreshToken = refreshToken;
    return result;
  }

  RefreshRequest._();

  factory RefreshRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RefreshRequest()..mergeFromBuffer(data, registry);
  factory RefreshRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RefreshRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'RefreshRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: RefreshRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'refreshToken')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RefreshRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RefreshRequest copyWith(void Function(RefreshRequest) updates) =>
      super.copyWith((message) => updates(message as RefreshRequest))
          as RefreshRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use RefreshRequest() / RefreshRequest.new instead')
  static RefreshRequest create() => RefreshRequest._();
  static $pb.GeneratedMessage $_createMessage() => RefreshRequest._();
  @$core.override
  RefreshRequest createEmptyInstance() => RefreshRequest._();
  @$core.pragma('dart2js:noInline')
  static RefreshRequest getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<RefreshRequest>(
          RefreshRequest.$_createMessage);
  static RefreshRequest? _defaultInstance;

  /// The current refresh token.
  @$pb.TagNumber(1)
  $core.String get refreshToken => $_getSZ(0);
  @$pb.TagNumber(1)
  set refreshToken($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasRefreshToken() => $_has(0);
  @$pb.TagNumber(1)
  void clearRefreshToken() => $_clearField(1);
}

/// Response for AuthService.Refresh.
class RefreshResponse extends $pb.GeneratedMessage {
  factory RefreshResponse({
    TokenPair? tokens,
  }) {
    final result = RefreshResponse._();
    if (tokens != null) result.tokens = tokens;
    return result;
  }

  RefreshResponse._();

  factory RefreshResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RefreshResponse()..mergeFromBuffer(data, registry);
  factory RefreshResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RefreshResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'RefreshResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: RefreshResponse.$_createMessage)
    ..aOM<TokenPair>(1, _omitFieldNames ? '' : 'tokens',
        subBuilder: TokenPair.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RefreshResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RefreshResponse copyWith(void Function(RefreshResponse) updates) =>
      super.copyWith((message) => updates(message as RefreshResponse))
          as RefreshResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use RefreshResponse() / RefreshResponse.new instead')
  static RefreshResponse create() => RefreshResponse._();
  static $pb.GeneratedMessage $_createMessage() => RefreshResponse._();
  @$core.override
  RefreshResponse createEmptyInstance() => RefreshResponse._();
  @$core.pragma('dart2js:noInline')
  static RefreshResponse getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<RefreshResponse>(
          RefreshResponse.$_createMessage);
  static RefreshResponse? _defaultInstance;

  /// New token pair; the presented refresh token is now used.
  @$pb.TagNumber(1)
  TokenPair get tokens => $_getN(0);
  @$pb.TagNumber(1)
  set tokens(TokenPair value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasTokens() => $_has(0);
  @$pb.TagNumber(1)
  void clearTokens() => $_clearField(1);
  @$pb.TagNumber(1)
  TokenPair ensureTokens() => $_ensure(0);
}

/// Request for AuthService.Logout.
class LogoutRequest extends $pb.GeneratedMessage {
  factory LogoutRequest({
    $core.bool? revokeDevice,
  }) {
    final result = LogoutRequest._();
    if (revokeDevice != null) result.revokeDevice = revokeDevice;
    return result;
  }

  LogoutRequest._();

  factory LogoutRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LogoutRequest()..mergeFromBuffer(data, registry);
  factory LogoutRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LogoutRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'LogoutRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: LogoutRequest.$_createMessage)
    ..aOB(1, _omitFieldNames ? '' : 'revokeDevice')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LogoutRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LogoutRequest copyWith(void Function(LogoutRequest) updates) =>
      super.copyWith((message) => updates(message as LogoutRequest))
          as LogoutRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use LogoutRequest() / LogoutRequest.new instead')
  static LogoutRequest create() => LogoutRequest._();
  static $pb.GeneratedMessage $_createMessage() => LogoutRequest._();
  @$core.override
  LogoutRequest createEmptyInstance() => LogoutRequest._();
  @$core.pragma('dart2js:noInline')
  static LogoutRequest getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<LogoutRequest>(
          LogoutRequest.$_createMessage);
  static LogoutRequest? _defaultInstance;

  /// If true the calling device is also revoked (used by "remove namespace
  /// from this device"): it disappears from device lists, a DeviceRevoked
  /// event is broadcast and rotation_required is set. If false only the token
  /// family is revoked and the device can log in again with the password.
  @$pb.TagNumber(1)
  $core.bool get revokeDevice => $_getBF(0);
  @$pb.TagNumber(1)
  set revokeDevice($core.bool value) => $_setBool(0, value);
  @$pb.TagNumber(1)
  $core.bool hasRevokeDevice() => $_has(0);
  @$pb.TagNumber(1)
  void clearRevokeDevice() => $_clearField(1);
}

/// Response for AuthService.Logout.
class LogoutResponse extends $pb.GeneratedMessage {
  factory LogoutResponse() => LogoutResponse._();

  LogoutResponse._();

  factory LogoutResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LogoutResponse()..mergeFromBuffer(data, registry);
  factory LogoutResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LogoutResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'LogoutResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: LogoutResponse.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LogoutResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LogoutResponse copyWith(void Function(LogoutResponse) updates) =>
      super.copyWith((message) => updates(message as LogoutResponse))
          as LogoutResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use LogoutResponse() / LogoutResponse.new instead')
  static LogoutResponse create() => LogoutResponse._();
  static $pb.GeneratedMessage $_createMessage() => LogoutResponse._();
  @$core.override
  LogoutResponse createEmptyInstance() => LogoutResponse._();
  @$core.pragma('dart2js:noInline')
  static LogoutResponse getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<LogoutResponse>(
          LogoutResponse.$_createMessage);
  static LogoutResponse? _defaultInstance;
}

class SetPushRegistrationRequest extends $pb.GeneratedMessage {
  factory SetPushRegistrationRequest({
    $core.String? fcmToken,
    $core.bool? files,
    $core.bool? clips,
  }) {
    final result = SetPushRegistrationRequest._();
    if (fcmToken != null) result.fcmToken = fcmToken;
    if (files != null) result.files = files;
    if (clips != null) result.clips = clips;
    return result;
  }

  SetPushRegistrationRequest._();

  factory SetPushRegistrationRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SetPushRegistrationRequest()..mergeFromBuffer(data, registry);
  factory SetPushRegistrationRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SetPushRegistrationRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SetPushRegistrationRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: SetPushRegistrationRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'fcmToken')
    ..aOB(2, _omitFieldNames ? '' : 'files')
    ..aOB(3, _omitFieldNames ? '' : 'clips')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SetPushRegistrationRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SetPushRegistrationRequest copyWith(
          void Function(SetPushRegistrationRequest) updates) =>
      super.copyWith(
              (message) => updates(message as SetPushRegistrationRequest))
          as SetPushRegistrationRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use SetPushRegistrationRequest() / SetPushRegistrationRequest.new instead')
  static SetPushRegistrationRequest create() => SetPushRegistrationRequest._();
  static $pb.GeneratedMessage $_createMessage() =>
      SetPushRegistrationRequest._();
  @$core.override
  SetPushRegistrationRequest createEmptyInstance() =>
      SetPushRegistrationRequest._();
  @$core.pragma('dart2js:noInline')
  static SetPushRegistrationRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SetPushRegistrationRequest>(
          SetPushRegistrationRequest.$_createMessage);
  static SetPushRegistrationRequest? _defaultInstance;

  /// Empty removes this installation's registration.
  @$pb.TagNumber(1)
  $core.String get fcmToken => $_getSZ(0);
  @$pb.TagNumber(1)
  set fcmToken($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasFcmToken() => $_has(0);
  @$pb.TagNumber(1)
  void clearFcmToken() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.bool get files => $_getBF(1);
  @$pb.TagNumber(2)
  set files($core.bool value) => $_setBool(1, value);
  @$pb.TagNumber(2)
  $core.bool hasFiles() => $_has(1);
  @$pb.TagNumber(2)
  void clearFiles() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.bool get clips => $_getBF(2);
  @$pb.TagNumber(3)
  set clips($core.bool value) => $_setBool(2, value);
  @$pb.TagNumber(3)
  $core.bool hasClips() => $_has(2);
  @$pb.TagNumber(3)
  void clearClips() => $_clearField(3);
}

class SetPushRegistrationResponse extends $pb.GeneratedMessage {
  factory SetPushRegistrationResponse() => SetPushRegistrationResponse._();

  SetPushRegistrationResponse._();

  factory SetPushRegistrationResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SetPushRegistrationResponse()..mergeFromBuffer(data, registry);
  factory SetPushRegistrationResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SetPushRegistrationResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SetPushRegistrationResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: SetPushRegistrationResponse.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SetPushRegistrationResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SetPushRegistrationResponse copyWith(
          void Function(SetPushRegistrationResponse) updates) =>
      super.copyWith(
              (message) => updates(message as SetPushRegistrationResponse))
          as SetPushRegistrationResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use SetPushRegistrationResponse() / SetPushRegistrationResponse.new instead')
  static SetPushRegistrationResponse create() =>
      SetPushRegistrationResponse._();
  static $pb.GeneratedMessage $_createMessage() =>
      SetPushRegistrationResponse._();
  @$core.override
  SetPushRegistrationResponse createEmptyInstance() =>
      SetPushRegistrationResponse._();
  @$core.pragma('dart2js:noInline')
  static SetPushRegistrationResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SetPushRegistrationResponse>(
          SetPushRegistrationResponse.$_createMessage);
  static SetPushRegistrationResponse? _defaultInstance;
}

const $core.bool _omitFieldNames =
    $core.bool.fromEnvironment('protobuf.omit_field_names');
const $core.bool _omitMessageNames =
    $core.bool.fromEnvironment('protobuf.omit_message_names');
