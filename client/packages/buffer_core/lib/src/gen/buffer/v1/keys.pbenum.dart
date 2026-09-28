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

/// Why a key epoch was created.
class EpochReason extends $pb.ProtobufEnum {
  /// Unknown / not specified by the client (treated as MANUAL).
  static const EpochReason EPOCH_REASON_UNSPECIFIED =
      EpochReason._(0, _omitEnumNames ? '' : 'EPOCH_REASON_UNSPECIFIED');

  /// First epoch of the namespace (epoch 1).
  static const EpochReason EPOCH_REASON_INITIAL =
      EpochReason._(1, _omitEnumNames ? '' : 'EPOCH_REASON_INITIAL');

  /// Rotation after a device was revoked.
  static const EpochReason EPOCH_REASON_DEVICE_REVOKED =
      EpochReason._(2, _omitEnumNames ? '' : 'EPOCH_REASON_DEVICE_REVOKED');

  /// Rotation after the namespace password changed.
  static const EpochReason EPOCH_REASON_PASSWORD_CHANGED =
      EpochReason._(3, _omitEnumNames ? '' : 'EPOCH_REASON_PASSWORD_CHANGED');

  /// Rotation requested by a user ("Change key" button on S10).
  static const EpochReason EPOCH_REASON_MANUAL =
      EpochReason._(4, _omitEnumNames ? '' : 'EPOCH_REASON_MANUAL');

  /// (v1.2) Automatic rotation because the current epoch is older than
  /// NamespaceOptions.key_rotation_days.
  static const EpochReason EPOCH_REASON_SCHEDULED =
      EpochReason._(5, _omitEnumNames ? '' : 'EPOCH_REASON_SCHEDULED');

  static const $core.List<EpochReason> values = <EpochReason>[
    EPOCH_REASON_UNSPECIFIED,
    EPOCH_REASON_INITIAL,
    EPOCH_REASON_DEVICE_REVOKED,
    EPOCH_REASON_PASSWORD_CHANGED,
    EPOCH_REASON_MANUAL,
    EPOCH_REASON_SCHEDULED,
  ];

  static final $core.List<EpochReason?> _byValue =
      $pb.ProtobufEnum.$_initByValueList(values, 5);
  static EpochReason? valueOf($core.int value) =>
      value < 0 || value >= _byValue.length ? null : _byValue[value];

  const EpochReason._(super.value, super.name);
}

const $core.bool _omitEnumNames =
    $core.bool.fromEnvironment('protobuf.omit_enum_names');
