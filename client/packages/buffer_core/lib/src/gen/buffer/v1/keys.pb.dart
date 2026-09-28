// This is a generated file - do not edit.
//
// Generated from buffer/v1/keys.proto.

// @dart = 3.3

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names
// ignore_for_file: curly_braces_in_flow_control_structures
// ignore_for_file: deprecated_member_use_from_same_package, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_relative_imports

import 'dart:core' as $core;

import 'package:protobuf/protobuf.dart' as $pb;
import 'package:protobuf/well_known_types/google/protobuf/timestamp.pb.dart'
    as $1;

import 'common.pb.dart' as $2;
import 'keys.pbenum.dart';

export 'package:protobuf/protobuf.dart' show GeneratedMessageGenericExtensions;

export 'keys.pbenum.dart';

/// Metadata of a key epoch (the key itself never reaches the server).
class EpochInfo extends $pb.GeneratedMessage {
  factory EpochInfo({
    $core.int? epoch,
    $1.Timestamp? createdAt,
    $core.String? createdByDeviceId,
    EpochReason? reason,
  }) {
    final result = EpochInfo._();
    if (epoch != null) result.epoch = epoch;
    if (createdAt != null) result.createdAt = createdAt;
    if (createdByDeviceId != null) result.createdByDeviceId = createdByDeviceId;
    if (reason != null) result.reason = reason;
    return result;
  }

  EpochInfo._();

  factory EpochInfo.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      EpochInfo()..mergeFromBuffer(data, registry);
  factory EpochInfo.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      EpochInfo()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'EpochInfo',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: EpochInfo.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'epoch', fieldType: $pb.PbFieldType.OU3)
    ..aOM<$1.Timestamp>(2, _omitFieldNames ? '' : 'createdAt',
        subBuilder: $1.Timestamp.$_createMessage)
    ..aOS(3, _omitFieldNames ? '' : 'createdByDeviceId')
    ..aE<EpochReason>(4, _omitFieldNames ? '' : 'reason',
        enumValues: EpochReason.values)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  EpochInfo clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  EpochInfo copyWith(void Function(EpochInfo) updates) =>
      super.copyWith((message) => updates(message as EpochInfo)) as EpochInfo;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use EpochInfo() / EpochInfo.new instead')
  static EpochInfo create() => EpochInfo._();
  static $pb.GeneratedMessage $_createMessage() => EpochInfo._();
  @$core.override
  EpochInfo createEmptyInstance() => EpochInfo._();
  @$core.pragma('dart2js:noInline')
  static EpochInfo getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<EpochInfo>(EpochInfo.$_createMessage);
  static EpochInfo? _defaultInstance;

  /// Epoch number (1, 2, ...).
  @$pb.TagNumber(1)
  $core.int get epoch => $_getIZ(0);
  @$pb.TagNumber(1)
  set epoch($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasEpoch() => $_has(0);
  @$pb.TagNumber(1)
  void clearEpoch() => $_clearField(1);

  /// When the server accepted CreateEpoch.
  @$pb.TagNumber(2)
  $1.Timestamp get createdAt => $_getN(1);
  @$pb.TagNumber(2)
  set createdAt($1.Timestamp value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasCreatedAt() => $_has(1);
  @$pb.TagNumber(2)
  void clearCreatedAt() => $_clearField(2);
  @$pb.TagNumber(2)
  $1.Timestamp ensureCreatedAt() => $_ensure(1);

  /// Device that created the epoch.
  @$pb.TagNumber(3)
  $core.String get createdByDeviceId => $_getSZ(2);
  @$pb.TagNumber(3)
  set createdByDeviceId($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasCreatedByDeviceId() => $_has(2);
  @$pb.TagNumber(3)
  void clearCreatedByDeviceId() => $_clearField(3);

  /// Reason given by the creator.
  @$pb.TagNumber(4)
  EpochReason get reason => $_getN(3);
  @$pb.TagNumber(4)
  set reason(EpochReason value) => $_setField(4, value);
  @$pb.TagNumber(4)
  $core.bool hasReason() => $_has(3);
  @$pb.TagNumber(4)
  void clearReason() => $_clearField(4);
}

/// K_ns of one epoch encrypted for one recipient device (spec/crypto.md §7).
class KeyEnvelope extends $pb.GeneratedMessage {
  factory KeyEnvelope({
    $core.int? epoch,
    $core.String? senderDeviceId,
    $core.String? recipientDeviceId,
    $core.List<$core.int>? hkdfSalt,
    $core.List<$core.int>? nonce,
    $core.List<$core.int>? ciphertext,
    $core.List<$core.int>? senderPublicKey,
    $core.List<$core.int>? senderDeviceProof,
    $1.Timestamp? createdAt,
  }) {
    final result = KeyEnvelope._();
    if (epoch != null) result.epoch = epoch;
    if (senderDeviceId != null) result.senderDeviceId = senderDeviceId;
    if (recipientDeviceId != null) result.recipientDeviceId = recipientDeviceId;
    if (hkdfSalt != null) result.hkdfSalt = hkdfSalt;
    if (nonce != null) result.nonce = nonce;
    if (ciphertext != null) result.ciphertext = ciphertext;
    if (senderPublicKey != null) result.senderPublicKey = senderPublicKey;
    if (senderDeviceProof != null) result.senderDeviceProof = senderDeviceProof;
    if (createdAt != null) result.createdAt = createdAt;
    return result;
  }

  KeyEnvelope._();

  factory KeyEnvelope.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      KeyEnvelope()..mergeFromBuffer(data, registry);
  factory KeyEnvelope.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      KeyEnvelope()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'KeyEnvelope',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: KeyEnvelope.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'epoch', fieldType: $pb.PbFieldType.OU3)
    ..aOS(2, _omitFieldNames ? '' : 'senderDeviceId')
    ..aOS(3, _omitFieldNames ? '' : 'recipientDeviceId')
    ..a<$core.List<$core.int>>(
        4, _omitFieldNames ? '' : 'hkdfSalt', $pb.PbFieldType.OY)
    ..a<$core.List<$core.int>>(
        5, _omitFieldNames ? '' : 'nonce', $pb.PbFieldType.OY)
    ..a<$core.List<$core.int>>(
        6, _omitFieldNames ? '' : 'ciphertext', $pb.PbFieldType.OY)
    ..a<$core.List<$core.int>>(
        7, _omitFieldNames ? '' : 'senderPublicKey', $pb.PbFieldType.OY)
    ..a<$core.List<$core.int>>(
        8, _omitFieldNames ? '' : 'senderDeviceProof', $pb.PbFieldType.OY)
    ..aOM<$1.Timestamp>(9, _omitFieldNames ? '' : 'createdAt',
        subBuilder: $1.Timestamp.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  KeyEnvelope clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  KeyEnvelope copyWith(void Function(KeyEnvelope) updates) =>
      super.copyWith((message) => updates(message as KeyEnvelope))
          as KeyEnvelope;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use KeyEnvelope() / KeyEnvelope.new instead')
  static KeyEnvelope create() => KeyEnvelope._();
  static $pb.GeneratedMessage $_createMessage() => KeyEnvelope._();
  @$core.override
  KeyEnvelope createEmptyInstance() => KeyEnvelope._();
  @$core.pragma('dart2js:noInline')
  static KeyEnvelope getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<KeyEnvelope>(
          KeyEnvelope.$_createMessage);
  static KeyEnvelope? _defaultInstance;

  /// Epoch whose K_ns is wrapped. Must be an existing epoch (or, inside
  /// CreateEpochRequest, the epoch being created).
  @$pb.TagNumber(1)
  $core.int get epoch => $_getIZ(0);
  @$pb.TagNumber(1)
  set epoch($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasEpoch() => $_has(0);
  @$pb.TagNumber(1)
  void clearEpoch() => $_clearField(1);

  /// Device that produced the envelope. MUST equal the caller on submit.
  @$pb.TagNumber(2)
  $core.String get senderDeviceId => $_getSZ(1);
  @$pb.TagNumber(2)
  set senderDeviceId($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasSenderDeviceId() => $_has(1);
  @$pb.TagNumber(2)
  void clearSenderDeviceId() => $_clearField(2);

  /// Device the envelope is for.
  @$pb.TagNumber(3)
  $core.String get recipientDeviceId => $_getSZ(2);
  @$pb.TagNumber(3)
  set recipientDeviceId($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasRecipientDeviceId() => $_has(2);
  @$pb.TagNumber(3)
  void clearRecipientDeviceId() => $_clearField(3);

  /// 32 random bytes: HKDF salt for the wrap key.
  @$pb.TagNumber(4)
  $core.List<$core.int> get hkdfSalt => $_getN(3);
  @$pb.TagNumber(4)
  set hkdfSalt($core.List<$core.int> value) => $_setBytes(3, value);
  @$pb.TagNumber(4)
  $core.bool hasHkdfSalt() => $_has(3);
  @$pb.TagNumber(4)
  void clearHkdfSalt() => $_clearField(4);

  /// 12 random bytes: AES-256-GCM nonce.
  @$pb.TagNumber(5)
  $core.List<$core.int> get nonce => $_getN(4);
  @$pb.TagNumber(5)
  set nonce($core.List<$core.int> value) => $_setBytes(4, value);
  @$pb.TagNumber(5)
  $core.bool hasNonce() => $_has(4);
  @$pb.TagNumber(5)
  void clearNonce() => $_clearField(5);

  /// AES-256-GCM(wrap_key, nonce, K_ns, aad): 32-byte key + 16-byte tag = 48 bytes.
  @$pb.TagNumber(6)
  $core.List<$core.int> get ciphertext => $_getN(5);
  @$pb.TagNumber(6)
  set ciphertext($core.List<$core.int> value) => $_setBytes(5, value);
  @$pb.TagNumber(6)
  $core.bool hasCiphertext() => $_has(5);
  @$pb.TagNumber(6)
  void clearCiphertext() => $_clearField(6);

  /// Server-populated on read (ignored on submit): sender's X25519 public key
  /// as registered on the server at submission time.
  @$pb.TagNumber(7)
  $core.List<$core.int> get senderPublicKey => $_getN(6);
  @$pb.TagNumber(7)
  set senderPublicKey($core.List<$core.int> value) => $_setBytes(6, value);
  @$pb.TagNumber(7)
  $core.bool hasSenderPublicKey() => $_has(6);
  @$pb.TagNumber(7)
  void clearSenderPublicKey() => $_clearField(7);

  /// Server-populated on read (ignored on submit): sender's device_proof at
  /// submission time. The recipient MUST verify it with its own proof_key for
  /// (namespace, sender_device_id, sender_public_key) before using the
  /// envelope.
  @$pb.TagNumber(8)
  $core.List<$core.int> get senderDeviceProof => $_getN(7);
  @$pb.TagNumber(8)
  set senderDeviceProof($core.List<$core.int> value) => $_setBytes(7, value);
  @$pb.TagNumber(8)
  $core.bool hasSenderDeviceProof() => $_has(7);
  @$pb.TagNumber(8)
  void clearSenderDeviceProof() => $_clearField(8);

  /// Server-populated on read (ignored on submit): when the server stored it.
  @$pb.TagNumber(9)
  $1.Timestamp get createdAt => $_getN(8);
  @$pb.TagNumber(9)
  set createdAt($1.Timestamp value) => $_setField(9, value);
  @$pb.TagNumber(9)
  $core.bool hasCreatedAt() => $_has(8);
  @$pb.TagNumber(9)
  void clearCreatedAt() => $_clearField(9);
  @$pb.TagNumber(9)
  $1.Timestamp ensureCreatedAt() => $_ensure(8);
}

/// Request for KeyService.ListDevices.
class ListDevicesRequest extends $pb.GeneratedMessage {
  factory ListDevicesRequest({
    $core.bool? includeRevoked,
  }) {
    final result = ListDevicesRequest._();
    if (includeRevoked != null) result.includeRevoked = includeRevoked;
    return result;
  }

  ListDevicesRequest._();

  factory ListDevicesRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListDevicesRequest()..mergeFromBuffer(data, registry);
  factory ListDevicesRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListDevicesRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ListDevicesRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: ListDevicesRequest.$_createMessage)
    ..aOB(1, _omitFieldNames ? '' : 'includeRevoked')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListDevicesRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListDevicesRequest copyWith(void Function(ListDevicesRequest) updates) =>
      super.copyWith((message) => updates(message as ListDevicesRequest))
          as ListDevicesRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ListDevicesRequest() / ListDevicesRequest.new instead')
  static ListDevicesRequest create() => ListDevicesRequest._();
  static $pb.GeneratedMessage $_createMessage() => ListDevicesRequest._();
  @$core.override
  ListDevicesRequest createEmptyInstance() => ListDevicesRequest._();
  @$core.pragma('dart2js:noInline')
  static ListDevicesRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<ListDevicesRequest>(
          ListDevicesRequest.$_createMessage);
  static ListDevicesRequest? _defaultInstance;

  /// Also return revoked devices (with DeviceInfo.revoked = true).
  @$pb.TagNumber(1)
  $core.bool get includeRevoked => $_getBF(0);
  @$pb.TagNumber(1)
  set includeRevoked($core.bool value) => $_setBool(0, value);
  @$pb.TagNumber(1)
  $core.bool hasIncludeRevoked() => $_has(0);
  @$pb.TagNumber(1)
  void clearIncludeRevoked() => $_clearField(1);
}

/// Response for KeyService.ListDevices.
class ListDevicesResponse extends $pb.GeneratedMessage {
  factory ListDevicesResponse({
    $core.Iterable<$2.DeviceInfo>? devices,
    $core.int? currentEpoch,
    EpochInfo? currentEpochInfo,
    $core.bool? rotationRequired,
    $core.int? minLiveEpoch,
  }) {
    final result = ListDevicesResponse._();
    if (devices != null) result.devices.addAll(devices);
    if (currentEpoch != null) result.currentEpoch = currentEpoch;
    if (currentEpochInfo != null) result.currentEpochInfo = currentEpochInfo;
    if (rotationRequired != null) result.rotationRequired = rotationRequired;
    if (minLiveEpoch != null) result.minLiveEpoch = minLiveEpoch;
    return result;
  }

  ListDevicesResponse._();

  factory ListDevicesResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListDevicesResponse()..mergeFromBuffer(data, registry);
  factory ListDevicesResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListDevicesResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ListDevicesResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: ListDevicesResponse.$_createMessage)
    ..pPM<$2.DeviceInfo>(1, _omitFieldNames ? '' : 'devices',
        subBuilder: $2.DeviceInfo.$_createMessage)
    ..aI(2, _omitFieldNames ? '' : 'currentEpoch',
        fieldType: $pb.PbFieldType.OU3)
    ..aOM<EpochInfo>(3, _omitFieldNames ? '' : 'currentEpochInfo',
        subBuilder: EpochInfo.$_createMessage)
    ..aOB(4, _omitFieldNames ? '' : 'rotationRequired')
    ..aI(5, _omitFieldNames ? '' : 'minLiveEpoch',
        fieldType: $pb.PbFieldType.OU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListDevicesResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListDevicesResponse copyWith(void Function(ListDevicesResponse) updates) =>
      super.copyWith((message) => updates(message as ListDevicesResponse))
          as ListDevicesResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core
      .Deprecated('Use ListDevicesResponse() / ListDevicesResponse.new instead')
  static ListDevicesResponse create() => ListDevicesResponse._();
  static $pb.GeneratedMessage $_createMessage() => ListDevicesResponse._();
  @$core.override
  ListDevicesResponse createEmptyInstance() => ListDevicesResponse._();
  @$core.pragma('dart2js:noInline')
  static ListDevicesResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<ListDevicesResponse>(
          ListDevicesResponse.$_createMessage);
  static ListDevicesResponse? _defaultInstance;

  /// Devices of the namespace (non-revoked unless include_revoked).
  @$pb.TagNumber(1)
  $pb.PbList<$2.DeviceInfo> get devices => $_getList(0);

  /// Current key epoch; 0 = none yet.
  @$pb.TagNumber(2)
  $core.int get currentEpoch => $_getIZ(1);
  @$pb.TagNumber(2)
  set currentEpoch($core.int value) => $_setUnsignedInt32(1, value);
  @$pb.TagNumber(2)
  $core.bool hasCurrentEpoch() => $_has(1);
  @$pb.TagNumber(2)
  void clearCurrentEpoch() => $_clearField(2);

  /// Metadata of the current epoch; absent when current_epoch == 0.
  @$pb.TagNumber(3)
  EpochInfo get currentEpochInfo => $_getN(2);
  @$pb.TagNumber(3)
  set currentEpochInfo(EpochInfo value) => $_setField(3, value);
  @$pb.TagNumber(3)
  $core.bool hasCurrentEpochInfo() => $_has(2);
  @$pb.TagNumber(3)
  void clearCurrentEpochInfo() => $_clearField(3);
  @$pb.TagNumber(3)
  EpochInfo ensureCurrentEpochInfo() => $_ensure(2);

  /// True if K_ns must be rotated (see LoginResponse.rotation_required).
  @$pb.TagNumber(4)
  $core.bool get rotationRequired => $_getBF(3);
  @$pb.TagNumber(4)
  set rotationRequired($core.bool value) => $_setBool(3, value);
  @$pb.TagNumber(4)
  $core.bool hasRotationRequired() => $_has(3);
  @$pb.TagNumber(4)
  void clearRotationRequired() => $_clearField(4);

  /// (v1.2) See LoginResponse.min_live_epoch.
  @$pb.TagNumber(5)
  $core.int get minLiveEpoch => $_getIZ(4);
  @$pb.TagNumber(5)
  set minLiveEpoch($core.int value) => $_setUnsignedInt32(4, value);
  @$pb.TagNumber(5)
  $core.bool hasMinLiveEpoch() => $_has(4);
  @$pb.TagNumber(5)
  void clearMinLiveEpoch() => $_clearField(5);
}

/// Request for KeyService.CreateEpoch.
class CreateEpochRequest extends $pb.GeneratedMessage {
  factory CreateEpochRequest({
    $core.int? epoch,
    EpochReason? reason,
    $core.Iterable<KeyEnvelope>? envelopes,
  }) {
    final result = CreateEpochRequest._();
    if (epoch != null) result.epoch = epoch;
    if (reason != null) result.reason = reason;
    if (envelopes != null) result.envelopes.addAll(envelopes);
    return result;
  }

  CreateEpochRequest._();

  factory CreateEpochRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CreateEpochRequest()..mergeFromBuffer(data, registry);
  factory CreateEpochRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CreateEpochRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'CreateEpochRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: CreateEpochRequest.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'epoch', fieldType: $pb.PbFieldType.OU3)
    ..aE<EpochReason>(2, _omitFieldNames ? '' : 'reason',
        enumValues: EpochReason.values)
    ..pPM<KeyEnvelope>(3, _omitFieldNames ? '' : 'envelopes',
        subBuilder: KeyEnvelope.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CreateEpochRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CreateEpochRequest copyWith(void Function(CreateEpochRequest) updates) =>
      super.copyWith((message) => updates(message as CreateEpochRequest))
          as CreateEpochRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use CreateEpochRequest() / CreateEpochRequest.new instead')
  static CreateEpochRequest create() => CreateEpochRequest._();
  static $pb.GeneratedMessage $_createMessage() => CreateEpochRequest._();
  @$core.override
  CreateEpochRequest createEmptyInstance() => CreateEpochRequest._();
  @$core.pragma('dart2js:noInline')
  static CreateEpochRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<CreateEpochRequest>(
          CreateEpochRequest.$_createMessage);
  static CreateEpochRequest? _defaultInstance;

  /// New epoch number; MUST be current_epoch + 1 (1 for the first epoch).
  /// == current_epoch (lost the race) -> ALREADY_EXISTS /
  /// ERROR_REASON_EPOCH_ALREADY_EXISTS; any other value -> FAILED_PRECONDITION
  /// / ERROR_REASON_EPOCH_NOT_NEXT. ErrorInfo.metadata["current_epoch"] holds
  /// the actual current epoch in both cases.
  @$pb.TagNumber(1)
  $core.int get epoch => $_getIZ(0);
  @$pb.TagNumber(1)
  set epoch($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasEpoch() => $_has(0);
  @$pb.TagNumber(1)
  void clearEpoch() => $_clearField(1);

  /// Why the epoch is created.
  @$pb.TagNumber(2)
  EpochReason get reason => $_getN(1);
  @$pb.TagNumber(2)
  set reason(EpochReason value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasReason() => $_has(1);
  @$pb.TagNumber(2)
  void clearReason() => $_clearField(2);

  /// Envelopes of the new K_ns for other devices (all with epoch == epoch,
  /// sender == caller). Envelopes for the caller itself are allowed but not
  /// required. Devices whose proof the creator could not verify (e.g.
  /// needs_relogin) are skipped and get the key later via KeyRequested.
  @$pb.TagNumber(3)
  $pb.PbList<KeyEnvelope> get envelopes => $_getList(2);
}

/// Response for KeyService.CreateEpoch.
class CreateEpochResponse extends $pb.GeneratedMessage {
  factory CreateEpochResponse({
    EpochInfo? epoch,
  }) {
    final result = CreateEpochResponse._();
    if (epoch != null) result.epoch = epoch;
    return result;
  }

  CreateEpochResponse._();

  factory CreateEpochResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CreateEpochResponse()..mergeFromBuffer(data, registry);
  factory CreateEpochResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CreateEpochResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'CreateEpochResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: CreateEpochResponse.$_createMessage)
    ..aOM<EpochInfo>(1, _omitFieldNames ? '' : 'epoch',
        subBuilder: EpochInfo.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CreateEpochResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CreateEpochResponse copyWith(void Function(CreateEpochResponse) updates) =>
      super.copyWith((message) => updates(message as CreateEpochResponse))
          as CreateEpochResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core
      .Deprecated('Use CreateEpochResponse() / CreateEpochResponse.new instead')
  static CreateEpochResponse create() => CreateEpochResponse._();
  static $pb.GeneratedMessage $_createMessage() => CreateEpochResponse._();
  @$core.override
  CreateEpochResponse createEmptyInstance() => CreateEpochResponse._();
  @$core.pragma('dart2js:noInline')
  static CreateEpochResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<CreateEpochResponse>(
          CreateEpochResponse.$_createMessage);
  static CreateEpochResponse? _defaultInstance;

  /// Metadata of the created epoch.
  @$pb.TagNumber(1)
  EpochInfo get epoch => $_getN(0);
  @$pb.TagNumber(1)
  set epoch(EpochInfo value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasEpoch() => $_has(0);
  @$pb.TagNumber(1)
  void clearEpoch() => $_clearField(1);
  @$pb.TagNumber(1)
  EpochInfo ensureEpoch() => $_ensure(0);
}

/// Request for KeyService.SubmitEnvelopes.
class SubmitEnvelopesRequest extends $pb.GeneratedMessage {
  factory SubmitEnvelopesRequest({
    $core.Iterable<KeyEnvelope>? envelopes,
  }) {
    final result = SubmitEnvelopesRequest._();
    if (envelopes != null) result.envelopes.addAll(envelopes);
    return result;
  }

  SubmitEnvelopesRequest._();

  factory SubmitEnvelopesRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SubmitEnvelopesRequest()..mergeFromBuffer(data, registry);
  factory SubmitEnvelopesRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SubmitEnvelopesRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SubmitEnvelopesRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: SubmitEnvelopesRequest.$_createMessage)
    ..pPM<KeyEnvelope>(1, _omitFieldNames ? '' : 'envelopes',
        subBuilder: KeyEnvelope.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SubmitEnvelopesRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SubmitEnvelopesRequest copyWith(
          void Function(SubmitEnvelopesRequest) updates) =>
      super.copyWith((message) => updates(message as SubmitEnvelopesRequest))
          as SubmitEnvelopesRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use SubmitEnvelopesRequest() / SubmitEnvelopesRequest.new instead')
  static SubmitEnvelopesRequest create() => SubmitEnvelopesRequest._();
  static $pb.GeneratedMessage $_createMessage() => SubmitEnvelopesRequest._();
  @$core.override
  SubmitEnvelopesRequest createEmptyInstance() => SubmitEnvelopesRequest._();
  @$core.pragma('dart2js:noInline')
  static SubmitEnvelopesRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SubmitEnvelopesRequest>(
          SubmitEnvelopesRequest.$_createMessage);
  static SubmitEnvelopesRequest? _defaultInstance;

  /// Envelopes to store. Every envelope must have sender_device_id == caller,
  /// an existing epoch, a non-revoked recipient in the namespace, a 32-byte
  /// hkdf_salt, 12-byte nonce and 48-byte ciphertext; otherwise the whole
  /// request fails with INVALID_ARGUMENT / ERROR_REASON_INVALID_ENVELOPE (or
  /// NOT_FOUND / ERROR_REASON_DEVICE_NOT_FOUND for an unknown recipient).
  @$pb.TagNumber(1)
  $pb.PbList<KeyEnvelope> get envelopes => $_getList(0);
}

/// Response for KeyService.SubmitEnvelopes.
class SubmitEnvelopesResponse extends $pb.GeneratedMessage {
  factory SubmitEnvelopesResponse({
    $core.int? stored,
  }) {
    final result = SubmitEnvelopesResponse._();
    if (stored != null) result.stored = stored;
    return result;
  }

  SubmitEnvelopesResponse._();

  factory SubmitEnvelopesResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SubmitEnvelopesResponse()..mergeFromBuffer(data, registry);
  factory SubmitEnvelopesResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SubmitEnvelopesResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SubmitEnvelopesResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: SubmitEnvelopesResponse.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'stored', fieldType: $pb.PbFieldType.OU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SubmitEnvelopesResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SubmitEnvelopesResponse copyWith(
          void Function(SubmitEnvelopesResponse) updates) =>
      super.copyWith((message) => updates(message as SubmitEnvelopesResponse))
          as SubmitEnvelopesResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use SubmitEnvelopesResponse() / SubmitEnvelopesResponse.new instead')
  static SubmitEnvelopesResponse create() => SubmitEnvelopesResponse._();
  static $pb.GeneratedMessage $_createMessage() => SubmitEnvelopesResponse._();
  @$core.override
  SubmitEnvelopesResponse createEmptyInstance() => SubmitEnvelopesResponse._();
  @$core.pragma('dart2js:noInline')
  static SubmitEnvelopesResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SubmitEnvelopesResponse>(
          SubmitEnvelopesResponse.$_createMessage);
  static SubmitEnvelopesResponse? _defaultInstance;

  /// Number of envelopes newly stored. The server keeps at most one envelope
  /// per (epoch, sender, recipient); a resubmission replaces the old one.
  @$pb.TagNumber(1)
  $core.int get stored => $_getIZ(0);
  @$pb.TagNumber(1)
  set stored($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasStored() => $_has(0);
  @$pb.TagNumber(1)
  void clearStored() => $_clearField(1);
}

/// Request for KeyService.GetEnvelopes.
class GetEnvelopesRequest extends $pb.GeneratedMessage {
  factory GetEnvelopesRequest({
    $core.int? minEpoch,
  }) {
    final result = GetEnvelopesRequest._();
    if (minEpoch != null) result.minEpoch = minEpoch;
    return result;
  }

  GetEnvelopesRequest._();

  factory GetEnvelopesRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetEnvelopesRequest()..mergeFromBuffer(data, registry);
  factory GetEnvelopesRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetEnvelopesRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'GetEnvelopesRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: GetEnvelopesRequest.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'minEpoch', fieldType: $pb.PbFieldType.OU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetEnvelopesRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetEnvelopesRequest copyWith(void Function(GetEnvelopesRequest) updates) =>
      super.copyWith((message) => updates(message as GetEnvelopesRequest))
          as GetEnvelopesRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core
      .Deprecated('Use GetEnvelopesRequest() / GetEnvelopesRequest.new instead')
  static GetEnvelopesRequest create() => GetEnvelopesRequest._();
  static $pb.GeneratedMessage $_createMessage() => GetEnvelopesRequest._();
  @$core.override
  GetEnvelopesRequest createEmptyInstance() => GetEnvelopesRequest._();
  @$core.pragma('dart2js:noInline')
  static GetEnvelopesRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<GetEnvelopesRequest>(
          GetEnvelopesRequest.$_createMessage);
  static GetEnvelopesRequest? _defaultInstance;

  /// Only return envelopes with epoch >= min_epoch (0 = all).
  @$pb.TagNumber(1)
  $core.int get minEpoch => $_getIZ(0);
  @$pb.TagNumber(1)
  set minEpoch($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasMinEpoch() => $_has(0);
  @$pb.TagNumber(1)
  void clearMinEpoch() => $_clearField(1);
}

/// Response for KeyService.GetEnvelopes.
class GetEnvelopesResponse extends $pb.GeneratedMessage {
  factory GetEnvelopesResponse({
    $core.Iterable<KeyEnvelope>? envelopes,
  }) {
    final result = GetEnvelopesResponse._();
    if (envelopes != null) result.envelopes.addAll(envelopes);
    return result;
  }

  GetEnvelopesResponse._();

  factory GetEnvelopesResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetEnvelopesResponse()..mergeFromBuffer(data, registry);
  factory GetEnvelopesResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetEnvelopesResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'GetEnvelopesResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: GetEnvelopesResponse.$_createMessage)
    ..pPM<KeyEnvelope>(1, _omitFieldNames ? '' : 'envelopes',
        subBuilder: KeyEnvelope.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetEnvelopesResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetEnvelopesResponse copyWith(void Function(GetEnvelopesResponse) updates) =>
      super.copyWith((message) => updates(message as GetEnvelopesResponse))
          as GetEnvelopesResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use GetEnvelopesResponse() / GetEnvelopesResponse.new instead')
  static GetEnvelopesResponse create() => GetEnvelopesResponse._();
  static $pb.GeneratedMessage $_createMessage() => GetEnvelopesResponse._();
  @$core.override
  GetEnvelopesResponse createEmptyInstance() => GetEnvelopesResponse._();
  @$core.pragma('dart2js:noInline')
  static GetEnvelopesResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<GetEnvelopesResponse>(
          GetEnvelopesResponse.$_createMessage);
  static GetEnvelopesResponse? _defaultInstance;

  /// Envelopes addressed to the caller, ordered by epoch descending, then by
  /// created_at descending. There may be several per epoch (from different
  /// senders); the client uses the first one that verifies and decrypts.
  @$pb.TagNumber(1)
  $pb.PbList<KeyEnvelope> get envelopes => $_getList(0);
}

/// Request for KeyService.RequestKey.
class RequestKeyRequest extends $pb.GeneratedMessage {
  factory RequestKeyRequest({
    $core.int? epoch,
  }) {
    final result = RequestKeyRequest._();
    if (epoch != null) result.epoch = epoch;
    return result;
  }

  RequestKeyRequest._();

  factory RequestKeyRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RequestKeyRequest()..mergeFromBuffer(data, registry);
  factory RequestKeyRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RequestKeyRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'RequestKeyRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: RequestKeyRequest.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'epoch', fieldType: $pb.PbFieldType.OU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RequestKeyRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RequestKeyRequest copyWith(void Function(RequestKeyRequest) updates) =>
      super.copyWith((message) => updates(message as RequestKeyRequest))
          as RequestKeyRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use RequestKeyRequest() / RequestKeyRequest.new instead')
  static RequestKeyRequest create() => RequestKeyRequest._();
  static $pb.GeneratedMessage $_createMessage() => RequestKeyRequest._();
  @$core.override
  RequestKeyRequest createEmptyInstance() => RequestKeyRequest._();
  @$core.pragma('dart2js:noInline')
  static RequestKeyRequest getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<RequestKeyRequest>(
          RequestKeyRequest.$_createMessage);
  static RequestKeyRequest? _defaultInstance;

  /// Epoch the caller needs; 0 = current epoch.
  @$pb.TagNumber(1)
  $core.int get epoch => $_getIZ(0);
  @$pb.TagNumber(1)
  set epoch($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasEpoch() => $_has(0);
  @$pb.TagNumber(1)
  void clearEpoch() => $_clearField(1);
}

/// Response for KeyService.RequestKey.
class RequestKeyResponse extends $pb.GeneratedMessage {
  factory RequestKeyResponse({
    $core.int? onlineDevices,
  }) {
    final result = RequestKeyResponse._();
    if (onlineDevices != null) result.onlineDevices = onlineDevices;
    return result;
  }

  RequestKeyResponse._();

  factory RequestKeyResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RequestKeyResponse()..mergeFromBuffer(data, registry);
  factory RequestKeyResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RequestKeyResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'RequestKeyResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: RequestKeyResponse.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'onlineDevices',
        fieldType: $pb.PbFieldType.OU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RequestKeyResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RequestKeyResponse copyWith(void Function(RequestKeyResponse) updates) =>
      super.copyWith((message) => updates(message as RequestKeyResponse))
          as RequestKeyResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use RequestKeyResponse() / RequestKeyResponse.new instead')
  static RequestKeyResponse create() => RequestKeyResponse._();
  static $pb.GeneratedMessage $_createMessage() => RequestKeyResponse._();
  @$core.override
  RequestKeyResponse createEmptyInstance() => RequestKeyResponse._();
  @$core.pragma('dart2js:noInline')
  static RequestKeyResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<RequestKeyResponse>(
          RequestKeyResponse.$_createMessage);
  static RequestKeyResponse? _defaultInstance;

  /// Number of devices that were online when KeyRequested was broadcast
  /// (0 -> show "waiting for key" until someone comes online).
  @$pb.TagNumber(1)
  $core.int get onlineDevices => $_getIZ(0);
  @$pb.TagNumber(1)
  set onlineDevices($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasOnlineDevices() => $_has(0);
  @$pb.TagNumber(1)
  void clearOnlineDevices() => $_clearField(1);
}

/// Request for KeyService.RevokeDevice.
class RevokeDeviceRequest extends $pb.GeneratedMessage {
  factory RevokeDeviceRequest({
    $core.String? deviceId,
  }) {
    final result = RevokeDeviceRequest._();
    if (deviceId != null) result.deviceId = deviceId;
    return result;
  }

  RevokeDeviceRequest._();

  factory RevokeDeviceRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RevokeDeviceRequest()..mergeFromBuffer(data, registry);
  factory RevokeDeviceRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RevokeDeviceRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'RevokeDeviceRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: RevokeDeviceRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'deviceId')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RevokeDeviceRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RevokeDeviceRequest copyWith(void Function(RevokeDeviceRequest) updates) =>
      super.copyWith((message) => updates(message as RevokeDeviceRequest))
          as RevokeDeviceRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core
      .Deprecated('Use RevokeDeviceRequest() / RevokeDeviceRequest.new instead')
  static RevokeDeviceRequest create() => RevokeDeviceRequest._();
  static $pb.GeneratedMessage $_createMessage() => RevokeDeviceRequest._();
  @$core.override
  RevokeDeviceRequest createEmptyInstance() => RevokeDeviceRequest._();
  @$core.pragma('dart2js:noInline')
  static RevokeDeviceRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<RevokeDeviceRequest>(
          RevokeDeviceRequest.$_createMessage);
  static RevokeDeviceRequest? _defaultInstance;

  /// Device to revoke. Must be another device of the caller's namespace:
  /// the caller itself -> INVALID_ARGUMENT / ERROR_REASON_CANNOT_REVOKE_SELF
  /// (use AuthService.Logout with revoke_device = true); unknown ->
  /// NOT_FOUND / ERROR_REASON_DEVICE_NOT_FOUND. Revoking an already revoked
  /// device succeeds (idempotent).
  @$pb.TagNumber(1)
  $core.String get deviceId => $_getSZ(0);
  @$pb.TagNumber(1)
  set deviceId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasDeviceId() => $_has(0);
  @$pb.TagNumber(1)
  void clearDeviceId() => $_clearField(1);
}

/// Response for KeyService.RevokeDevice.
class RevokeDeviceResponse extends $pb.GeneratedMessage {
  factory RevokeDeviceResponse({
    $core.bool? rotationRequired,
  }) {
    final result = RevokeDeviceResponse._();
    if (rotationRequired != null) result.rotationRequired = rotationRequired;
    return result;
  }

  RevokeDeviceResponse._();

  factory RevokeDeviceResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RevokeDeviceResponse()..mergeFromBuffer(data, registry);
  factory RevokeDeviceResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RevokeDeviceResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'RevokeDeviceResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: RevokeDeviceResponse.$_createMessage)
    ..aOB(1, _omitFieldNames ? '' : 'rotationRequired')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RevokeDeviceResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RevokeDeviceResponse copyWith(void Function(RevokeDeviceResponse) updates) =>
      super.copyWith((message) => updates(message as RevokeDeviceResponse))
          as RevokeDeviceResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use RevokeDeviceResponse() / RevokeDeviceResponse.new instead')
  static RevokeDeviceResponse create() => RevokeDeviceResponse._();
  static $pb.GeneratedMessage $_createMessage() => RevokeDeviceResponse._();
  @$core.override
  RevokeDeviceResponse createEmptyInstance() => RevokeDeviceResponse._();
  @$core.pragma('dart2js:noInline')
  static RevokeDeviceResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<RevokeDeviceResponse>(
          RevokeDeviceResponse.$_createMessage);
  static RevokeDeviceResponse? _defaultInstance;

  /// Always true after a successful revoke: the caller SHOULD now rotate
  /// (CreateEpoch(current_epoch + 1, EPOCH_REASON_DEVICE_REVOKED)).
  @$pb.TagNumber(1)
  $core.bool get rotationRequired => $_getBF(0);
  @$pb.TagNumber(1)
  set rotationRequired($core.bool value) => $_setBool(0, value);
  @$pb.TagNumber(1)
  $core.bool hasRotationRequired() => $_has(0);
  @$pb.TagNumber(1)
  void clearRotationRequired() => $_clearField(1);
}

/// Request for KeyService.RenameDevice.
class RenameDeviceRequest extends $pb.GeneratedMessage {
  factory RenameDeviceRequest({
    $core.String? deviceId,
    $core.String? displayName,
  }) {
    final result = RenameDeviceRequest._();
    if (deviceId != null) result.deviceId = deviceId;
    if (displayName != null) result.displayName = displayName;
    return result;
  }

  RenameDeviceRequest._();

  factory RenameDeviceRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RenameDeviceRequest()..mergeFromBuffer(data, registry);
  factory RenameDeviceRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RenameDeviceRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'RenameDeviceRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: RenameDeviceRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'deviceId')
    ..aOS(2, _omitFieldNames ? '' : 'displayName')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RenameDeviceRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RenameDeviceRequest copyWith(void Function(RenameDeviceRequest) updates) =>
      super.copyWith((message) => updates(message as RenameDeviceRequest))
          as RenameDeviceRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core
      .Deprecated('Use RenameDeviceRequest() / RenameDeviceRequest.new instead')
  static RenameDeviceRequest create() => RenameDeviceRequest._();
  static $pb.GeneratedMessage $_createMessage() => RenameDeviceRequest._();
  @$core.override
  RenameDeviceRequest createEmptyInstance() => RenameDeviceRequest._();
  @$core.pragma('dart2js:noInline')
  static RenameDeviceRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<RenameDeviceRequest>(
          RenameDeviceRequest.$_createMessage);
  static RenameDeviceRequest? _defaultInstance;

  /// Device to rename (any non-revoked device of the namespace).
  @$pb.TagNumber(1)
  $core.String get deviceId => $_getSZ(0);
  @$pb.TagNumber(1)
  set deviceId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasDeviceId() => $_has(0);
  @$pb.TagNumber(1)
  void clearDeviceId() => $_clearField(1);

  /// New display name (see naming rules in common.proto); invalid ->
  /// INVALID_ARGUMENT / ERROR_REASON_INVALID_DISPLAY_NAME.
  @$pb.TagNumber(2)
  $core.String get displayName => $_getSZ(1);
  @$pb.TagNumber(2)
  set displayName($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasDisplayName() => $_has(1);
  @$pb.TagNumber(2)
  void clearDisplayName() => $_clearField(2);
}

/// Response for KeyService.RenameDevice.
class RenameDeviceResponse extends $pb.GeneratedMessage {
  factory RenameDeviceResponse({
    $2.DeviceInfo? device,
  }) {
    final result = RenameDeviceResponse._();
    if (device != null) result.device = device;
    return result;
  }

  RenameDeviceResponse._();

  factory RenameDeviceResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RenameDeviceResponse()..mergeFromBuffer(data, registry);
  factory RenameDeviceResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RenameDeviceResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'RenameDeviceResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: RenameDeviceResponse.$_createMessage)
    ..aOM<$2.DeviceInfo>(1, _omitFieldNames ? '' : 'device',
        subBuilder: $2.DeviceInfo.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RenameDeviceResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RenameDeviceResponse copyWith(void Function(RenameDeviceResponse) updates) =>
      super.copyWith((message) => updates(message as RenameDeviceResponse))
          as RenameDeviceResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use RenameDeviceResponse() / RenameDeviceResponse.new instead')
  static RenameDeviceResponse create() => RenameDeviceResponse._();
  static $pb.GeneratedMessage $_createMessage() => RenameDeviceResponse._();
  @$core.override
  RenameDeviceResponse createEmptyInstance() => RenameDeviceResponse._();
  @$core.pragma('dart2js:noInline')
  static RenameDeviceResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<RenameDeviceResponse>(
          RenameDeviceResponse.$_createMessage);
  static RenameDeviceResponse? _defaultInstance;

  /// Updated device info. A DeviceUpdated event is broadcast as well.
  @$pb.TagNumber(1)
  $2.DeviceInfo get device => $_getN(0);
  @$pb.TagNumber(1)
  set device($2.DeviceInfo value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasDevice() => $_has(0);
  @$pb.TagNumber(1)
  void clearDevice() => $_clearField(1);
  @$pb.TagNumber(1)
  $2.DeviceInfo ensureDevice() => $_ensure(0);
}

/// (v1.2) Request for KeyService.RegisterSigningKey.
class RegisterSigningKeyRequest extends $pb.GeneratedMessage {
  factory RegisterSigningKeyRequest({
    $core.List<$core.int>? signingPublicKey,
    $core.List<$core.int>? signingKeyProof,
  }) {
    final result = RegisterSigningKeyRequest._();
    if (signingPublicKey != null) result.signingPublicKey = signingPublicKey;
    if (signingKeyProof != null) result.signingKeyProof = signingKeyProof;
    return result;
  }

  RegisterSigningKeyRequest._();

  factory RegisterSigningKeyRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RegisterSigningKeyRequest()..mergeFromBuffer(data, registry);
  factory RegisterSigningKeyRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RegisterSigningKeyRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'RegisterSigningKeyRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: RegisterSigningKeyRequest.$_createMessage)
    ..a<$core.List<$core.int>>(
        1, _omitFieldNames ? '' : 'signingPublicKey', $pb.PbFieldType.OY)
    ..a<$core.List<$core.int>>(
        2, _omitFieldNames ? '' : 'signingKeyProof', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RegisterSigningKeyRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RegisterSigningKeyRequest copyWith(
          void Function(RegisterSigningKeyRequest) updates) =>
      super.copyWith((message) => updates(message as RegisterSigningKeyRequest))
          as RegisterSigningKeyRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use RegisterSigningKeyRequest() / RegisterSigningKeyRequest.new instead')
  static RegisterSigningKeyRequest create() => RegisterSigningKeyRequest._();
  static $pb.GeneratedMessage $_createMessage() =>
      RegisterSigningKeyRequest._();
  @$core.override
  RegisterSigningKeyRequest createEmptyInstance() =>
      RegisterSigningKeyRequest._();
  @$core.pragma('dart2js:noInline')
  static RegisterSigningKeyRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<RegisterSigningKeyRequest>(
          RegisterSigningKeyRequest.$_createMessage);
  static RegisterSigningKeyRequest? _defaultInstance;

  /// Raw 32-byte Ed25519 public key.
  @$pb.TagNumber(1)
  $core.List<$core.int> get signingPublicKey => $_getN(0);
  @$pb.TagNumber(1)
  set signingPublicKey($core.List<$core.int> value) => $_setBytes(0, value);
  @$pb.TagNumber(1)
  $core.bool hasSigningPublicKey() => $_has(0);
  @$pb.TagNumber(1)
  void clearSigningPublicKey() => $_clearField(1);

  /// 32-byte signing_key_proof (spec/crypto.md §15.1).
  @$pb.TagNumber(2)
  $core.List<$core.int> get signingKeyProof => $_getN(1);
  @$pb.TagNumber(2)
  set signingKeyProof($core.List<$core.int> value) => $_setBytes(1, value);
  @$pb.TagNumber(2)
  $core.bool hasSigningKeyProof() => $_has(1);
  @$pb.TagNumber(2)
  void clearSigningKeyProof() => $_clearField(2);
}

/// (v1.2) Response for KeyService.RegisterSigningKey.
class RegisterSigningKeyResponse extends $pb.GeneratedMessage {
  factory RegisterSigningKeyResponse({
    $2.DeviceInfo? device,
  }) {
    final result = RegisterSigningKeyResponse._();
    if (device != null) result.device = device;
    return result;
  }

  RegisterSigningKeyResponse._();

  factory RegisterSigningKeyResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RegisterSigningKeyResponse()..mergeFromBuffer(data, registry);
  factory RegisterSigningKeyResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RegisterSigningKeyResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'RegisterSigningKeyResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: RegisterSigningKeyResponse.$_createMessage)
    ..aOM<$2.DeviceInfo>(1, _omitFieldNames ? '' : 'device',
        subBuilder: $2.DeviceInfo.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RegisterSigningKeyResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RegisterSigningKeyResponse copyWith(
          void Function(RegisterSigningKeyResponse) updates) =>
      super.copyWith(
              (message) => updates(message as RegisterSigningKeyResponse))
          as RegisterSigningKeyResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use RegisterSigningKeyResponse() / RegisterSigningKeyResponse.new instead')
  static RegisterSigningKeyResponse create() => RegisterSigningKeyResponse._();
  static $pb.GeneratedMessage $_createMessage() =>
      RegisterSigningKeyResponse._();
  @$core.override
  RegisterSigningKeyResponse createEmptyInstance() =>
      RegisterSigningKeyResponse._();
  @$core.pragma('dart2js:noInline')
  static RegisterSigningKeyResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<RegisterSigningKeyResponse>(
          RegisterSigningKeyResponse.$_createMessage);
  static RegisterSigningKeyResponse? _defaultInstance;

  /// The caller's updated device info.
  @$pb.TagNumber(1)
  $2.DeviceInfo get device => $_getN(0);
  @$pb.TagNumber(1)
  set device($2.DeviceInfo value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasDevice() => $_has(0);
  @$pb.TagNumber(1)
  void clearDevice() => $_clearField(1);
  @$pb.TagNumber(1)
  $2.DeviceInfo ensureDevice() => $_ensure(0);
}

/// (v1.2) Request for KeyService.ListEpochs.
class ListEpochsRequest extends $pb.GeneratedMessage {
  factory ListEpochsRequest() => ListEpochsRequest._();

  ListEpochsRequest._();

  factory ListEpochsRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListEpochsRequest()..mergeFromBuffer(data, registry);
  factory ListEpochsRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListEpochsRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ListEpochsRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: ListEpochsRequest.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListEpochsRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListEpochsRequest copyWith(void Function(ListEpochsRequest) updates) =>
      super.copyWith((message) => updates(message as ListEpochsRequest))
          as ListEpochsRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ListEpochsRequest() / ListEpochsRequest.new instead')
  static ListEpochsRequest create() => ListEpochsRequest._();
  static $pb.GeneratedMessage $_createMessage() => ListEpochsRequest._();
  @$core.override
  ListEpochsRequest createEmptyInstance() => ListEpochsRequest._();
  @$core.pragma('dart2js:noInline')
  static ListEpochsRequest getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<ListEpochsRequest>(
          ListEpochsRequest.$_createMessage);
  static ListEpochsRequest? _defaultInstance;
}

/// (v1.2) Response for KeyService.ListEpochs.
class ListEpochsResponse extends $pb.GeneratedMessage {
  factory ListEpochsResponse({
    $core.Iterable<EpochInfo>? epochs,
    $core.int? currentEpoch,
    $core.int? minLiveEpoch,
  }) {
    final result = ListEpochsResponse._();
    if (epochs != null) result.epochs.addAll(epochs);
    if (currentEpoch != null) result.currentEpoch = currentEpoch;
    if (minLiveEpoch != null) result.minLiveEpoch = minLiveEpoch;
    return result;
  }

  ListEpochsResponse._();

  factory ListEpochsResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListEpochsResponse()..mergeFromBuffer(data, registry);
  factory ListEpochsResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListEpochsResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ListEpochsResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: ListEpochsResponse.$_createMessage)
    ..pPM<EpochInfo>(1, _omitFieldNames ? '' : 'epochs',
        subBuilder: EpochInfo.$_createMessage)
    ..aI(2, _omitFieldNames ? '' : 'currentEpoch',
        fieldType: $pb.PbFieldType.OU3)
    ..aI(3, _omitFieldNames ? '' : 'minLiveEpoch',
        fieldType: $pb.PbFieldType.OU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListEpochsResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListEpochsResponse copyWith(void Function(ListEpochsResponse) updates) =>
      super.copyWith((message) => updates(message as ListEpochsResponse))
          as ListEpochsResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ListEpochsResponse() / ListEpochsResponse.new instead')
  static ListEpochsResponse create() => ListEpochsResponse._();
  static $pb.GeneratedMessage $_createMessage() => ListEpochsResponse._();
  @$core.override
  ListEpochsResponse createEmptyInstance() => ListEpochsResponse._();
  @$core.pragma('dart2js:noInline')
  static ListEpochsResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<ListEpochsResponse>(
          ListEpochsResponse.$_createMessage);
  static ListEpochsResponse? _defaultInstance;

  /// Every epoch of the namespace, ascending by epoch.
  @$pb.TagNumber(1)
  $pb.PbList<EpochInfo> get epochs => $_getList(0);

  /// Current key epoch; 0 = none.
  @$pb.TagNumber(2)
  $core.int get currentEpoch => $_getIZ(1);
  @$pb.TagNumber(2)
  set currentEpoch($core.int value) => $_setUnsignedInt32(1, value);
  @$pb.TagNumber(2)
  $core.bool hasCurrentEpoch() => $_has(1);
  @$pb.TagNumber(2)
  void clearCurrentEpoch() => $_clearField(2);

  /// Oldest epoch still referenced by a live clip or file (current_epoch if
  /// none). Envelopes of older epochs are garbage-collected by the server;
  /// clients MAY delete those keys.
  @$pb.TagNumber(3)
  $core.int get minLiveEpoch => $_getIZ(2);
  @$pb.TagNumber(3)
  set minLiveEpoch($core.int value) => $_setUnsignedInt32(2, value);
  @$pb.TagNumber(3)
  $core.bool hasMinLiveEpoch() => $_has(2);
  @$pb.TagNumber(3)
  void clearMinLiveEpoch() => $_clearField(3);
}

const $core.bool _omitFieldNames =
    $core.bool.fromEnvironment('protobuf.omit_field_names');
const $core.bool _omitMessageNames =
    $core.bool.fromEnvironment('protobuf.omit_message_names');
