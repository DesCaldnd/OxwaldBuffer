// This is a generated file - do not edit.
//
// Generated from buffer/v1/lan.proto.

// @dart = 3.3

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names
// ignore_for_file: curly_braces_in_flow_control_structures
// ignore_for_file: deprecated_member_use_from_same_package, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_relative_imports

import 'dart:core' as $core;

import 'package:fixnum/fixnum.dart' as $fixnum;
import 'package:protobuf/protobuf.dart' as $pb;

import 'clips.pb.dart' as $0;
import 'lan.pbenum.dart';

export 'package:protobuf/protobuf.dart' show GeneratedMessageGenericExtensions;

export 'lan.pbenum.dart';

/// Plaintext of a UDP discovery beacon. On the wire it is sealed with
/// AES-256-GCM under the namespace beacon key (derived from proof_key), so
/// only members can read it or link beacons to a namespace / device.
class LanBeacon extends $pb.GeneratedMessage {
  factory LanBeacon({
    $core.String? deviceId,
    $core.int? tcpPort,
    $fixnum.Int64? sentAtMs,
    $core.bool? reply,
  }) {
    final result = LanBeacon._();
    if (deviceId != null) result.deviceId = deviceId;
    if (tcpPort != null) result.tcpPort = tcpPort;
    if (sentAtMs != null) result.sentAtMs = sentAtMs;
    if (reply != null) result.reply = reply;
    return result;
  }

  LanBeacon._();

  factory LanBeacon.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LanBeacon()..mergeFromBuffer(data, registry);
  factory LanBeacon.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LanBeacon()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'LanBeacon',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: LanBeacon.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'deviceId')
    ..aI(2, _omitFieldNames ? '' : 'tcpPort', fieldType: $pb.PbFieldType.OU3)
    ..aInt64(3, _omitFieldNames ? '' : 'sentAtMs')
    ..aOB(4, _omitFieldNames ? '' : 'reply')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LanBeacon clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LanBeacon copyWith(void Function(LanBeacon) updates) =>
      super.copyWith((message) => updates(message as LanBeacon)) as LanBeacon;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use LanBeacon() / LanBeacon.new instead')
  static LanBeacon create() => LanBeacon._();
  static $pb.GeneratedMessage $_createMessage() => LanBeacon._();
  @$core.override
  LanBeacon createEmptyInstance() => LanBeacon._();
  @$core.pragma('dart2js:noInline')
  static LanBeacon getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<LanBeacon>(LanBeacon.$_createMessage);
  static LanBeacon? _defaultInstance;

  /// Device announcing itself.
  @$pb.TagNumber(1)
  $core.String get deviceId => $_getSZ(0);
  @$pb.TagNumber(1)
  set deviceId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasDeviceId() => $_has(0);
  @$pb.TagNumber(1)
  void clearDeviceId() => $_clearField(1);

  /// TCP port of its clip receiver.
  @$pb.TagNumber(2)
  $core.int get tcpPort => $_getIZ(1);
  @$pb.TagNumber(2)
  set tcpPort($core.int value) => $_setUnsignedInt32(1, value);
  @$pb.TagNumber(2)
  $core.bool hasTcpPort() => $_has(1);
  @$pb.TagNumber(2)
  void clearTcpPort() => $_clearField(2);

  /// Sender wall clock, Unix milliseconds (stale beacons are ignored).
  @$pb.TagNumber(3)
  $fixnum.Int64 get sentAtMs => $_getI64(2);
  @$pb.TagNumber(3)
  set sentAtMs($fixnum.Int64 value) => $_setInt64(2, value);
  @$pb.TagNumber(3)
  $core.bool hasSentAtMs() => $_has(2);
  @$pb.TagNumber(3)
  void clearSentAtMs() => $_clearField(3);

  /// True for a unicast answer to a beacon (never answered again).
  @$pb.TagNumber(4)
  $core.bool get reply => $_getBF(3);
  @$pb.TagNumber(4)
  set reply($core.bool value) => $_setBool(3, value);
  @$pb.TagNumber(4)
  $core.bool hasReply() => $_has(3);
  @$pb.TagNumber(4)
  void clearReply() => $_clearField(4);
}

/// Handshake message (both directions, plaintext, MAC-protected with the
/// namespace hello key; spec/lan.md §3).
class LanHello extends $pb.GeneratedMessage {
  factory LanHello({
    $core.int? version,
    $core.String? deviceId,
    $core.List<$core.int>? staticPublicKey,
    $core.List<$core.int>? ephemeralPublicKey,
    $core.List<$core.int>? nonce,
    $core.List<$core.int>? mac,
  }) {
    final result = LanHello._();
    if (version != null) result.version = version;
    if (deviceId != null) result.deviceId = deviceId;
    if (staticPublicKey != null) result.staticPublicKey = staticPublicKey;
    if (ephemeralPublicKey != null)
      result.ephemeralPublicKey = ephemeralPublicKey;
    if (nonce != null) result.nonce = nonce;
    if (mac != null) result.mac = mac;
    return result;
  }

  LanHello._();

  factory LanHello.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LanHello()..mergeFromBuffer(data, registry);
  factory LanHello.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LanHello()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'LanHello',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: LanHello.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'version', fieldType: $pb.PbFieldType.OU3)
    ..aOS(2, _omitFieldNames ? '' : 'deviceId')
    ..a<$core.List<$core.int>>(
        3, _omitFieldNames ? '' : 'staticPublicKey', $pb.PbFieldType.OY)
    ..a<$core.List<$core.int>>(
        4, _omitFieldNames ? '' : 'ephemeralPublicKey', $pb.PbFieldType.OY)
    ..a<$core.List<$core.int>>(
        5, _omitFieldNames ? '' : 'nonce', $pb.PbFieldType.OY)
    ..a<$core.List<$core.int>>(
        6, _omitFieldNames ? '' : 'mac', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LanHello clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LanHello copyWith(void Function(LanHello) updates) =>
      super.copyWith((message) => updates(message as LanHello)) as LanHello;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use LanHello() / LanHello.new instead')
  static LanHello create() => LanHello._();
  static $pb.GeneratedMessage $_createMessage() => LanHello._();
  @$core.override
  LanHello createEmptyInstance() => LanHello._();
  @$core.pragma('dart2js:noInline')
  static LanHello getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<LanHello>(LanHello.$_createMessage);
  static LanHello? _defaultInstance;

  /// Protocol version (1).
  @$pb.TagNumber(1)
  $core.int get version => $_getIZ(0);
  @$pb.TagNumber(1)
  set version($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasVersion() => $_has(0);
  @$pb.TagNumber(1)
  void clearVersion() => $_clearField(1);

  /// Sender device.
  @$pb.TagNumber(2)
  $core.String get deviceId => $_getSZ(1);
  @$pb.TagNumber(2)
  set deviceId($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasDeviceId() => $_has(1);
  @$pb.TagNumber(2)
  void clearDeviceId() => $_clearField(2);

  /// The sender's registered X25519 device key (DeviceInfo.public_key).
  @$pb.TagNumber(3)
  $core.List<$core.int> get staticPublicKey => $_getN(2);
  @$pb.TagNumber(3)
  set staticPublicKey($core.List<$core.int> value) => $_setBytes(2, value);
  @$pb.TagNumber(3)
  $core.bool hasStaticPublicKey() => $_has(2);
  @$pb.TagNumber(3)
  void clearStaticPublicKey() => $_clearField(3);

  /// Fresh X25519 key for this connection.
  @$pb.TagNumber(4)
  $core.List<$core.int> get ephemeralPublicKey => $_getN(3);
  @$pb.TagNumber(4)
  set ephemeralPublicKey($core.List<$core.int> value) => $_setBytes(3, value);
  @$pb.TagNumber(4)
  $core.bool hasEphemeralPublicKey() => $_has(3);
  @$pb.TagNumber(4)
  void clearEphemeralPublicKey() => $_clearField(4);

  /// 32 random bytes.
  @$pb.TagNumber(5)
  $core.List<$core.int> get nonce => $_getN(4);
  @$pb.TagNumber(5)
  set nonce($core.List<$core.int> value) => $_setBytes(4, value);
  @$pb.TagNumber(5)
  $core.bool hasNonce() => $_has(4);
  @$pb.TagNumber(5)
  void clearNonce() => $_clearField(5);

  /// HMAC-SHA256(hello key, transcript) proving namespace membership.
  @$pb.TagNumber(6)
  $core.List<$core.int> get mac => $_getN(5);
  @$pb.TagNumber(6)
  set mac($core.List<$core.int> value) => $_setBytes(5, value);
  @$pb.TagNumber(6)
  $core.bool hasMac() => $_has(5);
  @$pb.TagNumber(6)
  void clearMac() => $_clearField(6);
}

/// Key confirmation after both hellos (plaintext).
class LanFinish extends $pb.GeneratedMessage {
  factory LanFinish({
    $core.List<$core.int>? mac,
  }) {
    final result = LanFinish._();
    if (mac != null) result.mac = mac;
    return result;
  }

  LanFinish._();

  factory LanFinish.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LanFinish()..mergeFromBuffer(data, registry);
  factory LanFinish.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LanFinish()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'LanFinish',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: LanFinish.$_createMessage)
    ..a<$core.List<$core.int>>(
        1, _omitFieldNames ? '' : 'mac', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LanFinish clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LanFinish copyWith(void Function(LanFinish) updates) =>
      super.copyWith((message) => updates(message as LanFinish)) as LanFinish;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use LanFinish() / LanFinish.new instead')
  static LanFinish create() => LanFinish._();
  static $pb.GeneratedMessage $_createMessage() => LanFinish._();
  @$core.override
  LanFinish createEmptyInstance() => LanFinish._();
  @$core.pragma('dart2js:noInline')
  static LanFinish getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<LanFinish>(LanFinish.$_createMessage);
  static LanFinish? _defaultInstance;

  /// HMAC-SHA256(confirm key, role ‖ transcript hash).
  @$pb.TagNumber(1)
  $core.List<$core.int> get mac => $_getN(0);
  @$pb.TagNumber(1)
  set mac($core.List<$core.int> value) => $_setBytes(0, value);
  @$pb.TagNumber(1)
  $core.bool hasMac() => $_has(0);
  @$pb.TagNumber(1)
  void clearMac() => $_clearField(1);
}

enum LanFrame_Msg { clip, end, ack, notSet }

/// Frame after the handshake. Every frame is sealed with AES-256-GCM under
/// the per-direction session key (nonce = 4 zero bytes ‖ uint64 counter).
class LanFrame extends $pb.GeneratedMessage {
  factory LanFrame({
    $0.FetchResponse? clip,
    LanClipEnd? end,
    LanAck? ack,
  }) {
    final result = LanFrame._();
    if (clip != null) result.clip = clip;
    if (end != null) result.end = end;
    if (ack != null) result.ack = ack;
    return result;
  }

  LanFrame._();

  factory LanFrame.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LanFrame()..mergeFromBuffer(data, registry);
  factory LanFrame.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LanFrame()..mergeFromJson(json, registry);

  static const $core.Map<$core.int, LanFrame_Msg> _LanFrame_MsgByTag = {
    1: LanFrame_Msg.clip,
    2: LanFrame_Msg.end,
    3: LanFrame_Msg.ack,
    0: LanFrame_Msg.notSet
  };
  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'LanFrame',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: LanFrame.$_createMessage)
    ..oo(0, [1, 2, 3])
    ..aOM<$0.FetchResponse>(1, _omitFieldNames ? '' : 'clip',
        subBuilder: $0.FetchResponse.$_createMessage)
    ..aOM<LanClipEnd>(2, _omitFieldNames ? '' : 'end',
        subBuilder: LanClipEnd.$_createMessage)
    ..aOM<LanAck>(3, _omitFieldNames ? '' : 'ack',
        subBuilder: LanAck.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LanFrame clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LanFrame copyWith(void Function(LanFrame) updates) =>
      super.copyWith((message) => updates(message as LanFrame)) as LanFrame;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use LanFrame() / LanFrame.new instead')
  static LanFrame create() => LanFrame._();
  static $pb.GeneratedMessage $_createMessage() => LanFrame._();
  @$core.override
  LanFrame createEmptyInstance() => LanFrame._();
  @$core.pragma('dart2js:noInline')
  static LanFrame getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<LanFrame>(LanFrame.$_createMessage);
  static LanFrame? _defaultInstance;

  @$pb.TagNumber(1)
  @$pb.TagNumber(2)
  @$pb.TagNumber(3)
  LanFrame_Msg whichMsg() => _LanFrame_MsgByTag[$_whichOneof(0)]!;
  @$pb.TagNumber(1)
  @$pb.TagNumber(2)
  @$pb.TagNumber(3)
  void clearMsg() => $_clearField($_whichOneof(0));

  /// The clip exactly as a Fetch stream: info (header + sender name),
  /// chunks in order, then the optional signature trailer.
  @$pb.TagNumber(1)
  $0.FetchResponse get clip => $_getN(0);
  @$pb.TagNumber(1)
  set clip($0.FetchResponse value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasClip() => $_has(0);
  @$pb.TagNumber(1)
  void clearClip() => $_clearField(1);
  @$pb.TagNumber(1)
  $0.FetchResponse ensureClip() => $_ensure(0);

  /// End of the clip stream (sender → receiver).
  @$pb.TagNumber(2)
  LanClipEnd get end => $_getN(1);
  @$pb.TagNumber(2)
  set end(LanClipEnd value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasEnd() => $_has(1);
  @$pb.TagNumber(2)
  void clearEnd() => $_clearField(2);
  @$pb.TagNumber(2)
  LanClipEnd ensureEnd() => $_ensure(1);

  /// Receiver → sender result.
  @$pb.TagNumber(3)
  LanAck get ack => $_getN(2);
  @$pb.TagNumber(3)
  set ack(LanAck value) => $_setField(3, value);
  @$pb.TagNumber(3)
  $core.bool hasAck() => $_has(2);
  @$pb.TagNumber(3)
  void clearAck() => $_clearField(3);
  @$pb.TagNumber(3)
  LanAck ensureAck() => $_ensure(2);
}

class LanClipEnd extends $pb.GeneratedMessage {
  factory LanClipEnd() => LanClipEnd._();

  LanClipEnd._();

  factory LanClipEnd.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LanClipEnd()..mergeFromBuffer(data, registry);
  factory LanClipEnd.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LanClipEnd()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'LanClipEnd',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: LanClipEnd.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LanClipEnd clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LanClipEnd copyWith(void Function(LanClipEnd) updates) =>
      super.copyWith((message) => updates(message as LanClipEnd)) as LanClipEnd;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use LanClipEnd() / LanClipEnd.new instead')
  static LanClipEnd create() => LanClipEnd._();
  static $pb.GeneratedMessage $_createMessage() => LanClipEnd._();
  @$core.override
  LanClipEnd createEmptyInstance() => LanClipEnd._();
  @$core.pragma('dart2js:noInline')
  static LanClipEnd getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<LanClipEnd>(LanClipEnd.$_createMessage);
  static LanClipEnd? _defaultInstance;
}

class LanAck extends $pb.GeneratedMessage {
  factory LanAck({
    LanAckStatus? status,
  }) {
    final result = LanAck._();
    if (status != null) result.status = status;
    return result;
  }

  LanAck._();

  factory LanAck.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LanAck()..mergeFromBuffer(data, registry);
  factory LanAck.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LanAck()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'LanAck',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: LanAck.$_createMessage)
    ..aE<LanAckStatus>(1, _omitFieldNames ? '' : 'status',
        enumValues: LanAckStatus.values)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LanAck clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LanAck copyWith(void Function(LanAck) updates) =>
      super.copyWith((message) => updates(message as LanAck)) as LanAck;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use LanAck() / LanAck.new instead')
  static LanAck create() => LanAck._();
  static $pb.GeneratedMessage $_createMessage() => LanAck._();
  @$core.override
  LanAck createEmptyInstance() => LanAck._();
  @$core.pragma('dart2js:noInline')
  static LanAck getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<LanAck>(LanAck.$_createMessage);
  static LanAck? _defaultInstance;

  @$pb.TagNumber(1)
  LanAckStatus get status => $_getN(0);
  @$pb.TagNumber(1)
  set status(LanAckStatus value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasStatus() => $_has(0);
  @$pb.TagNumber(1)
  void clearStatus() => $_clearField(1);
}

const $core.bool _omitFieldNames =
    $core.bool.fromEnvironment('protobuf.omit_field_names');
const $core.bool _omitMessageNames =
    $core.bool.fromEnvironment('protobuf.omit_message_names');
