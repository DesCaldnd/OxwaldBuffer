// This is a generated file - do not edit.
//
// Generated from buffer/v1/common.proto.

// @dart = 3.3

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names
// ignore_for_file: curly_braces_in_flow_control_structures
// ignore_for_file: deprecated_member_use_from_same_package, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_relative_imports

import 'dart:core' as $core;

import 'package:fixnum/fixnum.dart' as $fixnum;
import 'package:protobuf/protobuf.dart' as $pb;
import 'package:protobuf/well_known_types/google/protobuf/timestamp.pb.dart'
    as $0;

import 'common.pbenum.dart';

export 'package:protobuf/protobuf.dart' show GeneratedMessageGenericExtensions;

export 'common.pbenum.dart';

/// Argon2id cost parameters used to stretch the namespace password
/// (spec/crypto.md §3). Protocol v1 requires parallelism == 1.
class Argon2Params extends $pb.GeneratedMessage {
  factory Argon2Params({
    $core.int? memoryKib,
    $core.int? iterations,
    $core.int? parallelism,
  }) {
    final result = Argon2Params._();
    if (memoryKib != null) result.memoryKib = memoryKib;
    if (iterations != null) result.iterations = iterations;
    if (parallelism != null) result.parallelism = parallelism;
    return result;
  }

  Argon2Params._();

  factory Argon2Params.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Argon2Params()..mergeFromBuffer(data, registry);
  factory Argon2Params.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Argon2Params()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Argon2Params',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: Argon2Params.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'memoryKib', fieldType: $pb.PbFieldType.OU3)
    ..aI(2, _omitFieldNames ? '' : 'iterations', fieldType: $pb.PbFieldType.OU3)
    ..aI(3, _omitFieldNames ? '' : 'parallelism',
        fieldType: $pb.PbFieldType.OU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Argon2Params clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Argon2Params copyWith(void Function(Argon2Params) updates) =>
      super.copyWith((message) => updates(message as Argon2Params))
          as Argon2Params;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Argon2Params() / Argon2Params.new instead')
  static Argon2Params create() => Argon2Params._();
  static $pb.GeneratedMessage $_createMessage() => Argon2Params._();
  @$core.override
  Argon2Params createEmptyInstance() => Argon2Params._();
  @$core.pragma('dart2js:noInline')
  static Argon2Params getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<Argon2Params>(
          Argon2Params.$_createMessage);
  static Argon2Params? _defaultInstance;

  /// Memory cost in KiB (Argon2 "m"). Default 65536 (64 MiB).
  @$pb.TagNumber(1)
  $core.int get memoryKib => $_getIZ(0);
  @$pb.TagNumber(1)
  set memoryKib($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasMemoryKib() => $_has(0);
  @$pb.TagNumber(1)
  void clearMemoryKib() => $_clearField(1);

  /// Number of passes (Argon2 "t"). Default 3.
  @$pb.TagNumber(2)
  $core.int get iterations => $_getIZ(1);
  @$pb.TagNumber(2)
  set iterations($core.int value) => $_setUnsignedInt32(1, value);
  @$pb.TagNumber(2)
  $core.bool hasIterations() => $_has(1);
  @$pb.TagNumber(2)
  void clearIterations() => $_clearField(2);

  /// Degree of parallelism (Argon2 "p"). MUST be 1 in protocol v1.
  @$pb.TagNumber(3)
  $core.int get parallelism => $_getIZ(2);
  @$pb.TagNumber(3)
  set parallelism($core.int value) => $_setUnsignedInt32(2, value);
  @$pb.TagNumber(3)
  $core.bool hasParallelism() => $_has(2);
  @$pb.TagNumber(3)
  void clearParallelism() => $_clearField(3);
}

/// Public information about a device registered in a namespace.
/// Returned by Login, ListDevices and carried by device-related events.
class DeviceInfo extends $pb.GeneratedMessage {
  factory DeviceInfo({
    $core.String? deviceId,
    $core.String? displayName,
    Platform? platform,
    $core.List<$core.int>? publicKey,
    $core.List<$core.int>? deviceProof,
    $0.Timestamp? registeredAt,
    $0.Timestamp? lastSeenAt,
    $core.bool? online,
    $core.int? keyEpoch,
    $core.bool? needsRelogin,
    $core.bool? revoked,
    $core.String? clientVersion,
    $core.List<$core.int>? signingPublicKey,
    $core.List<$core.int>? signingKeyProof,
  }) {
    final result = DeviceInfo._();
    if (deviceId != null) result.deviceId = deviceId;
    if (displayName != null) result.displayName = displayName;
    if (platform != null) result.platform = platform;
    if (publicKey != null) result.publicKey = publicKey;
    if (deviceProof != null) result.deviceProof = deviceProof;
    if (registeredAt != null) result.registeredAt = registeredAt;
    if (lastSeenAt != null) result.lastSeenAt = lastSeenAt;
    if (online != null) result.online = online;
    if (keyEpoch != null) result.keyEpoch = keyEpoch;
    if (needsRelogin != null) result.needsRelogin = needsRelogin;
    if (revoked != null) result.revoked = revoked;
    if (clientVersion != null) result.clientVersion = clientVersion;
    if (signingPublicKey != null) result.signingPublicKey = signingPublicKey;
    if (signingKeyProof != null) result.signingKeyProof = signingKeyProof;
    return result;
  }

  DeviceInfo._();

  factory DeviceInfo.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      DeviceInfo()..mergeFromBuffer(data, registry);
  factory DeviceInfo.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      DeviceInfo()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'DeviceInfo',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: DeviceInfo.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'deviceId')
    ..aOS(2, _omitFieldNames ? '' : 'displayName')
    ..aE<Platform>(3, _omitFieldNames ? '' : 'platform',
        enumValues: Platform.values)
    ..a<$core.List<$core.int>>(
        4, _omitFieldNames ? '' : 'publicKey', $pb.PbFieldType.OY)
    ..a<$core.List<$core.int>>(
        5, _omitFieldNames ? '' : 'deviceProof', $pb.PbFieldType.OY)
    ..aOM<$0.Timestamp>(6, _omitFieldNames ? '' : 'registeredAt',
        subBuilder: $0.Timestamp.$_createMessage)
    ..aOM<$0.Timestamp>(7, _omitFieldNames ? '' : 'lastSeenAt',
        subBuilder: $0.Timestamp.$_createMessage)
    ..aOB(8, _omitFieldNames ? '' : 'online')
    ..aI(9, _omitFieldNames ? '' : 'keyEpoch', fieldType: $pb.PbFieldType.OU3)
    ..aOB(10, _omitFieldNames ? '' : 'needsRelogin')
    ..aOB(11, _omitFieldNames ? '' : 'revoked')
    ..aOS(12, _omitFieldNames ? '' : 'clientVersion')
    ..a<$core.List<$core.int>>(
        13, _omitFieldNames ? '' : 'signingPublicKey', $pb.PbFieldType.OY)
    ..a<$core.List<$core.int>>(
        14, _omitFieldNames ? '' : 'signingKeyProof', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  DeviceInfo clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  DeviceInfo copyWith(void Function(DeviceInfo) updates) =>
      super.copyWith((message) => updates(message as DeviceInfo)) as DeviceInfo;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use DeviceInfo() / DeviceInfo.new instead')
  static DeviceInfo create() => DeviceInfo._();
  static $pb.GeneratedMessage $_createMessage() => DeviceInfo._();
  @$core.override
  DeviceInfo createEmptyInstance() => DeviceInfo._();
  @$core.pragma('dart2js:noInline')
  static DeviceInfo getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<DeviceInfo>(DeviceInfo.$_createMessage);
  static DeviceInfo? _defaultInstance;

  /// UUIDv7 of the device (client-generated, see LoginRequest.device_id).
  @$pb.TagNumber(1)
  $core.String get deviceId => $_getSZ(0);
  @$pb.TagNumber(1)
  set deviceId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasDeviceId() => $_has(0);
  @$pb.TagNumber(1)
  void clearDeviceId() => $_clearField(1);

  /// Human-readable device name ("MacBook Pro Ивана"). Changeable via
  /// KeyService.RenameDevice or on re-login.
  @$pb.TagNumber(2)
  $core.String get displayName => $_getSZ(1);
  @$pb.TagNumber(2)
  set displayName($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasDisplayName() => $_has(1);
  @$pb.TagNumber(2)
  void clearDisplayName() => $_clearField(2);

  /// Platform reported by the device at login.
  @$pb.TagNumber(3)
  Platform get platform => $_getN(2);
  @$pb.TagNumber(3)
  set platform(Platform value) => $_setField(3, value);
  @$pb.TagNumber(3)
  $core.bool hasPlatform() => $_has(2);
  @$pb.TagNumber(3)
  void clearPlatform() => $_clearField(3);

  /// Raw 32-byte X25519 public key of the device (spec/crypto.md §6).
  @$pb.TagNumber(4)
  $core.List<$core.int> get publicKey => $_getN(3);
  @$pb.TagNumber(4)
  set publicKey($core.List<$core.int> value) => $_setBytes(3, value);
  @$pb.TagNumber(4)
  $core.bool hasPublicKey() => $_has(3);
  @$pb.TagNumber(4)
  void clearPublicKey() => $_clearField(4);

  /// 32-byte HMAC-SHA-256 device proof (spec/crypto.md §5). The server cannot
  /// verify it; every other member MUST verify it with its proof_key before
  /// trusting public_key (sending it an envelope or accepting its envelope).
  @$pb.TagNumber(5)
  $core.List<$core.int> get deviceProof => $_getN(4);
  @$pb.TagNumber(5)
  set deviceProof($core.List<$core.int> value) => $_setBytes(4, value);
  @$pb.TagNumber(5)
  $core.bool hasDeviceProof() => $_has(4);
  @$pb.TagNumber(5)
  void clearDeviceProof() => $_clearField(5);

  /// When the device first registered in this namespace.
  @$pb.TagNumber(6)
  $0.Timestamp get registeredAt => $_getN(5);
  @$pb.TagNumber(6)
  set registeredAt($0.Timestamp value) => $_setField(6, value);
  @$pb.TagNumber(6)
  $core.bool hasRegisteredAt() => $_has(5);
  @$pb.TagNumber(6)
  void clearRegisteredAt() => $_clearField(6);
  @$pb.TagNumber(6)
  $0.Timestamp ensureRegisteredAt() => $_ensure(5);

  /// Last time the device was seen by the server (any authenticated RPC or an
  /// open Subscribe stream). Equals "now" while online.
  @$pb.TagNumber(7)
  $0.Timestamp get lastSeenAt => $_getN(6);
  @$pb.TagNumber(7)
  set lastSeenAt($0.Timestamp value) => $_setField(7, value);
  @$pb.TagNumber(7)
  $core.bool hasLastSeenAt() => $_has(6);
  @$pb.TagNumber(7)
  void clearLastSeenAt() => $_clearField(7);
  @$pb.TagNumber(7)
  $0.Timestamp ensureLastSeenAt() => $_ensure(6);

  /// True while the device has at least one open EventService.Subscribe stream.
  @$pb.TagNumber(8)
  $core.bool get online => $_getBF(7);
  @$pb.TagNumber(8)
  set online($core.bool value) => $_setBool(7, value);
  @$pb.TagNumber(8)
  $core.bool hasOnline() => $_has(7);
  @$pb.TagNumber(8)
  void clearOnline() => $_clearField(8);

  /// Highest key epoch the device has K_ns for, as far as the server knows:
  /// the epoch it created itself, or the highest epoch for which an envelope
  /// addressed to it exists. 0 = none. A device with
  /// key_epoch < current_epoch (and needs_relogin == false) is waiting for a
  /// key and SHOULD be served by any online member (CONTRACT.md "Key flow").
  @$pb.TagNumber(9)
  $core.int get keyEpoch => $_getIZ(8);
  @$pb.TagNumber(9)
  set keyEpoch($core.int value) => $_setUnsignedInt32(8, value);
  @$pb.TagNumber(9)
  $core.bool hasKeyEpoch() => $_has(8);
  @$pb.TagNumber(9)
  void clearKeyEpoch() => $_clearField(9);

  /// True if the device registered its device_proof under a previous namespace
  /// password (password was changed in the server config and the device has not
  /// logged in again yet). Its device_proof will not verify with the current
  /// proof_key; clients show "needs login" instead of a security warning and
  /// MUST NOT send it envelopes.
  @$pb.TagNumber(10)
  $core.bool get needsRelogin => $_getBF(9);
  @$pb.TagNumber(10)
  set needsRelogin($core.bool value) => $_setBool(9, value);
  @$pb.TagNumber(10)
  $core.bool hasNeedsRelogin() => $_has(9);
  @$pb.TagNumber(10)
  void clearNeedsRelogin() => $_clearField(10);

  /// True if the device has been revoked. Only present when explicitly
  /// requested (ListDevicesRequest.include_revoked) or in DeviceRevoked events.
  @$pb.TagNumber(11)
  $core.bool get revoked => $_getBF(10);
  @$pb.TagNumber(11)
  set revoked($core.bool value) => $_setBool(10, value);
  @$pb.TagNumber(11)
  $core.bool hasRevoked() => $_has(10);
  @$pb.TagNumber(11)
  void clearRevoked() => $_clearField(11);

  /// Free-form client version string reported at login ("1.0.0"), may be empty.
  @$pb.TagNumber(12)
  $core.String get clientVersion => $_getSZ(11);
  @$pb.TagNumber(12)
  set clientVersion($core.String value) => $_setString(11, value);
  @$pb.TagNumber(12)
  $core.bool hasClientVersion() => $_has(11);
  @$pb.TagNumber(12)
  void clearClientVersion() => $_clearField(12);

  /// (v1.2) Raw 32-byte Ed25519 public key used to sign clips and files
  /// (spec/crypto.md §15). Empty = the device has no signing key (pre-v1.2
  /// client): its content is shown as "unverified".
  @$pb.TagNumber(13)
  $core.List<$core.int> get signingPublicKey => $_getN(12);
  @$pb.TagNumber(13)
  set signingPublicKey($core.List<$core.int> value) => $_setBytes(12, value);
  @$pb.TagNumber(13)
  $core.bool hasSigningPublicKey() => $_has(12);
  @$pb.TagNumber(13)
  void clearSigningPublicKey() => $_clearField(13);

  /// (v1.2) 32-byte signing_key_proof = HMAC(proof_key,
  /// lp("buffer/v1/signing-key") || lp(ns) || lp(device_id) ||
  /// lp(signing_public_key)) (spec/crypto.md §15.1). Not verifiable by the
  /// server; members MUST verify it before trusting signing_public_key.
  @$pb.TagNumber(14)
  $core.List<$core.int> get signingKeyProof => $_getN(13);
  @$pb.TagNumber(14)
  set signingKeyProof($core.List<$core.int> value) => $_setBytes(13, value);
  @$pb.TagNumber(14)
  $core.bool hasSigningKeyProof() => $_has(13);
  @$pb.TagNumber(14)
  void clearSigningKeyProof() => $_clearField(14);
}

/// Limits enforced by the server for this namespace. Returned at login so the
/// client can reject oversized clips before encrypting/uploading them.
class ServerLimits extends $pb.GeneratedMessage {
  factory ServerLimits({
    $fixnum.Int64? maxClipBytes,
    $fixnum.Int64? maxTextBytes,
    $core.int? historySize,
    $core.int? clipTtlSeconds,
    $core.int? maxDevices,
    $core.int? maxChunkSize,
    $core.int? heartbeatIntervalSeconds,
    $core.int? accessTokenTtlSeconds,
    $core.int? refreshTokenTtlSeconds,
    $fixnum.Int64? maxFileBytes,
    $core.int? fileTtlSeconds,
    $fixnum.Int64? filesQuotaBytes,
    $core.int? maxPinned,
    $core.int? uploadResumeSeconds,
  }) {
    final result = ServerLimits._();
    if (maxClipBytes != null) result.maxClipBytes = maxClipBytes;
    if (maxTextBytes != null) result.maxTextBytes = maxTextBytes;
    if (historySize != null) result.historySize = historySize;
    if (clipTtlSeconds != null) result.clipTtlSeconds = clipTtlSeconds;
    if (maxDevices != null) result.maxDevices = maxDevices;
    if (maxChunkSize != null) result.maxChunkSize = maxChunkSize;
    if (heartbeatIntervalSeconds != null)
      result.heartbeatIntervalSeconds = heartbeatIntervalSeconds;
    if (accessTokenTtlSeconds != null)
      result.accessTokenTtlSeconds = accessTokenTtlSeconds;
    if (refreshTokenTtlSeconds != null)
      result.refreshTokenTtlSeconds = refreshTokenTtlSeconds;
    if (maxFileBytes != null) result.maxFileBytes = maxFileBytes;
    if (fileTtlSeconds != null) result.fileTtlSeconds = fileTtlSeconds;
    if (filesQuotaBytes != null) result.filesQuotaBytes = filesQuotaBytes;
    if (maxPinned != null) result.maxPinned = maxPinned;
    if (uploadResumeSeconds != null)
      result.uploadResumeSeconds = uploadResumeSeconds;
    return result;
  }

  ServerLimits._();

  factory ServerLimits.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ServerLimits()..mergeFromBuffer(data, registry);
  factory ServerLimits.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ServerLimits()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ServerLimits',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: ServerLimits.$_createMessage)
    ..a<$fixnum.Int64>(
        1, _omitFieldNames ? '' : 'maxClipBytes', $pb.PbFieldType.OU6,
        defaultOrMaker: $fixnum.Int64.ZERO)
    ..a<$fixnum.Int64>(
        2, _omitFieldNames ? '' : 'maxTextBytes', $pb.PbFieldType.OU6,
        defaultOrMaker: $fixnum.Int64.ZERO)
    ..aI(3, _omitFieldNames ? '' : 'historySize',
        fieldType: $pb.PbFieldType.OU3)
    ..aI(4, _omitFieldNames ? '' : 'clipTtlSeconds',
        fieldType: $pb.PbFieldType.OU3)
    ..aI(5, _omitFieldNames ? '' : 'maxDevices', fieldType: $pb.PbFieldType.OU3)
    ..aI(6, _omitFieldNames ? '' : 'maxChunkSize',
        fieldType: $pb.PbFieldType.OU3)
    ..aI(7, _omitFieldNames ? '' : 'heartbeatIntervalSeconds',
        fieldType: $pb.PbFieldType.OU3)
    ..aI(8, _omitFieldNames ? '' : 'accessTokenTtlSeconds',
        fieldType: $pb.PbFieldType.OU3)
    ..aI(9, _omitFieldNames ? '' : 'refreshTokenTtlSeconds',
        fieldType: $pb.PbFieldType.OU3)
    ..a<$fixnum.Int64>(
        10, _omitFieldNames ? '' : 'maxFileBytes', $pb.PbFieldType.OU6,
        defaultOrMaker: $fixnum.Int64.ZERO)
    ..aI(11, _omitFieldNames ? '' : 'fileTtlSeconds',
        fieldType: $pb.PbFieldType.OU3)
    ..a<$fixnum.Int64>(
        12, _omitFieldNames ? '' : 'filesQuotaBytes', $pb.PbFieldType.OU6,
        defaultOrMaker: $fixnum.Int64.ZERO)
    ..aI(13, _omitFieldNames ? '' : 'maxPinned', fieldType: $pb.PbFieldType.OU3)
    ..aI(14, _omitFieldNames ? '' : 'uploadResumeSeconds',
        fieldType: $pb.PbFieldType.OU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ServerLimits clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ServerLimits copyWith(void Function(ServerLimits) updates) =>
      super.copyWith((message) => updates(message as ServerLimits))
          as ServerLimits;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ServerLimits() / ServerLimits.new instead')
  static ServerLimits create() => ServerLimits._();
  static $pb.GeneratedMessage $_createMessage() => ServerLimits._();
  @$core.override
  ServerLimits createEmptyInstance() => ServerLimits._();
  @$core.pragma('dart2js:noInline')
  static ServerLimits getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<ServerLimits>(
          ServerLimits.$_createMessage);
  static ServerLimits? _defaultInstance;

  /// Maximum plaintext_size of an image clip, in bytes
  /// (config limits.max_clip_mb * 1048576; default 20 MiB).
  @$pb.TagNumber(1)
  $fixnum.Int64 get maxClipBytes => $_getI64(0);
  @$pb.TagNumber(1)
  set maxClipBytes($fixnum.Int64 value) => $_setInt64(0, value);
  @$pb.TagNumber(1)
  $core.bool hasMaxClipBytes() => $_has(0);
  @$pb.TagNumber(1)
  void clearMaxClipBytes() => $_clearField(1);

  /// Maximum plaintext_size of a text clip, in bytes
  /// (config limits.max_text_kb * 1024; default 1 MiB).
  @$pb.TagNumber(2)
  $fixnum.Int64 get maxTextBytes => $_getI64(1);
  @$pb.TagNumber(2)
  set maxTextBytes($fixnum.Int64 value) => $_setInt64(1, value);
  @$pb.TagNumber(2)
  $core.bool hasMaxTextBytes() => $_has(1);
  @$pb.TagNumber(2)
  void clearMaxTextBytes() => $_clearField(2);

  /// Number of most recent clips kept per namespace (default 20).
  @$pb.TagNumber(3)
  $core.int get historySize => $_getIZ(2);
  @$pb.TagNumber(3)
  set historySize($core.int value) => $_setUnsignedInt32(2, value);
  @$pb.TagNumber(3)
  $core.bool hasHistorySize() => $_has(2);
  @$pb.TagNumber(3)
  void clearHistorySize() => $_clearField(3);

  /// Clips older than this are deleted by the server (default 168 h = 604800 s).
  @$pb.TagNumber(4)
  $core.int get clipTtlSeconds => $_getIZ(3);
  @$pb.TagNumber(4)
  set clipTtlSeconds($core.int value) => $_setUnsignedInt32(3, value);
  @$pb.TagNumber(4)
  $core.bool hasClipTtlSeconds() => $_has(3);
  @$pb.TagNumber(4)
  void clearClipTtlSeconds() => $_clearField(4);

  /// Maximum number of non-revoked devices per namespace (default 50).
  @$pb.TagNumber(5)
  $core.int get maxDevices => $_getIZ(4);
  @$pb.TagNumber(5)
  set maxDevices($core.int value) => $_setUnsignedInt32(4, value);
  @$pb.TagNumber(5)
  $core.bool hasMaxDevices() => $_has(4);
  @$pb.TagNumber(5)
  void clearMaxDevices() => $_clearField(5);

  /// Maximum allowed ClipHeader.chunk_size in bytes (1048576 in v1).
  @$pb.TagNumber(6)
  $core.int get maxChunkSize => $_getIZ(5);
  @$pb.TagNumber(6)
  set maxChunkSize($core.int value) => $_setUnsignedInt32(5, value);
  @$pb.TagNumber(6)
  $core.bool hasMaxChunkSize() => $_has(5);
  @$pb.TagNumber(6)
  void clearMaxChunkSize() => $_clearField(6);

  /// Interval between Heartbeat events on Subscribe streams (20 in v1).
  /// A client that sees no event for 3 intervals SHOULD reconnect.
  @$pb.TagNumber(7)
  $core.int get heartbeatIntervalSeconds => $_getIZ(6);
  @$pb.TagNumber(7)
  set heartbeatIntervalSeconds($core.int value) => $_setUnsignedInt32(6, value);
  @$pb.TagNumber(7)
  $core.bool hasHeartbeatIntervalSeconds() => $_has(6);
  @$pb.TagNumber(7)
  void clearHeartbeatIntervalSeconds() => $_clearField(7);

  /// Access token lifetime in seconds (config tokens.access_ttl_minutes * 60).
  @$pb.TagNumber(8)
  $core.int get accessTokenTtlSeconds => $_getIZ(7);
  @$pb.TagNumber(8)
  set accessTokenTtlSeconds($core.int value) => $_setUnsignedInt32(7, value);
  @$pb.TagNumber(8)
  $core.bool hasAccessTokenTtlSeconds() => $_has(7);
  @$pb.TagNumber(8)
  void clearAccessTokenTtlSeconds() => $_clearField(8);

  /// Refresh token lifetime in seconds (config tokens.refresh_ttl_days * 86400).
  @$pb.TagNumber(9)
  $core.int get refreshTokenTtlSeconds => $_getIZ(8);
  @$pb.TagNumber(9)
  set refreshTokenTtlSeconds($core.int value) => $_setUnsignedInt32(8, value);
  @$pb.TagNumber(9)
  $core.bool hasRefreshTokenTtlSeconds() => $_has(8);
  @$pb.TagNumber(9)
  void clearRefreshTokenTtlSeconds() => $_clearField(9);

  /// Maximum FileHeader.plaintext_size in bytes (config limits.max_file_mb *
  /// 1048576; default 100 MiB). 0 = the server does not support FileService
  /// (pre-v1.1): clients hide the files feature. (v1.1)
  @$pb.TagNumber(10)
  $fixnum.Int64 get maxFileBytes => $_getI64(9);
  @$pb.TagNumber(10)
  set maxFileBytes($fixnum.Int64 value) => $_setInt64(9, value);
  @$pb.TagNumber(10)
  $core.bool hasMaxFileBytes() => $_has(9);
  @$pb.TagNumber(10)
  void clearMaxFileBytes() => $_clearField(10);

  /// Files older than this are deleted by the server (config
  /// limits.file_ttl_hours * 3600; default 168 h = 604800 s). (v1.1)
  @$pb.TagNumber(11)
  $core.int get fileTtlSeconds => $_getIZ(10);
  @$pb.TagNumber(11)
  set fileTtlSeconds($core.int value) => $_setUnsignedInt32(10, value);
  @$pb.TagNumber(11)
  $core.bool hasFileTtlSeconds() => $_has(10);
  @$pb.TagNumber(11)
  void clearFileTtlSeconds() => $_clearField(11);

  /// Total plaintext bytes of stored files per namespace (config
  /// limits.files_quota_mb * 1048576; default 2 GiB). (v1.1)
  @$pb.TagNumber(12)
  $fixnum.Int64 get filesQuotaBytes => $_getI64(11);
  @$pb.TagNumber(12)
  set filesQuotaBytes($fixnum.Int64 value) => $_setInt64(11, value);
  @$pb.TagNumber(12)
  $core.bool hasFilesQuotaBytes() => $_has(11);
  @$pb.TagNumber(12)
  void clearFilesQuotaBytes() => $_clearField(12);

  /// Maximum number of pinned clips per namespace (config limits.max_pinned;
  /// default 50). 0 = pinning unsupported/disabled: clients hide "Pin". (v1.2)
  @$pb.TagNumber(13)
  $core.int get maxPinned => $_getIZ(12);
  @$pb.TagNumber(13)
  set maxPinned($core.int value) => $_setUnsignedInt32(12, value);
  @$pb.TagNumber(13)
  $core.bool hasMaxPinned() => $_has(12);
  @$pb.TagNumber(13)
  void clearMaxPinned() => $_clearField(13);

  /// How long an interrupted file upload stays resumable, in seconds (config
  /// limits.upload_resume_hours * 3600; default 24 h = 86400). 0 = the server
  /// does not keep partial uploads (no FileService.GetUploadStatus / resume;
  /// clients restart failed uploads from scratch). (v1.2)
  @$pb.TagNumber(14)
  $core.int get uploadResumeSeconds => $_getIZ(13);
  @$pb.TagNumber(14)
  set uploadResumeSeconds($core.int value) => $_setUnsignedInt32(13, value);
  @$pb.TagNumber(14)
  $core.bool hasUploadResumeSeconds() => $_has(13);
  @$pb.TagNumber(14)
  void clearUploadResumeSeconds() => $_clearField(14);
}

/// Per-namespace options that change client behaviour (contract v1.2).
/// Config: namespaces[i].hide_metadata / key_rotation_days. Returned in
/// LoginResponse.options and Welcome.options; changes are broadcast as
/// NamespaceSettingsChanged. Absent message (pre-v1.2 server) = all defaults.
class NamespaceOptions extends $pb.GeneratedMessage {
  factory NamespaceOptions({
    $core.bool? hideMetadata,
    $core.int? keyRotationDays,
  }) {
    final result = NamespaceOptions._();
    if (hideMetadata != null) result.hideMetadata = hideMetadata;
    if (keyRotationDays != null) result.keyRotationDays = keyRotationDays;
    return result;
  }

  NamespaceOptions._();

  factory NamespaceOptions.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      NamespaceOptions()..mergeFromBuffer(data, registry);
  factory NamespaceOptions.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      NamespaceOptions()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'NamespaceOptions',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: NamespaceOptions.$_createMessage)
    ..aOB(1, _omitFieldNames ? '' : 'hideMetadata')
    ..aI(2, _omitFieldNames ? '' : 'keyRotationDays',
        fieldType: $pb.PbFieldType.OU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  NamespaceOptions clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  NamespaceOptions copyWith(void Function(NamespaceOptions) updates) =>
      super.copyWith((message) => updates(message as NamespaceOptions))
          as NamespaceOptions;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use NamespaceOptions() / NamespaceOptions.new instead')
  static NamespaceOptions create() => NamespaceOptions._();
  static $pb.GeneratedMessage $_createMessage() => NamespaceOptions._();
  @$core.override
  NamespaceOptions createEmptyInstance() => NamespaceOptions._();
  @$core.pragma('dart2js:noInline')
  static NamespaceOptions getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<NamespaceOptions>(
          NamespaceOptions.$_createMessage);
  static NamespaceOptions? _defaultInstance;

  /// When true every clip MUST be pushed as CLIP_KIND_OPAQUE (spec/crypto.md
  /// §14); the server rejects TEXT/IMAGE pushes with FAILED_PRECONDITION /
  /// ERROR_REASON_OPAQUE_REQUIRED. Default false. Clients <= 1.3 cannot read
  /// opaque clips, so operators enable it only when all devices are >= 1.4.
  @$pb.TagNumber(1)
  $core.bool get hideMetadata => $_getBF(0);
  @$pb.TagNumber(1)
  set hideMetadata($core.bool value) => $_setBool(0, value);
  @$pb.TagNumber(1)
  $core.bool hasHideMetadata() => $_has(0);
  @$pb.TagNumber(1)
  void clearHideMetadata() => $_clearField(1);

  /// Automatic key rotation period in days; 0 = off (default, and the value
  /// for all existing namespaces; 30 is recommended). Any online device that
  /// holds K_ns(current) rotates (CreateEpoch(current + 1,
  /// EPOCH_REASON_SCHEDULED)) once current_epoch_info.created_at is older than
  /// this (CONTRACT.md §13.6).
  @$pb.TagNumber(2)
  $core.int get keyRotationDays => $_getIZ(1);
  @$pb.TagNumber(2)
  set keyRotationDays($core.int value) => $_setUnsignedInt32(1, value);
  @$pb.TagNumber(2)
  $core.bool hasKeyRotationDays() => $_has(1);
  @$pb.TagNumber(2)
  void clearKeyRotationDays() => $_clearField(2);
}

const $core.bool _omitFieldNames =
    $core.bool.fromEnvironment('protobuf.omit_field_names');
const $core.bool _omitMessageNames =
    $core.bool.fromEnvironment('protobuf.omit_message_names');
