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
import 'files.pb.dart' as $1;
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

enum LanFrame_Msg { clip, end, ack, fileAnnounce, fileRequest, file, notSet }

/// Frame after the handshake. Every frame is sealed with AES-256-GCM under
/// the per-direction session key (nonce = 4 zero bytes ‖ uint64 counter).
/// The first frame of the connecting side selects the operation: `clip`
/// (clip delivery), `file_announce` or `file_request`.
class LanFrame extends $pb.GeneratedMessage {
  factory LanFrame({
    $0.FetchResponse? clip,
    LanClipEnd? end,
    LanAck? ack,
    LanFileAnnounce? fileAnnounce,
    LanFileRequest? fileRequest,
    $1.DownloadResponse? file,
  }) {
    final result = LanFrame._();
    if (clip != null) result.clip = clip;
    if (end != null) result.end = end;
    if (ack != null) result.ack = ack;
    if (fileAnnounce != null) result.fileAnnounce = fileAnnounce;
    if (fileRequest != null) result.fileRequest = fileRequest;
    if (file != null) result.file = file;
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
    4: LanFrame_Msg.fileAnnounce,
    5: LanFrame_Msg.fileRequest,
    6: LanFrame_Msg.file,
    0: LanFrame_Msg.notSet
  };
  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'LanFrame',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: LanFrame.$_createMessage)
    ..oo(0, [1, 2, 3, 4, 5, 6])
    ..aOM<$0.FetchResponse>(1, _omitFieldNames ? '' : 'clip',
        subBuilder: $0.FetchResponse.$_createMessage)
    ..aOM<LanClipEnd>(2, _omitFieldNames ? '' : 'end',
        subBuilder: LanClipEnd.$_createMessage)
    ..aOM<LanAck>(3, _omitFieldNames ? '' : 'ack',
        subBuilder: LanAck.$_createMessage)
    ..aOM<LanFileAnnounce>(4, _omitFieldNames ? '' : 'fileAnnounce',
        subBuilder: LanFileAnnounce.$_createMessage)
    ..aOM<LanFileRequest>(5, _omitFieldNames ? '' : 'fileRequest',
        subBuilder: LanFileRequest.$_createMessage)
    ..aOM<$1.DownloadResponse>(6, _omitFieldNames ? '' : 'file',
        subBuilder: $1.DownloadResponse.$_createMessage)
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
  @$pb.TagNumber(4)
  @$pb.TagNumber(5)
  @$pb.TagNumber(6)
  LanFrame_Msg whichMsg() => _LanFrame_MsgByTag[$_whichOneof(0)]!;
  @$pb.TagNumber(1)
  @$pb.TagNumber(2)
  @$pb.TagNumber(3)
  @$pb.TagNumber(4)
  @$pb.TagNumber(5)
  @$pb.TagNumber(6)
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

  /// End of a clip stream (connecting side → receiver) or of a file
  /// stream (holder → requester).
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

  /// Result of a clip delivery / file announcement, or the refusal of a
  /// file request (NOT_FOUND, BUSY, REJECTED).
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

  /// A file the connecting device just started uploading (answered with
  /// `ack`).
  @$pb.TagNumber(4)
  LanFileAnnounce get fileAnnounce => $_getN(3);
  @$pb.TagNumber(4)
  set fileAnnounce(LanFileAnnounce value) => $_setField(4, value);
  @$pb.TagNumber(4)
  $core.bool hasFileAnnounce() => $_has(3);
  @$pb.TagNumber(4)
  void clearFileAnnounce() => $_clearField(4);
  @$pb.TagNumber(4)
  LanFileAnnounce ensureFileAnnounce() => $_ensure(3);

  /// "Have file X? Send chunks from N": answered with `file` frames
  /// followed by `end`, or with a single `ack`.
  @$pb.TagNumber(5)
  LanFileRequest get fileRequest => $_getN(4);
  @$pb.TagNumber(5)
  set fileRequest(LanFileRequest value) => $_setField(5, value);
  @$pb.TagNumber(5)
  $core.bool hasFileRequest() => $_has(4);
  @$pb.TagNumber(5)
  void clearFileRequest() => $_clearField(5);
  @$pb.TagNumber(5)
  LanFileRequest ensureFileRequest() => $_ensure(4);

  /// The file exactly as a Download stream: info, chunks from from_chunk
  /// in order, then the signature trailer if the holder has it.
  @$pb.TagNumber(6)
  $1.DownloadResponse get file => $_getN(5);
  @$pb.TagNumber(6)
  set file($1.DownloadResponse value) => $_setField(6, value);
  @$pb.TagNumber(6)
  $core.bool hasFile() => $_has(5);
  @$pb.TagNumber(6)
  void clearFile() => $_clearField(6);
  @$pb.TagNumber(6)
  $1.DownloadResponse ensureFile() => $_ensure(5);
}

/// A new file of the files feed, announced by its uploader before (or
/// without) the server's FileAdded: the header exactly as uploaded (incl.
/// meta_nonce / encrypted_meta) plus the sender's display name / platform
/// (not authenticated) and `signed` (a signature trailer will follow the
/// chunks). Server fields (received_at, expires_at) are not set.
class LanFileAnnounce extends $pb.GeneratedMessage {
  factory LanFileAnnounce({
    $1.FileInfo? info,
  }) {
    final result = LanFileAnnounce._();
    if (info != null) result.info = info;
    return result;
  }

  LanFileAnnounce._();

  factory LanFileAnnounce.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LanFileAnnounce()..mergeFromBuffer(data, registry);
  factory LanFileAnnounce.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LanFileAnnounce()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'LanFileAnnounce',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: LanFileAnnounce.$_createMessage)
    ..aOM<$1.FileInfo>(1, _omitFieldNames ? '' : 'info',
        subBuilder: $1.FileInfo.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LanFileAnnounce clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LanFileAnnounce copyWith(void Function(LanFileAnnounce) updates) =>
      super.copyWith((message) => updates(message as LanFileAnnounce))
          as LanFileAnnounce;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use LanFileAnnounce() / LanFileAnnounce.new instead')
  static LanFileAnnounce create() => LanFileAnnounce._();
  static $pb.GeneratedMessage $_createMessage() => LanFileAnnounce._();
  @$core.override
  LanFileAnnounce createEmptyInstance() => LanFileAnnounce._();
  @$core.pragma('dart2js:noInline')
  static LanFileAnnounce getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<LanFileAnnounce>(
          LanFileAnnounce.$_createMessage);
  static LanFileAnnounce? _defaultInstance;

  @$pb.TagNumber(1)
  $1.FileInfo get info => $_getN(0);
  @$pb.TagNumber(1)
  set info($1.FileInfo value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasInfo() => $_has(0);
  @$pb.TagNumber(1)
  void clearInfo() => $_clearField(1);
  @$pb.TagNumber(1)
  $1.FileInfo ensureInfo() => $_ensure(0);
}

/// Download request to a nearby device holding a copy of a file (its
/// uploader, or a device that downloaded it). The holder re-encrypts its
/// local plaintext copy with the file header and sends nothing unless the
/// whole re-encryption matches the authenticated chunks hash
/// (spec/lan.md §8.2).
class LanFileRequest extends $pb.GeneratedMessage {
  factory LanFileRequest({
    $core.String? fileId,
    $core.int? fromChunk,
  }) {
    final result = LanFileRequest._();
    if (fileId != null) result.fileId = fileId;
    if (fromChunk != null) result.fromChunk = fromChunk;
    return result;
  }

  LanFileRequest._();

  factory LanFileRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LanFileRequest()..mergeFromBuffer(data, registry);
  factory LanFileRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LanFileRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'LanFileRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'buffer.v1'),
      createEmptyInstance: LanFileRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'fileId')
    ..aI(2, _omitFieldNames ? '' : 'fromChunk', fieldType: $pb.PbFieldType.OU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LanFileRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LanFileRequest copyWith(void Function(LanFileRequest) updates) =>
      super.copyWith((message) => updates(message as LanFileRequest))
          as LanFileRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use LanFileRequest() / LanFileRequest.new instead')
  static LanFileRequest create() => LanFileRequest._();
  static $pb.GeneratedMessage $_createMessage() => LanFileRequest._();
  @$core.override
  LanFileRequest createEmptyInstance() => LanFileRequest._();
  @$core.pragma('dart2js:noInline')
  static LanFileRequest getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<LanFileRequest>(
          LanFileRequest.$_createMessage);
  static LanFileRequest? _defaultInstance;

  /// File to download.
  @$pb.TagNumber(1)
  $core.String get fileId => $_getSZ(0);
  @$pb.TagNumber(1)
  set fileId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasFileId() => $_has(0);
  @$pb.TagNumber(1)
  void clearFileId() => $_clearField(1);

  /// First chunk to send (resume).
  @$pb.TagNumber(2)
  $core.int get fromChunk => $_getIZ(1);
  @$pb.TagNumber(2)
  set fromChunk($core.int value) => $_setUnsignedInt32(1, value);
  @$pb.TagNumber(2)
  $core.bool hasFromChunk() => $_has(1);
  @$pb.TagNumber(2)
  void clearFromChunk() => $_clearField(2);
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
