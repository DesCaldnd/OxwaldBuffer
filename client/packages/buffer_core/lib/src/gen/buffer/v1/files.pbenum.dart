// This is a generated file - do not edit.
//
// Generated from buffer/v1/files.proto.

// @dart = 3.3

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names
// ignore_for_file: curly_braces_in_flow_control_structures
// ignore_for_file: deprecated_member_use_from_same_package, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_relative_imports

import 'dart:core' as $core;

import 'package:protobuf/protobuf.dart' as $pb;

/// (v1.2) State of an upload.
class UploadState extends $pb.ProtobufEnum {
  /// Never sent.
  static const UploadState UPLOAD_STATE_UNSPECIFIED =
      UploadState._(0, _omitEnumNames ? '' : 'UPLOAD_STATE_UNSPECIFIED');

  /// Partial upload kept for resume; continue with UploadResume.
  static const UploadState UPLOAD_STATE_PARTIAL =
      UploadState._(1, _omitEnumNames ? '' : 'UPLOAD_STATE_PARTIAL');

  /// The file was committed (the UploadResponse may have been lost).
  static const UploadState UPLOAD_STATE_COMMITTED =
      UploadState._(2, _omitEnumNames ? '' : 'UPLOAD_STATE_COMMITTED');

  static const $core.List<UploadState> values = <UploadState>[
    UPLOAD_STATE_UNSPECIFIED,
    UPLOAD_STATE_PARTIAL,
    UPLOAD_STATE_COMMITTED,
  ];

  static final $core.List<UploadState?> _byValue =
      $pb.ProtobufEnum.$_initByValueList(values, 2);
  static UploadState? valueOf($core.int value) =>
      value < 0 || value >= _byValue.length ? null : _byValue[value];

  const UploadState._(super.value, super.name);
}

const $core.bool _omitEnumNames =
    $core.bool.fromEnvironment('protobuf.omit_enum_names');
