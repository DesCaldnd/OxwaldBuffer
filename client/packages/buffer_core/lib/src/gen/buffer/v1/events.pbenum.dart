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

import 'package:protobuf/protobuf.dart' as $pb;

/// Why a clip disappeared.
class ClipDeletedReason extends $pb.ProtobufEnum {
  /// Unknown.
  static const ClipDeletedReason CLIP_DELETED_REASON_UNSPECIFIED =
      ClipDeletedReason._(
          0, _omitEnumNames ? '' : 'CLIP_DELETED_REASON_UNSPECIFIED');

  /// A member called DeleteClip.
  static const ClipDeletedReason CLIP_DELETED_REASON_USER =
      ClipDeletedReason._(1, _omitEnumNames ? '' : 'CLIP_DELETED_REASON_USER');

  /// Older than limits.clip_ttl_hours.
  static const ClipDeletedReason CLIP_DELETED_REASON_EXPIRED =
      ClipDeletedReason._(
          2, _omitEnumNames ? '' : 'CLIP_DELETED_REASON_EXPIRED');

  /// Pushed out of the history by limits.history_size.
  static const ClipDeletedReason CLIP_DELETED_REASON_EVICTED =
      ClipDeletedReason._(
          3, _omitEnumNames ? '' : 'CLIP_DELETED_REASON_EVICTED');

  /// (v1.2) A sensitive clip reached received_at + sensitive_ttl_seconds.
  static const ClipDeletedReason CLIP_DELETED_REASON_SENSITIVE_EXPIRED =
      ClipDeletedReason._(
          4, _omitEnumNames ? '' : 'CLIP_DELETED_REASON_SENSITIVE_EXPIRED');

  static const $core.List<ClipDeletedReason> values = <ClipDeletedReason>[
    CLIP_DELETED_REASON_UNSPECIFIED,
    CLIP_DELETED_REASON_USER,
    CLIP_DELETED_REASON_EXPIRED,
    CLIP_DELETED_REASON_EVICTED,
    CLIP_DELETED_REASON_SENSITIVE_EXPIRED,
  ];

  static final $core.List<ClipDeletedReason?> _byValue =
      $pb.ProtobufEnum.$_initByValueList(values, 4);
  static ClipDeletedReason? valueOf($core.int value) =>
      value < 0 || value >= _byValue.length ? null : _byValue[value];

  const ClipDeletedReason._(super.value, super.name);
}

/// Why a file disappeared.
class FileDeletedReason extends $pb.ProtobufEnum {
  /// Unknown.
  static const FileDeletedReason FILE_DELETED_REASON_UNSPECIFIED =
      FileDeletedReason._(
          0, _omitEnumNames ? '' : 'FILE_DELETED_REASON_UNSPECIFIED');

  /// A member called DeleteFile.
  static const FileDeletedReason FILE_DELETED_REASON_USER =
      FileDeletedReason._(1, _omitEnumNames ? '' : 'FILE_DELETED_REASON_USER');

  /// Older than limits.file_ttl_hours (TTL janitor).
  static const FileDeletedReason FILE_DELETED_REASON_TTL =
      FileDeletedReason._(2, _omitEnumNames ? '' : 'FILE_DELETED_REASON_TTL');

  /// The namespace was removed from the server config and its data purged.
  static const FileDeletedReason FILE_DELETED_REASON_NAMESPACE_REMOVED =
      FileDeletedReason._(
          3, _omitEnumNames ? '' : 'FILE_DELETED_REASON_NAMESPACE_REMOVED');

  static const $core.List<FileDeletedReason> values = <FileDeletedReason>[
    FILE_DELETED_REASON_UNSPECIFIED,
    FILE_DELETED_REASON_USER,
    FILE_DELETED_REASON_TTL,
    FILE_DELETED_REASON_NAMESPACE_REMOVED,
  ];

  static final $core.List<FileDeletedReason?> _byValue =
      $pb.ProtobufEnum.$_initByValueList(values, 3);
  static FileDeletedReason? valueOf($core.int value) =>
      value < 0 || value >= _byValue.length ? null : _byValue[value];

  const FileDeletedReason._(super.value, super.name);
}

/// Why a session was invalidated.
class SessionInvalidatedReason extends $pb.ProtobufEnum {
  /// Unknown.
  static const SessionInvalidatedReason SESSION_INVALIDATED_REASON_UNSPECIFIED =
      SessionInvalidatedReason._(
          0, _omitEnumNames ? '' : 'SESSION_INVALIDATED_REASON_UNSPECIFIED');

  /// The namespace password changed in the server config (UI: "Пароль
  /// неймспейса изменён").
  static const SessionInvalidatedReason
      SESSION_INVALIDATED_REASON_PASSWORD_CHANGED = SessionInvalidatedReason._(
          1,
          _omitEnumNames ? '' : 'SESSION_INVALIDATED_REASON_PASSWORD_CHANGED');

  /// A used refresh token was presented again; the whole family was revoked
  /// (UI: "Сессия завершена из соображений безопасности").
  static const SessionInvalidatedReason
      SESSION_INVALIDATED_REASON_REFRESH_TOKEN_REUSED =
      SessionInvalidatedReason._(
          2,
          _omitEnumNames
              ? ''
              : 'SESSION_INVALIDATED_REASON_REFRESH_TOKEN_REUSED');

  /// The namespace was removed from the server config.
  static const SessionInvalidatedReason
      SESSION_INVALIDATED_REASON_NAMESPACE_REMOVED = SessionInvalidatedReason._(
          3,
          _omitEnumNames ? '' : 'SESSION_INVALIDATED_REASON_NAMESPACE_REMOVED');

  /// The device logged out (e.g. another stream of the same device).
  static const SessionInvalidatedReason SESSION_INVALIDATED_REASON_LOGGED_OUT =
      SessionInvalidatedReason._(
          4, _omitEnumNames ? '' : 'SESSION_INVALIDATED_REASON_LOGGED_OUT');

  /// The device logged in again elsewhere with the same device_id, which
  /// revoked this token family.
  static const SessionInvalidatedReason SESSION_INVALIDATED_REASON_SUPERSEDED =
      SessionInvalidatedReason._(
          5, _omitEnumNames ? '' : 'SESSION_INVALIDATED_REASON_SUPERSEDED');

  static const $core.List<SessionInvalidatedReason> values =
      <SessionInvalidatedReason>[
    SESSION_INVALIDATED_REASON_UNSPECIFIED,
    SESSION_INVALIDATED_REASON_PASSWORD_CHANGED,
    SESSION_INVALIDATED_REASON_REFRESH_TOKEN_REUSED,
    SESSION_INVALIDATED_REASON_NAMESPACE_REMOVED,
    SESSION_INVALIDATED_REASON_LOGGED_OUT,
    SESSION_INVALIDATED_REASON_SUPERSEDED,
  ];

  static final $core.List<SessionInvalidatedReason?> _byValue =
      $pb.ProtobufEnum.$_initByValueList(values, 5);
  static SessionInvalidatedReason? valueOf($core.int value) =>
      value < 0 || value >= _byValue.length ? null : _byValue[value];

  const SessionInvalidatedReason._(super.value, super.name);
}

const $core.bool _omitEnumNames =
    $core.bool.fromEnvironment('protobuf.omit_enum_names');
