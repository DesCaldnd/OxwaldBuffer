// This is a generated file - do not edit.
//
// Generated from buffer/v1/events.proto.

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
    as $1;

import 'clips.pb.dart' as $3;
import 'common.pb.dart' as $2;
import 'events.pbenum.dart';
import 'files.pb.dart' as $4;
import 'keys.pb.dart' as $5;

export 'package:protobuf/protobuf.dart' show GeneratedMessageGenericExtensions;

export 'events.pbenum.dart';

/// Request for EventService.Subscribe.
class SubscribeRequest extends $pb.GeneratedMessage {
  factory SubscribeRequest({
    $fixnum.Int64? resumeAfterSeq,
    $core.String? resumeGeneration,
  }) {
    final result = SubscribeRequest._();
    if (resumeAfterSeq != null) result.resumeAfterSeq = resumeAfterSeq;
    if (resumeGeneration != null) result.resumeGeneration = resumeGeneration;
    return result;
  }

  SubscribeRequest._();

  factory SubscribeRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SubscribeRequest()..mergeFromBuffer(data, registry);
  factory SubscribeRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SubscribeRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SubscribeRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: SubscribeRequest.$_createMessage)
    ..a<$fixnum.Int64>(
        1, _omitFieldNames ? '' : 'resumeAfterSeq', $pb.PbFieldType.OU6,
        defaultOrMaker: $fixnum.Int64.ZERO)
    ..aOS(2, _omitFieldNames ? '' : 'resumeGeneration')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SubscribeRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SubscribeRequest copyWith(void Function(SubscribeRequest) updates) =>
      super.copyWith((message) => updates(message as SubscribeRequest))
          as SubscribeRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SubscribeRequest() / SubscribeRequest.new instead')
  static SubscribeRequest create() => SubscribeRequest._();
  static $pb.GeneratedMessage $_createMessage() => SubscribeRequest._();
  @$core.override
  SubscribeRequest createEmptyInstance() => SubscribeRequest._();
  @$core.pragma('dart2js:noInline')
  static SubscribeRequest getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<SubscribeRequest>(
          SubscribeRequest.$_createMessage);
  static SubscribeRequest? _defaultInstance;

  /// Highest logged seq the client has processed on a previous stream of the
  /// same generation; 0 = fresh start (no replay).
  @$pb.TagNumber(1)
  $fixnum.Int64 get resumeAfterSeq => $_getI64(0);
  @$pb.TagNumber(1)
  set resumeAfterSeq($fixnum.Int64 value) => $_setInt64(0, value);
  @$pb.TagNumber(1)
  $core.bool hasResumeAfterSeq() => $_has(0);
  @$pb.TagNumber(1)
  void clearResumeAfterSeq() => $_clearField(1);

  /// Value of Welcome.generation from the previous stream; empty = fresh.
  /// Resume is possible only if it equals the server's current generation.
  @$pb.TagNumber(2)
  $core.String get resumeGeneration => $_getSZ(1);
  @$pb.TagNumber(2)
  set resumeGeneration($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasResumeGeneration() => $_has(1);
  @$pb.TagNumber(2)
  void clearResumeGeneration() => $_clearField(2);
}

enum Event_Payload {
  clipAdded,
  clipDeleted,
  deviceJoined,
  deviceRevoked,
  keyRequested,
  envelopeAvailable,
  epochRotated,
  presenceChanged,
  heartbeat,
  sessionInvalidated,
  deviceUpdated,
  welcome,
  fileAdded,
  fileDeleted,
  clipPinned,
  minLiveEpochChanged,
  namespaceSettingsChanged,
  notSet
}

/// One event. Logged events have seq > 0, strictly increasing per namespace
/// and generation; gaps are normal (events targeted at other devices consume
/// seq values too). Welcome and Heartbeat are not logged and have seq = 0.
class Event extends $pb.GeneratedMessage {
  factory Event({
    $fixnum.Int64? seq,
    $1.Timestamp? at,
    ClipAdded? clipAdded,
    ClipDeleted? clipDeleted,
    DeviceJoined? deviceJoined,
    DeviceRevoked? deviceRevoked,
    KeyRequested? keyRequested,
    EnvelopeAvailable? envelopeAvailable,
    EpochRotated? epochRotated,
    PresenceChanged? presenceChanged,
    Heartbeat? heartbeat,
    SessionInvalidated? sessionInvalidated,
    DeviceUpdated? deviceUpdated,
    Welcome? welcome,
    FileAdded? fileAdded,
    FileDeleted? fileDeleted,
    ClipPinned? clipPinned,
    MinLiveEpochChanged? minLiveEpochChanged,
    NamespaceSettingsChanged? namespaceSettingsChanged,
  }) {
    final result = Event._();
    if (seq != null) result.seq = seq;
    if (at != null) result.at = at;
    if (clipAdded != null) result.clipAdded = clipAdded;
    if (clipDeleted != null) result.clipDeleted = clipDeleted;
    if (deviceJoined != null) result.deviceJoined = deviceJoined;
    if (deviceRevoked != null) result.deviceRevoked = deviceRevoked;
    if (keyRequested != null) result.keyRequested = keyRequested;
    if (envelopeAvailable != null) result.envelopeAvailable = envelopeAvailable;
    if (epochRotated != null) result.epochRotated = epochRotated;
    if (presenceChanged != null) result.presenceChanged = presenceChanged;
    if (heartbeat != null) result.heartbeat = heartbeat;
    if (sessionInvalidated != null)
      result.sessionInvalidated = sessionInvalidated;
    if (deviceUpdated != null) result.deviceUpdated = deviceUpdated;
    if (welcome != null) result.welcome = welcome;
    if (fileAdded != null) result.fileAdded = fileAdded;
    if (fileDeleted != null) result.fileDeleted = fileDeleted;
    if (clipPinned != null) result.clipPinned = clipPinned;
    if (minLiveEpochChanged != null)
      result.minLiveEpochChanged = minLiveEpochChanged;
    if (namespaceSettingsChanged != null)
      result.namespaceSettingsChanged = namespaceSettingsChanged;
    return result;
  }

  Event._();

  factory Event.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Event()..mergeFromBuffer(data, registry);
  factory Event.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Event()..mergeFromJson(json, registry);

  static const $core.Map<$core.int, Event_Payload> _Event_PayloadByTag = {
    10: Event_Payload.clipAdded,
    11: Event_Payload.clipDeleted,
    12: Event_Payload.deviceJoined,
    13: Event_Payload.deviceRevoked,
    14: Event_Payload.keyRequested,
    15: Event_Payload.envelopeAvailable,
    16: Event_Payload.epochRotated,
    17: Event_Payload.presenceChanged,
    18: Event_Payload.heartbeat,
    19: Event_Payload.sessionInvalidated,
    20: Event_Payload.deviceUpdated,
    21: Event_Payload.welcome,
    22: Event_Payload.fileAdded,
    23: Event_Payload.fileDeleted,
    24: Event_Payload.clipPinned,
    25: Event_Payload.minLiveEpochChanged,
    26: Event_Payload.namespaceSettingsChanged,
    0: Event_Payload.notSet
  };
  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Event',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: Event.$_createMessage)
    ..oo(
        0, [10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26])
    ..a<$fixnum.Int64>(1, _omitFieldNames ? '' : 'seq', $pb.PbFieldType.OU6,
        defaultOrMaker: $fixnum.Int64.ZERO)
    ..aOM<$1.Timestamp>(2, _omitFieldNames ? '' : 'at',
        subBuilder: $1.Timestamp.$_createMessage)
    ..aOM<ClipAdded>(10, _omitFieldNames ? '' : 'clipAdded',
        subBuilder: ClipAdded.$_createMessage)
    ..aOM<ClipDeleted>(11, _omitFieldNames ? '' : 'clipDeleted',
        subBuilder: ClipDeleted.$_createMessage)
    ..aOM<DeviceJoined>(12, _omitFieldNames ? '' : 'deviceJoined',
        subBuilder: DeviceJoined.$_createMessage)
    ..aOM<DeviceRevoked>(13, _omitFieldNames ? '' : 'deviceRevoked',
        subBuilder: DeviceRevoked.$_createMessage)
    ..aOM<KeyRequested>(14, _omitFieldNames ? '' : 'keyRequested',
        subBuilder: KeyRequested.$_createMessage)
    ..aOM<EnvelopeAvailable>(15, _omitFieldNames ? '' : 'envelopeAvailable',
        subBuilder: EnvelopeAvailable.$_createMessage)
    ..aOM<EpochRotated>(16, _omitFieldNames ? '' : 'epochRotated',
        subBuilder: EpochRotated.$_createMessage)
    ..aOM<PresenceChanged>(17, _omitFieldNames ? '' : 'presenceChanged',
        subBuilder: PresenceChanged.$_createMessage)
    ..aOM<Heartbeat>(18, _omitFieldNames ? '' : 'heartbeat',
        subBuilder: Heartbeat.$_createMessage)
    ..aOM<SessionInvalidated>(19, _omitFieldNames ? '' : 'sessionInvalidated',
        subBuilder: SessionInvalidated.$_createMessage)
    ..aOM<DeviceUpdated>(20, _omitFieldNames ? '' : 'deviceUpdated',
        subBuilder: DeviceUpdated.$_createMessage)
    ..aOM<Welcome>(21, _omitFieldNames ? '' : 'welcome',
        subBuilder: Welcome.$_createMessage)
    ..aOM<FileAdded>(22, _omitFieldNames ? '' : 'fileAdded',
        subBuilder: FileAdded.$_createMessage)
    ..aOM<FileDeleted>(23, _omitFieldNames ? '' : 'fileDeleted',
        subBuilder: FileDeleted.$_createMessage)
    ..aOM<ClipPinned>(24, _omitFieldNames ? '' : 'clipPinned',
        subBuilder: ClipPinned.$_createMessage)
    ..aOM<MinLiveEpochChanged>(25, _omitFieldNames ? '' : 'minLiveEpochChanged',
        subBuilder: MinLiveEpochChanged.$_createMessage)
    ..aOM<NamespaceSettingsChanged>(
        26, _omitFieldNames ? '' : 'namespaceSettingsChanged',
        subBuilder: NamespaceSettingsChanged.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Event clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Event copyWith(void Function(Event) updates) =>
      super.copyWith((message) => updates(message as Event)) as Event;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Event() / Event.new instead')
  static Event create() => Event._();
  static $pb.GeneratedMessage $_createMessage() => Event._();
  @$core.override
  Event createEmptyInstance() => Event._();
  @$core.pragma('dart2js:noInline')
  static Event getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Event>(Event.$_createMessage);
  static Event? _defaultInstance;

  @$pb.TagNumber(10)
  @$pb.TagNumber(11)
  @$pb.TagNumber(12)
  @$pb.TagNumber(13)
  @$pb.TagNumber(14)
  @$pb.TagNumber(15)
  @$pb.TagNumber(16)
  @$pb.TagNumber(17)
  @$pb.TagNumber(18)
  @$pb.TagNumber(19)
  @$pb.TagNumber(20)
  @$pb.TagNumber(21)
  @$pb.TagNumber(22)
  @$pb.TagNumber(23)
  @$pb.TagNumber(24)
  @$pb.TagNumber(25)
  @$pb.TagNumber(26)
  Event_Payload whichPayload() => _Event_PayloadByTag[$_whichOneof(0)]!;
  @$pb.TagNumber(10)
  @$pb.TagNumber(11)
  @$pb.TagNumber(12)
  @$pb.TagNumber(13)
  @$pb.TagNumber(14)
  @$pb.TagNumber(15)
  @$pb.TagNumber(16)
  @$pb.TagNumber(17)
  @$pb.TagNumber(18)
  @$pb.TagNumber(19)
  @$pb.TagNumber(20)
  @$pb.TagNumber(21)
  @$pb.TagNumber(22)
  @$pb.TagNumber(23)
  @$pb.TagNumber(24)
  @$pb.TagNumber(25)
  @$pb.TagNumber(26)
  void clearPayload() => $_clearField($_whichOneof(0));

  /// Sequence number (see above).
  @$pb.TagNumber(1)
  $fixnum.Int64 get seq => $_getI64(0);
  @$pb.TagNumber(1)
  set seq($fixnum.Int64 value) => $_setInt64(0, value);
  @$pb.TagNumber(1)
  $core.bool hasSeq() => $_has(0);
  @$pb.TagNumber(1)
  void clearSeq() => $_clearField(1);

  /// Server time the event was created.
  @$pb.TagNumber(2)
  $1.Timestamp get at => $_getN(1);
  @$pb.TagNumber(2)
  set at($1.Timestamp value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasAt() => $_has(1);
  @$pb.TagNumber(2)
  void clearAt() => $_clearField(2);
  @$pb.TagNumber(2)
  $1.Timestamp ensureAt() => $_ensure(1);

  /// A new clip was pushed (header only, no data). Also sent to the sender.
  @$pb.TagNumber(10)
  ClipAdded get clipAdded => $_getN(2);
  @$pb.TagNumber(10)
  set clipAdded(ClipAdded value) => $_setField(10, value);
  @$pb.TagNumber(10)
  $core.bool hasClipAdded() => $_has(2);
  @$pb.TagNumber(10)
  void clearClipAdded() => $_clearField(10);
  @$pb.TagNumber(10)
  ClipAdded ensureClipAdded() => $_ensure(2);

  /// A clip was deleted (by a user, TTL or history eviction).
  @$pb.TagNumber(11)
  ClipDeleted get clipDeleted => $_getN(3);
  @$pb.TagNumber(11)
  set clipDeleted(ClipDeleted value) => $_setField(11, value);
  @$pb.TagNumber(11)
  $core.bool hasClipDeleted() => $_has(3);
  @$pb.TagNumber(11)
  void clearClipDeleted() => $_clearField(11);
  @$pb.TagNumber(11)
  ClipDeleted ensureClipDeleted() => $_ensure(3);

  /// A new device registered in the namespace.
  @$pb.TagNumber(12)
  DeviceJoined get deviceJoined => $_getN(4);
  @$pb.TagNumber(12)
  set deviceJoined(DeviceJoined value) => $_setField(12, value);
  @$pb.TagNumber(12)
  $core.bool hasDeviceJoined() => $_has(4);
  @$pb.TagNumber(12)
  void clearDeviceJoined() => $_clearField(12);
  @$pb.TagNumber(12)
  DeviceJoined ensureDeviceJoined() => $_ensure(4);

  /// A device was revoked. If device_id is the receiving device itself, the
  /// client wipes the namespace keys; the server then closes the stream with
  /// PERMISSION_DENIED / ERROR_REASON_DEVICE_REVOKED.
  @$pb.TagNumber(13)
  DeviceRevoked get deviceRevoked => $_getN(5);
  @$pb.TagNumber(13)
  set deviceRevoked(DeviceRevoked value) => $_setField(13, value);
  @$pb.TagNumber(13)
  $core.bool hasDeviceRevoked() => $_has(5);
  @$pb.TagNumber(13)
  void clearDeviceRevoked() => $_clearField(13);
  @$pb.TagNumber(13)
  DeviceRevoked ensureDeviceRevoked() => $_ensure(5);

  /// A device lacks K_ns for an epoch; online members that hold it should
  /// verify the device's proof and SubmitEnvelopes. Never sent to the
  /// requesting device itself.
  @$pb.TagNumber(14)
  KeyRequested get keyRequested => $_getN(6);
  @$pb.TagNumber(14)
  set keyRequested(KeyRequested value) => $_setField(14, value);
  @$pb.TagNumber(14)
  $core.bool hasKeyRequested() => $_has(6);
  @$pb.TagNumber(14)
  void clearKeyRequested() => $_clearField(14);
  @$pb.TagNumber(14)
  KeyRequested ensureKeyRequested() => $_ensure(6);

  /// An envelope for the receiving device was stored. Targeted: only the
  /// recipient gets it.
  @$pb.TagNumber(15)
  EnvelopeAvailable get envelopeAvailable => $_getN(7);
  @$pb.TagNumber(15)
  set envelopeAvailable(EnvelopeAvailable value) => $_setField(15, value);
  @$pb.TagNumber(15)
  $core.bool hasEnvelopeAvailable() => $_has(7);
  @$pb.TagNumber(15)
  void clearEnvelopeAvailable() => $_clearField(15);
  @$pb.TagNumber(15)
  EnvelopeAvailable ensureEnvelopeAvailable() => $_ensure(7);

  /// A new key epoch was created.
  @$pb.TagNumber(16)
  EpochRotated get epochRotated => $_getN(8);
  @$pb.TagNumber(16)
  set epochRotated(EpochRotated value) => $_setField(16, value);
  @$pb.TagNumber(16)
  $core.bool hasEpochRotated() => $_has(8);
  @$pb.TagNumber(16)
  void clearEpochRotated() => $_clearField(16);
  @$pb.TagNumber(16)
  EpochRotated ensureEpochRotated() => $_ensure(8);

  /// A device went online/offline.
  @$pb.TagNumber(17)
  PresenceChanged get presenceChanged => $_getN(9);
  @$pb.TagNumber(17)
  set presenceChanged(PresenceChanged value) => $_setField(17, value);
  @$pb.TagNumber(17)
  $core.bool hasPresenceChanged() => $_has(9);
  @$pb.TagNumber(17)
  void clearPresenceChanged() => $_clearField(17);
  @$pb.TagNumber(17)
  PresenceChanged ensurePresenceChanged() => $_ensure(9);

  /// Keep-alive, every ServerLimits.heartbeat_interval_seconds (seq = 0).
  @$pb.TagNumber(18)
  Heartbeat get heartbeat => $_getN(10);
  @$pb.TagNumber(18)
  set heartbeat(Heartbeat value) => $_setField(18, value);
  @$pb.TagNumber(18)
  $core.bool hasHeartbeat() => $_has(10);
  @$pb.TagNumber(18)
  void clearHeartbeat() => $_clearField(18);
  @$pb.TagNumber(18)
  Heartbeat ensureHeartbeat() => $_ensure(10);

  /// The receiving device's session ended; targeted. The server closes the
  /// stream with UNAUTHENTICATED and the ErrorReason matching `reason`
  /// right after it. The client must log in again with the password (S13).
  @$pb.TagNumber(19)
  SessionInvalidated get sessionInvalidated => $_getN(11);
  @$pb.TagNumber(19)
  set sessionInvalidated(SessionInvalidated value) => $_setField(19, value);
  @$pb.TagNumber(19)
  $core.bool hasSessionInvalidated() => $_has(11);
  @$pb.TagNumber(19)
  void clearSessionInvalidated() => $_clearField(19);
  @$pb.TagNumber(19)
  SessionInvalidated ensureSessionInvalidated() => $_ensure(11);

  /// A device's public info changed (rename, re-login with a new proof,
  /// needs_relogin flag change).
  @$pb.TagNumber(20)
  DeviceUpdated get deviceUpdated => $_getN(12);
  @$pb.TagNumber(20)
  set deviceUpdated(DeviceUpdated value) => $_setField(20, value);
  @$pb.TagNumber(20)
  $core.bool hasDeviceUpdated() => $_has(12);
  @$pb.TagNumber(20)
  void clearDeviceUpdated() => $_clearField(20);
  @$pb.TagNumber(20)
  DeviceUpdated ensureDeviceUpdated() => $_ensure(12);

  /// First message of every stream (seq = 0).
  @$pb.TagNumber(21)
  Welcome get welcome => $_getN(13);
  @$pb.TagNumber(21)
  set welcome(Welcome value) => $_setField(21, value);
  @$pb.TagNumber(21)
  $core.bool hasWelcome() => $_has(13);
  @$pb.TagNumber(21)
  void clearWelcome() => $_clearField(21);
  @$pb.TagNumber(21)
  Welcome ensureWelcome() => $_ensure(13);

  /// A new file was uploaded to the files feed (metadata only). Also sent
  /// to the sender. (contract v1.1)
  @$pb.TagNumber(22)
  FileAdded get fileAdded => $_getN(14);
  @$pb.TagNumber(22)
  set fileAdded(FileAdded value) => $_setField(22, value);
  @$pb.TagNumber(22)
  $core.bool hasFileAdded() => $_has(14);
  @$pb.TagNumber(22)
  void clearFileAdded() => $_clearField(22);
  @$pb.TagNumber(22)
  FileAdded ensureFileAdded() => $_ensure(14);

  /// A file was deleted (by a user, TTL or namespace removal). (v1.1)
  @$pb.TagNumber(23)
  FileDeleted get fileDeleted => $_getN(15);
  @$pb.TagNumber(23)
  set fileDeleted(FileDeleted value) => $_setField(23, value);
  @$pb.TagNumber(23)
  $core.bool hasFileDeleted() => $_has(15);
  @$pb.TagNumber(23)
  void clearFileDeleted() => $_clearField(23);
  @$pb.TagNumber(23)
  FileDeleted ensureFileDeleted() => $_ensure(15);

  /// (v1.2) A clip was pinned or unpinned. To all devices.
  @$pb.TagNumber(24)
  ClipPinned get clipPinned => $_getN(16);
  @$pb.TagNumber(24)
  set clipPinned(ClipPinned value) => $_setField(24, value);
  @$pb.TagNumber(24)
  $core.bool hasClipPinned() => $_has(16);
  @$pb.TagNumber(24)
  void clearClipPinned() => $_clearField(24);
  @$pb.TagNumber(24)
  ClipPinned ensureClipPinned() => $_ensure(16);

  /// (v1.2) min_live_epoch increased (clips/files of old epochs are gone).
  /// To all devices.
  @$pb.TagNumber(25)
  MinLiveEpochChanged get minLiveEpochChanged => $_getN(17);
  @$pb.TagNumber(25)
  set minLiveEpochChanged(MinLiveEpochChanged value) => $_setField(25, value);
  @$pb.TagNumber(25)
  $core.bool hasMinLiveEpochChanged() => $_has(17);
  @$pb.TagNumber(25)
  void clearMinLiveEpochChanged() => $_clearField(25);
  @$pb.TagNumber(25)
  MinLiveEpochChanged ensureMinLiveEpochChanged() => $_ensure(17);

  /// (v1.2) The namespace's limits or options changed (config reload).
  /// To all devices.
  @$pb.TagNumber(26)
  NamespaceSettingsChanged get namespaceSettingsChanged => $_getN(18);
  @$pb.TagNumber(26)
  set namespaceSettingsChanged(NamespaceSettingsChanged value) =>
      $_setField(26, value);
  @$pb.TagNumber(26)
  $core.bool hasNamespaceSettingsChanged() => $_has(18);
  @$pb.TagNumber(26)
  void clearNamespaceSettingsChanged() => $_clearField(26);
  @$pb.TagNumber(26)
  NamespaceSettingsChanged ensureNamespaceSettingsChanged() => $_ensure(18);
}

/// First message on every Subscribe stream. The server attaches the stream to
/// the live feed BEFORE sending Welcome, so nothing is lost between replay and
/// live events.
class Welcome extends $pb.GeneratedMessage {
  factory Welcome({
    $core.String? generation,
    $core.bool? resumed,
    $fixnum.Int64? latestSeq,
    $core.int? currentEpoch,
    $core.bool? rotationRequired,
    $core.int? heartbeatIntervalSeconds,
    $core.int? minLiveEpoch,
    $2.NamespaceOptions? options,
    $2.ServerLimits? limits,
  }) {
    final result = Welcome._();
    if (generation != null) result.generation = generation;
    if (resumed != null) result.resumed = resumed;
    if (latestSeq != null) result.latestSeq = latestSeq;
    if (currentEpoch != null) result.currentEpoch = currentEpoch;
    if (rotationRequired != null) result.rotationRequired = rotationRequired;
    if (heartbeatIntervalSeconds != null)
      result.heartbeatIntervalSeconds = heartbeatIntervalSeconds;
    if (minLiveEpoch != null) result.minLiveEpoch = minLiveEpoch;
    if (options != null) result.options = options;
    if (limits != null) result.limits = limits;
    return result;
  }

  Welcome._();

  factory Welcome.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Welcome()..mergeFromBuffer(data, registry);
  factory Welcome.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Welcome()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Welcome',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: Welcome.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'generation')
    ..aOB(2, _omitFieldNames ? '' : 'resumed')
    ..a<$fixnum.Int64>(
        3, _omitFieldNames ? '' : 'latestSeq', $pb.PbFieldType.OU6,
        defaultOrMaker: $fixnum.Int64.ZERO)
    ..aI(4, _omitFieldNames ? '' : 'currentEpoch',
        fieldType: $pb.PbFieldType.OU3)
    ..aOB(5, _omitFieldNames ? '' : 'rotationRequired')
    ..aI(6, _omitFieldNames ? '' : 'heartbeatIntervalSeconds',
        fieldType: $pb.PbFieldType.OU3)
    ..aI(7, _omitFieldNames ? '' : 'minLiveEpoch',
        fieldType: $pb.PbFieldType.OU3)
    ..aOM<$2.NamespaceOptions>(8, _omitFieldNames ? '' : 'options',
        subBuilder: $2.NamespaceOptions.$_createMessage)
    ..aOM<$2.ServerLimits>(9, _omitFieldNames ? '' : 'limits',
        subBuilder: $2.ServerLimits.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Welcome clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Welcome copyWith(void Function(Welcome) updates) =>
      super.copyWith((message) => updates(message as Welcome)) as Welcome;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Welcome() / Welcome.new instead')
  static Welcome create() => Welcome._();
  static $pb.GeneratedMessage $_createMessage() => Welcome._();
  @$core.override
  Welcome createEmptyInstance() => Welcome._();
  @$core.pragma('dart2js:noInline')
  static Welcome getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Welcome>(Welcome.$_createMessage);
  static Welcome? _defaultInstance;

  /// Opaque id of the event log instance (changes on server restart or when
  /// the namespace log is reset). Pass it back as resume_generation.
  @$pb.TagNumber(1)
  $core.String get generation => $_getSZ(0);
  @$pb.TagNumber(1)
  set generation($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasGeneration() => $_has(0);
  @$pb.TagNumber(1)
  void clearGeneration() => $_clearField(1);

  /// True if the requested resume succeeded: all logged events with
  /// seq > resume_after_seq follow immediately (then live events).
  /// False on a fresh subscribe or when the resume point is unknown/evicted:
  /// the client MUST resynchronise its state (ListHistory, ListDevices,
  /// GetEnvelopes) before trusting its cache; only live events follow.
  @$pb.TagNumber(2)
  $core.bool get resumed => $_getBF(1);
  @$pb.TagNumber(2)
  set resumed($core.bool value) => $_setBool(1, value);
  @$pb.TagNumber(2)
  $core.bool hasResumed() => $_has(1);
  @$pb.TagNumber(2)
  void clearResumed() => $_clearField(2);

  /// Highest seq logged so far in this generation (0 if none).
  @$pb.TagNumber(3)
  $fixnum.Int64 get latestSeq => $_getI64(2);
  @$pb.TagNumber(3)
  set latestSeq($fixnum.Int64 value) => $_setInt64(2, value);
  @$pb.TagNumber(3)
  $core.bool hasLatestSeq() => $_has(2);
  @$pb.TagNumber(3)
  void clearLatestSeq() => $_clearField(3);

  /// Current key epoch (0 = none).
  @$pb.TagNumber(4)
  $core.int get currentEpoch => $_getIZ(3);
  @$pb.TagNumber(4)
  set currentEpoch($core.int value) => $_setUnsignedInt32(3, value);
  @$pb.TagNumber(4)
  $core.bool hasCurrentEpoch() => $_has(3);
  @$pb.TagNumber(4)
  void clearCurrentEpoch() => $_clearField(4);

  /// See LoginResponse.rotation_required.
  @$pb.TagNumber(5)
  $core.bool get rotationRequired => $_getBF(4);
  @$pb.TagNumber(5)
  set rotationRequired($core.bool value) => $_setBool(4, value);
  @$pb.TagNumber(5)
  $core.bool hasRotationRequired() => $_has(4);
  @$pb.TagNumber(5)
  void clearRotationRequired() => $_clearField(5);

  /// Heartbeat interval in seconds.
  @$pb.TagNumber(6)
  $core.int get heartbeatIntervalSeconds => $_getIZ(5);
  @$pb.TagNumber(6)
  set heartbeatIntervalSeconds($core.int value) => $_setUnsignedInt32(5, value);
  @$pb.TagNumber(6)
  $core.bool hasHeartbeatIntervalSeconds() => $_has(5);
  @$pb.TagNumber(6)
  void clearHeartbeatIntervalSeconds() => $_clearField(6);

  /// (v1.2) See LoginResponse.min_live_epoch.
  @$pb.TagNumber(7)
  $core.int get minLiveEpoch => $_getIZ(6);
  @$pb.TagNumber(7)
  set minLiveEpoch($core.int value) => $_setUnsignedInt32(6, value);
  @$pb.TagNumber(7)
  $core.bool hasMinLiveEpoch() => $_has(6);
  @$pb.TagNumber(7)
  void clearMinLiveEpoch() => $_clearField(7);

  /// (v1.2) Current namespace options.
  @$pb.TagNumber(8)
  $2.NamespaceOptions get options => $_getN(7);
  @$pb.TagNumber(8)
  set options($2.NamespaceOptions value) => $_setField(8, value);
  @$pb.TagNumber(8)
  $core.bool hasOptions() => $_has(7);
  @$pb.TagNumber(8)
  void clearOptions() => $_clearField(8);
  @$pb.TagNumber(8)
  $2.NamespaceOptions ensureOptions() => $_ensure(7);

  /// (v1.2) Current limits of the namespace (may differ from the ones
  /// returned at login after a config reload).
  @$pb.TagNumber(9)
  $2.ServerLimits get limits => $_getN(8);
  @$pb.TagNumber(9)
  set limits($2.ServerLimits value) => $_setField(9, value);
  @$pb.TagNumber(9)
  $core.bool hasLimits() => $_has(8);
  @$pb.TagNumber(9)
  void clearLimits() => $_clearField(9);
  @$pb.TagNumber(9)
  $2.ServerLimits ensureLimits() => $_ensure(8);
}

/// Payload: a clip was added.
class ClipAdded extends $pb.GeneratedMessage {
  factory ClipAdded({
    $3.ClipInfo? clip,
  }) {
    final result = ClipAdded._();
    if (clip != null) result.clip = clip;
    return result;
  }

  ClipAdded._();

  factory ClipAdded.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ClipAdded()..mergeFromBuffer(data, registry);
  factory ClipAdded.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ClipAdded()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ClipAdded',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: ClipAdded.$_createMessage)
    ..aOM<$3.ClipInfo>(1, _omitFieldNames ? '' : 'clip',
        subBuilder: $3.ClipInfo.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ClipAdded clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ClipAdded copyWith(void Function(ClipAdded) updates) =>
      super.copyWith((message) => updates(message as ClipAdded)) as ClipAdded;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ClipAdded() / ClipAdded.new instead')
  static ClipAdded create() => ClipAdded._();
  static $pb.GeneratedMessage $_createMessage() => ClipAdded._();
  @$core.override
  ClipAdded createEmptyInstance() => ClipAdded._();
  @$core.pragma('dart2js:noInline')
  static ClipAdded getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<ClipAdded>(ClipAdded.$_createMessage);
  static ClipAdded? _defaultInstance;

  /// Metadata of the new clip; it is now the latest clip.
  @$pb.TagNumber(1)
  $3.ClipInfo get clip => $_getN(0);
  @$pb.TagNumber(1)
  set clip($3.ClipInfo value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasClip() => $_has(0);
  @$pb.TagNumber(1)
  void clearClip() => $_clearField(1);
  @$pb.TagNumber(1)
  $3.ClipInfo ensureClip() => $_ensure(0);
}

/// Payload: a clip was deleted.
class ClipDeleted extends $pb.GeneratedMessage {
  factory ClipDeleted({
    $core.String? clipId,
    ClipDeletedReason? reason,
    $core.String? deletedByDeviceId,
  }) {
    final result = ClipDeleted._();
    if (clipId != null) result.clipId = clipId;
    if (reason != null) result.reason = reason;
    if (deletedByDeviceId != null) result.deletedByDeviceId = deletedByDeviceId;
    return result;
  }

  ClipDeleted._();

  factory ClipDeleted.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ClipDeleted()..mergeFromBuffer(data, registry);
  factory ClipDeleted.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ClipDeleted()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ClipDeleted',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: ClipDeleted.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'clipId')
    ..aE<ClipDeletedReason>(2, _omitFieldNames ? '' : 'reason',
        enumValues: ClipDeletedReason.values)
    ..aOS(3, _omitFieldNames ? '' : 'deletedByDeviceId')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ClipDeleted clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ClipDeleted copyWith(void Function(ClipDeleted) updates) =>
      super.copyWith((message) => updates(message as ClipDeleted))
          as ClipDeleted;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ClipDeleted() / ClipDeleted.new instead')
  static ClipDeleted create() => ClipDeleted._();
  static $pb.GeneratedMessage $_createMessage() => ClipDeleted._();
  @$core.override
  ClipDeleted createEmptyInstance() => ClipDeleted._();
  @$core.pragma('dart2js:noInline')
  static ClipDeleted getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<ClipDeleted>(
          ClipDeleted.$_createMessage);
  static ClipDeleted? _defaultInstance;

  /// Deleted clip id.
  @$pb.TagNumber(1)
  $core.String get clipId => $_getSZ(0);
  @$pb.TagNumber(1)
  set clipId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasClipId() => $_has(0);
  @$pb.TagNumber(1)
  void clearClipId() => $_clearField(1);

  /// Why it was deleted.
  @$pb.TagNumber(2)
  ClipDeletedReason get reason => $_getN(1);
  @$pb.TagNumber(2)
  set reason(ClipDeletedReason value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasReason() => $_has(1);
  @$pb.TagNumber(2)
  void clearReason() => $_clearField(2);

  /// Device that deleted it (reason USER only).
  @$pb.TagNumber(3)
  $core.String get deletedByDeviceId => $_getSZ(2);
  @$pb.TagNumber(3)
  set deletedByDeviceId($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasDeletedByDeviceId() => $_has(2);
  @$pb.TagNumber(3)
  void clearDeletedByDeviceId() => $_clearField(3);
}

/// Payload: a file was added to the files feed.
class FileAdded extends $pb.GeneratedMessage {
  factory FileAdded({
    $4.FileInfo? file,
  }) {
    final result = FileAdded._();
    if (file != null) result.file = file;
    return result;
  }

  FileAdded._();

  factory FileAdded.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FileAdded()..mergeFromBuffer(data, registry);
  factory FileAdded.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FileAdded()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'FileAdded',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: FileAdded.$_createMessage)
    ..aOM<$4.FileInfo>(1, _omitFieldNames ? '' : 'file',
        subBuilder: $4.FileInfo.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FileAdded clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FileAdded copyWith(void Function(FileAdded) updates) =>
      super.copyWith((message) => updates(message as FileAdded)) as FileAdded;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use FileAdded() / FileAdded.new instead')
  static FileAdded create() => FileAdded._();
  static $pb.GeneratedMessage $_createMessage() => FileAdded._();
  @$core.override
  FileAdded createEmptyInstance() => FileAdded._();
  @$core.pragma('dart2js:noInline')
  static FileAdded getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<FileAdded>(FileAdded.$_createMessage);
  static FileAdded? _defaultInstance;

  /// Metadata of the new file (encrypted name/mime inside header).
  @$pb.TagNumber(1)
  $4.FileInfo get file => $_getN(0);
  @$pb.TagNumber(1)
  set file($4.FileInfo value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasFile() => $_has(0);
  @$pb.TagNumber(1)
  void clearFile() => $_clearField(1);
  @$pb.TagNumber(1)
  $4.FileInfo ensureFile() => $_ensure(0);
}

/// Payload: a file was deleted.
class FileDeleted extends $pb.GeneratedMessage {
  factory FileDeleted({
    $core.String? fileId,
    FileDeletedReason? reason,
    $core.String? deletedByDeviceId,
  }) {
    final result = FileDeleted._();
    if (fileId != null) result.fileId = fileId;
    if (reason != null) result.reason = reason;
    if (deletedByDeviceId != null) result.deletedByDeviceId = deletedByDeviceId;
    return result;
  }

  FileDeleted._();

  factory FileDeleted.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FileDeleted()..mergeFromBuffer(data, registry);
  factory FileDeleted.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FileDeleted()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'FileDeleted',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: FileDeleted.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'fileId')
    ..aE<FileDeletedReason>(2, _omitFieldNames ? '' : 'reason',
        enumValues: FileDeletedReason.values)
    ..aOS(3, _omitFieldNames ? '' : 'deletedByDeviceId')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FileDeleted clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FileDeleted copyWith(void Function(FileDeleted) updates) =>
      super.copyWith((message) => updates(message as FileDeleted))
          as FileDeleted;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use FileDeleted() / FileDeleted.new instead')
  static FileDeleted create() => FileDeleted._();
  static $pb.GeneratedMessage $_createMessage() => FileDeleted._();
  @$core.override
  FileDeleted createEmptyInstance() => FileDeleted._();
  @$core.pragma('dart2js:noInline')
  static FileDeleted getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<FileDeleted>(
          FileDeleted.$_createMessage);
  static FileDeleted? _defaultInstance;

  /// Deleted file id.
  @$pb.TagNumber(1)
  $core.String get fileId => $_getSZ(0);
  @$pb.TagNumber(1)
  set fileId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasFileId() => $_has(0);
  @$pb.TagNumber(1)
  void clearFileId() => $_clearField(1);

  /// Why it was deleted.
  @$pb.TagNumber(2)
  FileDeletedReason get reason => $_getN(1);
  @$pb.TagNumber(2)
  set reason(FileDeletedReason value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasReason() => $_has(1);
  @$pb.TagNumber(2)
  void clearReason() => $_clearField(2);

  /// Device that deleted it (reason USER only).
  @$pb.TagNumber(3)
  $core.String get deletedByDeviceId => $_getSZ(2);
  @$pb.TagNumber(3)
  set deletedByDeviceId($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasDeletedByDeviceId() => $_has(2);
  @$pb.TagNumber(3)
  void clearDeletedByDeviceId() => $_clearField(3);
}

/// Payload: a device registered in the namespace for the first time.
class DeviceJoined extends $pb.GeneratedMessage {
  factory DeviceJoined({
    $2.DeviceInfo? device,
  }) {
    final result = DeviceJoined._();
    if (device != null) result.device = device;
    return result;
  }

  DeviceJoined._();

  factory DeviceJoined.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      DeviceJoined()..mergeFromBuffer(data, registry);
  factory DeviceJoined.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      DeviceJoined()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'DeviceJoined',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: DeviceJoined.$_createMessage)
    ..aOM<$2.DeviceInfo>(1, _omitFieldNames ? '' : 'device',
        subBuilder: $2.DeviceInfo.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  DeviceJoined clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  DeviceJoined copyWith(void Function(DeviceJoined) updates) =>
      super.copyWith((message) => updates(message as DeviceJoined))
          as DeviceJoined;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use DeviceJoined() / DeviceJoined.new instead')
  static DeviceJoined create() => DeviceJoined._();
  static $pb.GeneratedMessage $_createMessage() => DeviceJoined._();
  @$core.override
  DeviceJoined createEmptyInstance() => DeviceJoined._();
  @$core.pragma('dart2js:noInline')
  static DeviceJoined getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<DeviceJoined>(
          DeviceJoined.$_createMessage);
  static DeviceJoined? _defaultInstance;

  /// The new device.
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

/// Payload: a device's public info changed.
class DeviceUpdated extends $pb.GeneratedMessage {
  factory DeviceUpdated({
    $2.DeviceInfo? device,
  }) {
    final result = DeviceUpdated._();
    if (device != null) result.device = device;
    return result;
  }

  DeviceUpdated._();

  factory DeviceUpdated.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      DeviceUpdated()..mergeFromBuffer(data, registry);
  factory DeviceUpdated.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      DeviceUpdated()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'DeviceUpdated',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: DeviceUpdated.$_createMessage)
    ..aOM<$2.DeviceInfo>(1, _omitFieldNames ? '' : 'device',
        subBuilder: $2.DeviceInfo.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  DeviceUpdated clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  DeviceUpdated copyWith(void Function(DeviceUpdated) updates) =>
      super.copyWith((message) => updates(message as DeviceUpdated))
          as DeviceUpdated;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use DeviceUpdated() / DeviceUpdated.new instead')
  static DeviceUpdated create() => DeviceUpdated._();
  static $pb.GeneratedMessage $_createMessage() => DeviceUpdated._();
  @$core.override
  DeviceUpdated createEmptyInstance() => DeviceUpdated._();
  @$core.pragma('dart2js:noInline')
  static DeviceUpdated getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<DeviceUpdated>(
          DeviceUpdated.$_createMessage);
  static DeviceUpdated? _defaultInstance;

  /// Updated device info.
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

/// Payload: a device was revoked.
class DeviceRevoked extends $pb.GeneratedMessage {
  factory DeviceRevoked({
    $core.String? deviceId,
    $core.String? revokedByDeviceId,
    $core.bool? rotationRequired,
  }) {
    final result = DeviceRevoked._();
    if (deviceId != null) result.deviceId = deviceId;
    if (revokedByDeviceId != null) result.revokedByDeviceId = revokedByDeviceId;
    if (rotationRequired != null) result.rotationRequired = rotationRequired;
    return result;
  }

  DeviceRevoked._();

  factory DeviceRevoked.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      DeviceRevoked()..mergeFromBuffer(data, registry);
  factory DeviceRevoked.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      DeviceRevoked()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'DeviceRevoked',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: DeviceRevoked.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'deviceId')
    ..aOS(2, _omitFieldNames ? '' : 'revokedByDeviceId')
    ..aOB(3, _omitFieldNames ? '' : 'rotationRequired')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  DeviceRevoked clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  DeviceRevoked copyWith(void Function(DeviceRevoked) updates) =>
      super.copyWith((message) => updates(message as DeviceRevoked))
          as DeviceRevoked;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use DeviceRevoked() / DeviceRevoked.new instead')
  static DeviceRevoked create() => DeviceRevoked._();
  static $pb.GeneratedMessage $_createMessage() => DeviceRevoked._();
  @$core.override
  DeviceRevoked createEmptyInstance() => DeviceRevoked._();
  @$core.pragma('dart2js:noInline')
  static DeviceRevoked getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<DeviceRevoked>(
          DeviceRevoked.$_createMessage);
  static DeviceRevoked? _defaultInstance;

  /// Revoked device id.
  @$pb.TagNumber(1)
  $core.String get deviceId => $_getSZ(0);
  @$pb.TagNumber(1)
  set deviceId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasDeviceId() => $_has(0);
  @$pb.TagNumber(1)
  void clearDeviceId() => $_clearField(1);

  /// Device that revoked it (equals device_id for Logout(revoke_device)).
  @$pb.TagNumber(2)
  $core.String get revokedByDeviceId => $_getSZ(1);
  @$pb.TagNumber(2)
  set revokedByDeviceId($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasRevokedByDeviceId() => $_has(1);
  @$pb.TagNumber(2)
  void clearRevokedByDeviceId() => $_clearField(2);

  /// Always true in v1: K_ns must be rotated. The revoking device rotates
  /// immediately; other holders of the current key may do so after a random
  /// delay of 2..10 s if nobody did (CreateEpoch CAS resolves races).
  @$pb.TagNumber(3)
  $core.bool get rotationRequired => $_getBF(2);
  @$pb.TagNumber(3)
  set rotationRequired($core.bool value) => $_setBool(2, value);
  @$pb.TagNumber(3)
  $core.bool hasRotationRequired() => $_has(2);
  @$pb.TagNumber(3)
  void clearRotationRequired() => $_clearField(3);
}

/// Payload: a device needs K_ns.
class KeyRequested extends $pb.GeneratedMessage {
  factory KeyRequested({
    $2.DeviceInfo? device,
    $core.int? epoch,
  }) {
    final result = KeyRequested._();
    if (device != null) result.device = device;
    if (epoch != null) result.epoch = epoch;
    return result;
  }

  KeyRequested._();

  factory KeyRequested.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      KeyRequested()..mergeFromBuffer(data, registry);
  factory KeyRequested.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      KeyRequested()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'KeyRequested',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: KeyRequested.$_createMessage)
    ..aOM<$2.DeviceInfo>(1, _omitFieldNames ? '' : 'device',
        subBuilder: $2.DeviceInfo.$_createMessage)
    ..aI(2, _omitFieldNames ? '' : 'epoch', fieldType: $pb.PbFieldType.OU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  KeyRequested clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  KeyRequested copyWith(void Function(KeyRequested) updates) =>
      super.copyWith((message) => updates(message as KeyRequested))
          as KeyRequested;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use KeyRequested() / KeyRequested.new instead')
  static KeyRequested create() => KeyRequested._();
  static $pb.GeneratedMessage $_createMessage() => KeyRequested._();
  @$core.override
  KeyRequested createEmptyInstance() => KeyRequested._();
  @$core.pragma('dart2js:noInline')
  static KeyRequested getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<KeyRequested>(
          KeyRequested.$_createMessage);
  static KeyRequested? _defaultInstance;

  /// Device that needs the key (use its public_key and device_proof; verify
  /// the proof before responding).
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

  /// Epoch it needs (normally the current epoch). Responders MAY additionally
  /// send envelopes for older epochs they hold, so the device can decrypt
  /// older history.
  @$pb.TagNumber(2)
  $core.int get epoch => $_getIZ(1);
  @$pb.TagNumber(2)
  set epoch($core.int value) => $_setUnsignedInt32(1, value);
  @$pb.TagNumber(2)
  $core.bool hasEpoch() => $_has(1);
  @$pb.TagNumber(2)
  void clearEpoch() => $_clearField(2);
}

/// Payload: an envelope for the receiving device was stored.
class EnvelopeAvailable extends $pb.GeneratedMessage {
  factory EnvelopeAvailable({
    $5.KeyEnvelope? envelope,
  }) {
    final result = EnvelopeAvailable._();
    if (envelope != null) result.envelope = envelope;
    return result;
  }

  EnvelopeAvailable._();

  factory EnvelopeAvailable.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      EnvelopeAvailable()..mergeFromBuffer(data, registry);
  factory EnvelopeAvailable.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      EnvelopeAvailable()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'EnvelopeAvailable',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: EnvelopeAvailable.$_createMessage)
    ..aOM<$5.KeyEnvelope>(1, _omitFieldNames ? '' : 'envelope',
        subBuilder: $5.KeyEnvelope.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  EnvelopeAvailable clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  EnvelopeAvailable copyWith(void Function(EnvelopeAvailable) updates) =>
      super.copyWith((message) => updates(message as EnvelopeAvailable))
          as EnvelopeAvailable;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use EnvelopeAvailable() / EnvelopeAvailable.new instead')
  static EnvelopeAvailable create() => EnvelopeAvailable._();
  static $pb.GeneratedMessage $_createMessage() => EnvelopeAvailable._();
  @$core.override
  EnvelopeAvailable createEmptyInstance() => EnvelopeAvailable._();
  @$core.pragma('dart2js:noInline')
  static EnvelopeAvailable getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<EnvelopeAvailable>(
          EnvelopeAvailable.$_createMessage);
  static EnvelopeAvailable? _defaultInstance;

  /// The envelope, with server-populated sender fields.
  @$pb.TagNumber(1)
  $5.KeyEnvelope get envelope => $_getN(0);
  @$pb.TagNumber(1)
  set envelope($5.KeyEnvelope value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasEnvelope() => $_has(0);
  @$pb.TagNumber(1)
  void clearEnvelope() => $_clearField(1);
  @$pb.TagNumber(1)
  $5.KeyEnvelope ensureEnvelope() => $_ensure(0);
}

/// Payload: a new key epoch exists.
class EpochRotated extends $pb.GeneratedMessage {
  factory EpochRotated({
    $5.EpochInfo? epoch,
  }) {
    final result = EpochRotated._();
    if (epoch != null) result.epoch = epoch;
    return result;
  }

  EpochRotated._();

  factory EpochRotated.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      EpochRotated()..mergeFromBuffer(data, registry);
  factory EpochRotated.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      EpochRotated()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'EpochRotated',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: EpochRotated.$_createMessage)
    ..aOM<$5.EpochInfo>(1, _omitFieldNames ? '' : 'epoch',
        subBuilder: $5.EpochInfo.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  EpochRotated clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  EpochRotated copyWith(void Function(EpochRotated) updates) =>
      super.copyWith((message) => updates(message as EpochRotated))
          as EpochRotated;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use EpochRotated() / EpochRotated.new instead')
  static EpochRotated create() => EpochRotated._();
  static $pb.GeneratedMessage $_createMessage() => EpochRotated._();
  @$core.override
  EpochRotated createEmptyInstance() => EpochRotated._();
  @$core.pragma('dart2js:noInline')
  static EpochRotated getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<EpochRotated>(
          EpochRotated.$_createMessage);
  static EpochRotated? _defaultInstance;

  /// Metadata of the new epoch (now current). Devices that received an
  /// envelope in CreateEpoch also get EnvelopeAvailable; others wait for one
  /// (KeyRequested is broadcast on their behalf).
  @$pb.TagNumber(1)
  $5.EpochInfo get epoch => $_getN(0);
  @$pb.TagNumber(1)
  set epoch($5.EpochInfo value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasEpoch() => $_has(0);
  @$pb.TagNumber(1)
  void clearEpoch() => $_clearField(1);
  @$pb.TagNumber(1)
  $5.EpochInfo ensureEpoch() => $_ensure(0);
}

/// Payload: presence change.
class PresenceChanged extends $pb.GeneratedMessage {
  factory PresenceChanged({
    $core.String? deviceId,
    $core.bool? online,
    $1.Timestamp? lastSeenAt,
  }) {
    final result = PresenceChanged._();
    if (deviceId != null) result.deviceId = deviceId;
    if (online != null) result.online = online;
    if (lastSeenAt != null) result.lastSeenAt = lastSeenAt;
    return result;
  }

  PresenceChanged._();

  factory PresenceChanged.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PresenceChanged()..mergeFromBuffer(data, registry);
  factory PresenceChanged.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PresenceChanged()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'PresenceChanged',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: PresenceChanged.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'deviceId')
    ..aOB(2, _omitFieldNames ? '' : 'online')
    ..aOM<$1.Timestamp>(3, _omitFieldNames ? '' : 'lastSeenAt',
        subBuilder: $1.Timestamp.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PresenceChanged clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PresenceChanged copyWith(void Function(PresenceChanged) updates) =>
      super.copyWith((message) => updates(message as PresenceChanged))
          as PresenceChanged;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use PresenceChanged() / PresenceChanged.new instead')
  static PresenceChanged create() => PresenceChanged._();
  static $pb.GeneratedMessage $_createMessage() => PresenceChanged._();
  @$core.override
  PresenceChanged createEmptyInstance() => PresenceChanged._();
  @$core.pragma('dart2js:noInline')
  static PresenceChanged getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<PresenceChanged>(
          PresenceChanged.$_createMessage);
  static PresenceChanged? _defaultInstance;

  /// Device whose presence changed.
  @$pb.TagNumber(1)
  $core.String get deviceId => $_getSZ(0);
  @$pb.TagNumber(1)
  set deviceId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasDeviceId() => $_has(0);
  @$pb.TagNumber(1)
  void clearDeviceId() => $_clearField(1);

  /// New state.
  @$pb.TagNumber(2)
  $core.bool get online => $_getBF(1);
  @$pb.TagNumber(2)
  set online($core.bool value) => $_setBool(1, value);
  @$pb.TagNumber(2)
  $core.bool hasOnline() => $_has(1);
  @$pb.TagNumber(2)
  void clearOnline() => $_clearField(2);

  /// Last seen time (now when going offline).
  @$pb.TagNumber(3)
  $1.Timestamp get lastSeenAt => $_getN(2);
  @$pb.TagNumber(3)
  set lastSeenAt($1.Timestamp value) => $_setField(3, value);
  @$pb.TagNumber(3)
  $core.bool hasLastSeenAt() => $_has(2);
  @$pb.TagNumber(3)
  void clearLastSeenAt() => $_clearField(3);
  @$pb.TagNumber(3)
  $1.Timestamp ensureLastSeenAt() => $_ensure(2);
}

/// Payload: keep-alive.
class Heartbeat extends $pb.GeneratedMessage {
  factory Heartbeat({
    $1.Timestamp? serverTime,
  }) {
    final result = Heartbeat._();
    if (serverTime != null) result.serverTime = serverTime;
    return result;
  }

  Heartbeat._();

  factory Heartbeat.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Heartbeat()..mergeFromBuffer(data, registry);
  factory Heartbeat.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Heartbeat()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Heartbeat',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: Heartbeat.$_createMessage)
    ..aOM<$1.Timestamp>(1, _omitFieldNames ? '' : 'serverTime',
        subBuilder: $1.Timestamp.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Heartbeat clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Heartbeat copyWith(void Function(Heartbeat) updates) =>
      super.copyWith((message) => updates(message as Heartbeat)) as Heartbeat;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Heartbeat() / Heartbeat.new instead')
  static Heartbeat create() => Heartbeat._();
  static $pb.GeneratedMessage $_createMessage() => Heartbeat._();
  @$core.override
  Heartbeat createEmptyInstance() => Heartbeat._();
  @$core.pragma('dart2js:noInline')
  static Heartbeat getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Heartbeat>(Heartbeat.$_createMessage);
  static Heartbeat? _defaultInstance;

  /// Server wall-clock time.
  @$pb.TagNumber(1)
  $1.Timestamp get serverTime => $_getN(0);
  @$pb.TagNumber(1)
  set serverTime($1.Timestamp value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasServerTime() => $_has(0);
  @$pb.TagNumber(1)
  void clearServerTime() => $_clearField(1);
  @$pb.TagNumber(1)
  $1.Timestamp ensureServerTime() => $_ensure(0);
}

/// Payload: the receiving device's session is over.
class SessionInvalidated extends $pb.GeneratedMessage {
  factory SessionInvalidated({
    SessionInvalidatedReason? reason,
  }) {
    final result = SessionInvalidated._();
    if (reason != null) result.reason = reason;
    return result;
  }

  SessionInvalidated._();

  factory SessionInvalidated.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SessionInvalidated()..mergeFromBuffer(data, registry);
  factory SessionInvalidated.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SessionInvalidated()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SessionInvalidated',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: SessionInvalidated.$_createMessage)
    ..aE<SessionInvalidatedReason>(1, _omitFieldNames ? '' : 'reason',
        enumValues: SessionInvalidatedReason.values)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SessionInvalidated clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SessionInvalidated copyWith(void Function(SessionInvalidated) updates) =>
      super.copyWith((message) => updates(message as SessionInvalidated))
          as SessionInvalidated;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SessionInvalidated() / SessionInvalidated.new instead')
  static SessionInvalidated create() => SessionInvalidated._();
  static $pb.GeneratedMessage $_createMessage() => SessionInvalidated._();
  @$core.override
  SessionInvalidated createEmptyInstance() => SessionInvalidated._();
  @$core.pragma('dart2js:noInline')
  static SessionInvalidated getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SessionInvalidated>(
          SessionInvalidated.$_createMessage);
  static SessionInvalidated? _defaultInstance;

  /// Why.
  @$pb.TagNumber(1)
  SessionInvalidatedReason get reason => $_getN(0);
  @$pb.TagNumber(1)
  set reason(SessionInvalidatedReason value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasReason() => $_has(0);
  @$pb.TagNumber(1)
  void clearReason() => $_clearField(1);
}

/// (v1.2) Payload: a clip was pinned or unpinned.
class ClipPinned extends $pb.GeneratedMessage {
  factory ClipPinned({
    $core.String? clipId,
    $core.bool? pinned,
    $core.String? byDeviceId,
    $3.ClipInfo? clip,
  }) {
    final result = ClipPinned._();
    if (clipId != null) result.clipId = clipId;
    if (pinned != null) result.pinned = pinned;
    if (byDeviceId != null) result.byDeviceId = byDeviceId;
    if (clip != null) result.clip = clip;
    return result;
  }

  ClipPinned._();

  factory ClipPinned.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ClipPinned()..mergeFromBuffer(data, registry);
  factory ClipPinned.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ClipPinned()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ClipPinned',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: ClipPinned.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'clipId')
    ..aOB(2, _omitFieldNames ? '' : 'pinned')
    ..aOS(3, _omitFieldNames ? '' : 'byDeviceId')
    ..aOM<$3.ClipInfo>(4, _omitFieldNames ? '' : 'clip',
        subBuilder: $3.ClipInfo.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ClipPinned clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ClipPinned copyWith(void Function(ClipPinned) updates) =>
      super.copyWith((message) => updates(message as ClipPinned)) as ClipPinned;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ClipPinned() / ClipPinned.new instead')
  static ClipPinned create() => ClipPinned._();
  static $pb.GeneratedMessage $_createMessage() => ClipPinned._();
  @$core.override
  ClipPinned createEmptyInstance() => ClipPinned._();
  @$core.pragma('dart2js:noInline')
  static ClipPinned getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<ClipPinned>(ClipPinned.$_createMessage);
  static ClipPinned? _defaultInstance;

  /// Clip id.
  @$pb.TagNumber(1)
  $core.String get clipId => $_getSZ(0);
  @$pb.TagNumber(1)
  set clipId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasClipId() => $_has(0);
  @$pb.TagNumber(1)
  void clearClipId() => $_clearField(1);

  /// New state.
  @$pb.TagNumber(2)
  $core.bool get pinned => $_getBF(1);
  @$pb.TagNumber(2)
  set pinned($core.bool value) => $_setBool(1, value);
  @$pb.TagNumber(2)
  $core.bool hasPinned() => $_has(1);
  @$pb.TagNumber(2)
  void clearPinned() => $_clearField(2);

  /// Device that called PinClip.
  @$pb.TagNumber(3)
  $core.String get byDeviceId => $_getSZ(2);
  @$pb.TagNumber(3)
  set byDeviceId($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasByDeviceId() => $_has(2);
  @$pb.TagNumber(3)
  void clearByDeviceId() => $_clearField(3);

  /// Updated clip metadata (pinned, pinned_at, expires_at).
  @$pb.TagNumber(4)
  $3.ClipInfo get clip => $_getN(3);
  @$pb.TagNumber(4)
  set clip($3.ClipInfo value) => $_setField(4, value);
  @$pb.TagNumber(4)
  $core.bool hasClip() => $_has(3);
  @$pb.TagNumber(4)
  void clearClip() => $_clearField(4);
  @$pb.TagNumber(4)
  $3.ClipInfo ensureClip() => $_ensure(3);
}

/// (v1.2) Payload: the oldest epoch still in use increased.
class MinLiveEpochChanged extends $pb.GeneratedMessage {
  factory MinLiveEpochChanged({
    $core.int? minLiveEpoch,
  }) {
    final result = MinLiveEpochChanged._();
    if (minLiveEpoch != null) result.minLiveEpoch = minLiveEpoch;
    return result;
  }

  MinLiveEpochChanged._();

  factory MinLiveEpochChanged.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      MinLiveEpochChanged()..mergeFromBuffer(data, registry);
  factory MinLiveEpochChanged.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      MinLiveEpochChanged()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'MinLiveEpochChanged',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: MinLiveEpochChanged.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'minLiveEpoch',
        fieldType: $pb.PbFieldType.OU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  MinLiveEpochChanged clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  MinLiveEpochChanged copyWith(void Function(MinLiveEpochChanged) updates) =>
      super.copyWith((message) => updates(message as MinLiveEpochChanged))
          as MinLiveEpochChanged;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core
      .Deprecated('Use MinLiveEpochChanged() / MinLiveEpochChanged.new instead')
  static MinLiveEpochChanged create() => MinLiveEpochChanged._();
  static $pb.GeneratedMessage $_createMessage() => MinLiveEpochChanged._();
  @$core.override
  MinLiveEpochChanged createEmptyInstance() => MinLiveEpochChanged._();
  @$core.pragma('dart2js:noInline')
  static MinLiveEpochChanged getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<MinLiveEpochChanged>(
          MinLiveEpochChanged.$_createMessage);
  static MinLiveEpochChanged? _defaultInstance;

  /// New min_live_epoch. Clients MAY delete K_ns of older epochs.
  @$pb.TagNumber(1)
  $core.int get minLiveEpoch => $_getIZ(0);
  @$pb.TagNumber(1)
  set minLiveEpoch($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasMinLiveEpoch() => $_has(0);
  @$pb.TagNumber(1)
  void clearMinLiveEpoch() => $_clearField(1);
}

/// (v1.2) Payload: namespace limits/options changed.
class NamespaceSettingsChanged extends $pb.GeneratedMessage {
  factory NamespaceSettingsChanged({
    $2.ServerLimits? limits,
    $2.NamespaceOptions? options,
  }) {
    final result = NamespaceSettingsChanged._();
    if (limits != null) result.limits = limits;
    if (options != null) result.options = options;
    return result;
  }

  NamespaceSettingsChanged._();

  factory NamespaceSettingsChanged.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      NamespaceSettingsChanged()..mergeFromBuffer(data, registry);
  factory NamespaceSettingsChanged.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      NamespaceSettingsChanged()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'NamespaceSettingsChanged',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: NamespaceSettingsChanged.$_createMessage)
    ..aOM<$2.ServerLimits>(1, _omitFieldNames ? '' : 'limits',
        subBuilder: $2.ServerLimits.$_createMessage)
    ..aOM<$2.NamespaceOptions>(2, _omitFieldNames ? '' : 'options',
        subBuilder: $2.NamespaceOptions.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  NamespaceSettingsChanged clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  NamespaceSettingsChanged copyWith(
          void Function(NamespaceSettingsChanged) updates) =>
      super.copyWith((message) => updates(message as NamespaceSettingsChanged))
          as NamespaceSettingsChanged;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use NamespaceSettingsChanged() / NamespaceSettingsChanged.new instead')
  static NamespaceSettingsChanged create() => NamespaceSettingsChanged._();
  static $pb.GeneratedMessage $_createMessage() => NamespaceSettingsChanged._();
  @$core.override
  NamespaceSettingsChanged createEmptyInstance() =>
      NamespaceSettingsChanged._();
  @$core.pragma('dart2js:noInline')
  static NamespaceSettingsChanged getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<NamespaceSettingsChanged>(
          NamespaceSettingsChanged.$_createMessage);
  static NamespaceSettingsChanged? _defaultInstance;

  /// New limits.
  @$pb.TagNumber(1)
  $2.ServerLimits get limits => $_getN(0);
  @$pb.TagNumber(1)
  set limits($2.ServerLimits value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasLimits() => $_has(0);
  @$pb.TagNumber(1)
  void clearLimits() => $_clearField(1);
  @$pb.TagNumber(1)
  $2.ServerLimits ensureLimits() => $_ensure(0);

  /// New options.
  @$pb.TagNumber(2)
  $2.NamespaceOptions get options => $_getN(1);
  @$pb.TagNumber(2)
  set options($2.NamespaceOptions value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasOptions() => $_has(1);
  @$pb.TagNumber(2)
  void clearOptions() => $_clearField(2);
  @$pb.TagNumber(2)
  $2.NamespaceOptions ensureOptions() => $_ensure(1);
}

const $core.bool _omitFieldNames =
    $core.bool.fromEnvironment('protobuf.omit_field_names');
const $core.bool _omitMessageNames =
    $core.bool.fromEnvironment('protobuf.omit_message_names');
