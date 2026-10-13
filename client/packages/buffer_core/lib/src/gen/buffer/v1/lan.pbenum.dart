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

import 'package:protobuf/protobuf.dart' as $pb;

/// Result of a delivered clip.
class LanAckStatus extends $pb.ProtobufEnum {
  static const LanAckStatus LAN_ACK_STATUS_UNSPECIFIED =
      LanAckStatus._(0, _omitEnumNames ? '' : 'LAN_ACK_STATUS_UNSPECIFIED');

  /// Validated and stored (new clip).
  static const LanAckStatus LAN_ACK_STATUS_ACCEPTED =
      LanAckStatus._(1, _omitEnumNames ? '' : 'LAN_ACK_STATUS_ACCEPTED');

  /// Already known (e.g. delivered by the server first).
  static const LanAckStatus LAN_ACK_STATUS_DUPLICATE =
      LanAckStatus._(2, _omitEnumNames ? '' : 'LAN_ACK_STATUS_DUPLICATE');

  /// Failed validation (signature, decryption, limits, age …), or an
  /// operation the receiver does not support (older peers answer every
  /// file operation this way).
  static const LanAckStatus LAN_ACK_STATUS_REJECTED =
      LanAckStatus._(3, _omitEnumNames ? '' : 'LAN_ACK_STATUS_REJECTED');

  /// File request: the peer holds no verified local copy of the file.
  static const LanAckStatus LAN_ACK_STATUS_NOT_FOUND =
      LanAckStatus._(4, _omitEnumNames ? '' : 'LAN_ACK_STATUS_NOT_FOUND');

  /// File request: the peer serves too many downloads right now.
  static const LanAckStatus LAN_ACK_STATUS_BUSY =
      LanAckStatus._(5, _omitEnumNames ? '' : 'LAN_ACK_STATUS_BUSY');

  static const $core.List<LanAckStatus> values = <LanAckStatus>[
    LAN_ACK_STATUS_UNSPECIFIED,
    LAN_ACK_STATUS_ACCEPTED,
    LAN_ACK_STATUS_DUPLICATE,
    LAN_ACK_STATUS_REJECTED,
    LAN_ACK_STATUS_NOT_FOUND,
    LAN_ACK_STATUS_BUSY,
  ];

  static final $core.List<LanAckStatus?> _byValue =
      $pb.ProtobufEnum.$_initByValueList(values, 5);
  static LanAckStatus? valueOf($core.int value) =>
      value < 0 || value >= _byValue.length ? null : _byValue[value];

  const LanAckStatus._(super.value, super.name);
}

const $core.bool _omitEnumNames =
    $core.bool.fromEnvironment('protobuf.omit_enum_names');
