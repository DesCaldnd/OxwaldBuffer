// This is a generated file - do not edit.
//
// Generated from buffer/v1/errors.proto.

// @dart = 3.3

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names
// ignore_for_file: curly_braces_in_flow_control_structures
// ignore_for_file: deprecated_member_use_from_same_package, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_relative_imports

import 'dart:core' as $core;

import 'package:protobuf/protobuf.dart' as $pb;

/// Reason carried in google.rpc.ErrorInfo.reason.
class ErrorReason extends $pb.ProtobufEnum {
  /// Never sent.
  static const ErrorReason ERROR_REASON_UNSPECIFIED =
      ErrorReason._(0, _omitEnumNames ? '' : 'ERROR_REASON_UNSPECIFIED');

  /// [UNAUTHENTICATED] Login: unknown namespace OR wrong auth_secret. The two
  /// cases are indistinguishable by design (same code, reason, message, timing).
  static const ErrorReason ERROR_REASON_INVALID_CREDENTIALS = ErrorReason._(
      1, _omitEnumNames ? '' : 'ERROR_REASON_INVALID_CREDENTIALS');

  /// [UNAUTHENTICATED] No `authorization: Bearer` metadata on an
  /// authenticated RPC.
  static const ErrorReason ERROR_REASON_TOKEN_MISSING =
      ErrorReason._(2, _omitEnumNames ? '' : 'ERROR_REASON_TOKEN_MISSING');

  /// [UNAUTHENTICATED] Access token malformed, bad signature, wrong issuer or
  /// unknown device. Client: try Refresh once, else log in again.
  static const ErrorReason ERROR_REASON_TOKEN_INVALID =
      ErrorReason._(3, _omitEnumNames ? '' : 'ERROR_REASON_TOKEN_INVALID');

  /// [UNAUTHENTICATED] Access token expired (also used to close Subscribe
  /// streams at token expiry). Client: Refresh (singleflight) and retry.
  static const ErrorReason ERROR_REASON_TOKEN_EXPIRED =
      ErrorReason._(4, _omitEnumNames ? '' : 'ERROR_REASON_TOKEN_EXPIRED');

  /// [UNAUTHENTICATED] Refresh: unknown, expired or revoked refresh token.
  /// Client: password login required (S13).
  static const ErrorReason ERROR_REASON_REFRESH_TOKEN_INVALID = ErrorReason._(
      5, _omitEnumNames ? '' : 'ERROR_REASON_REFRESH_TOKEN_INVALID');

  /// [UNAUTHENTICATED] Refresh: token was already used; the whole family is
  /// now revoked. Client: S13 "session ended for security reasons".
  static const ErrorReason ERROR_REASON_REFRESH_TOKEN_REUSED = ErrorReason._(
      6, _omitEnumNames ? '' : 'ERROR_REASON_REFRESH_TOKEN_REUSED');

  /// [UNAUTHENTICATED] Token's pwv does not match the current namespace
  /// password (password changed). Client: S13 "password changed".
  static const ErrorReason ERROR_REASON_PASSWORD_CHANGED =
      ErrorReason._(7, _omitEnumNames ? '' : 'ERROR_REASON_PASSWORD_CHANGED');

  /// [UNAUTHENTICATED] The token's family was revoked by Logout or superseded
  /// by a newer Login of the same device. Client: password login required.
  static const ErrorReason ERROR_REASON_SESSION_REVOKED =
      ErrorReason._(8, _omitEnumNames ? '' : 'ERROR_REASON_SESSION_REVOKED');

  /// [UNAUTHENTICATED] The namespace no longer exists in the server config.
  static const ErrorReason ERROR_REASON_NAMESPACE_REMOVED =
      ErrorReason._(9, _omitEnumNames ? '' : 'ERROR_REASON_NAMESPACE_REMOVED');

  /// [PERMISSION_DENIED] The calling device (or the device_id in Login) is
  /// revoked. Client: wipe namespace keys, require a fresh device identity.
  static const ErrorReason ERROR_REASON_DEVICE_REVOKED =
      ErrorReason._(20, _omitEnumNames ? '' : 'ERROR_REASON_DEVICE_REVOKED');

  /// [PERMISSION_DENIED] Envelope/clip sender_device_id is not the caller, or
  /// the operation targets another namespace.
  static const ErrorReason ERROR_REASON_SENDER_MISMATCH =
      ErrorReason._(21, _omitEnumNames ? '' : 'ERROR_REASON_SENDER_MISMATCH');

  /// [RESOURCE_EXHAUSTED] Too many attempts (Login per IP / per namespace,
  /// RequestKey, ...). metadata: "retry_after_seconds".
  static const ErrorReason ERROR_REASON_RATE_LIMITED =
      ErrorReason._(30, _omitEnumNames ? '' : 'ERROR_REASON_RATE_LIMITED');

  /// [RESOURCE_EXHAUSTED] Clip plaintext_size exceeds the limit for its kind.
  /// metadata: "max_bytes", "kind" ("text" | "image" | "opaque" (v1.2)).
  static const ErrorReason ERROR_REASON_CLIP_TOO_LARGE =
      ErrorReason._(31, _omitEnumNames ? '' : 'ERROR_REASON_CLIP_TOO_LARGE');

  /// [RESOURCE_EXHAUSTED] Login of a new device would exceed
  /// limits.max_devices_per_namespace. metadata: "max_devices".
  static const ErrorReason ERROR_REASON_TOO_MANY_DEVICES =
      ErrorReason._(32, _omitEnumNames ? '' : 'ERROR_REASON_TOO_MANY_DEVICES');

  /// [RESOURCE_EXHAUSTED] FileHeader.plaintext_size exceeds
  /// limits.max_file_mb. metadata: "max_bytes". (v1.1)
  static const ErrorReason ERROR_REASON_FILE_TOO_LARGE =
      ErrorReason._(33, _omitEnumNames ? '' : 'ERROR_REASON_FILE_TOO_LARGE');

  /// [RESOURCE_EXHAUSTED] Upload would exceed limits.files_quota_mb of the
  /// namespace (no automatic eviction). metadata: "quota_bytes",
  /// "used_bytes". (v1.1)
  static const ErrorReason ERROR_REASON_FILES_QUOTA_EXCEEDED = ErrorReason._(
      34, _omitEnumNames ? '' : 'ERROR_REASON_FILES_QUOTA_EXCEEDED');

  /// [RESOURCE_EXHAUSTED] The server's disk for this file is (nearly) full:
  /// upload rejected at header time (free space below plaintext size + the
  /// server's reserve) or aborted by ENOSPC while writing. Not the client's
  /// quota; retry later or with a smaller file. (v1.1)
  static const ErrorReason ERROR_REASON_STORAGE_FULL =
      ErrorReason._(35, _omitEnumNames ? '' : 'ERROR_REASON_STORAGE_FULL');

  /// [RESOURCE_EXHAUSTED] PinClip would exceed limits.max_pinned.
  /// metadata: "max_pinned". (v1.2)
  static const ErrorReason ERROR_REASON_TOO_MANY_PINNED =
      ErrorReason._(36, _omitEnumNames ? '' : 'ERROR_REASON_TOO_MANY_PINNED');

  /// [FAILED_PRECONDITION] Push with header.epoch != current epoch.
  /// metadata: "current_epoch". Client: obtain the current key and re-encrypt.
  static const ErrorReason ERROR_REASON_STALE_EPOCH =
      ErrorReason._(40, _omitEnumNames ? '' : 'ERROR_REASON_STALE_EPOCH');

  /// [FAILED_PRECONDITION] Push while the namespace has no epoch yet.
  static const ErrorReason ERROR_REASON_NO_EPOCH =
      ErrorReason._(41, _omitEnumNames ? '' : 'ERROR_REASON_NO_EPOCH');

  /// [ALREADY_EXISTS] CreateEpoch lost the race: request.epoch already exists.
  /// metadata: "current_epoch". Client: wait for an envelope.
  static const ErrorReason ERROR_REASON_EPOCH_ALREADY_EXISTS = ErrorReason._(
      42, _omitEnumNames ? '' : 'ERROR_REASON_EPOCH_ALREADY_EXISTS');

  /// [FAILED_PRECONDITION] CreateEpoch with epoch != current_epoch + 1 (and
  /// != current_epoch). metadata: "current_epoch".
  static const ErrorReason ERROR_REASON_EPOCH_NOT_NEXT =
      ErrorReason._(43, _omitEnumNames ? '' : 'ERROR_REASON_EPOCH_NOT_NEXT');

  /// [FAILED_PRECONDITION] Client protocol_version not supported.
  /// metadata: "server_protocol_version".
  static const ErrorReason ERROR_REASON_UNSUPPORTED_PROTOCOL_VERSION =
      ErrorReason._(44,
          _omitEnumNames ? '' : 'ERROR_REASON_UNSUPPORTED_PROTOCOL_VERSION');

  /// [ALREADY_EXISTS] Login with a device_id that exists with another
  /// public_key. Client: generate a new device_id and key pair.
  static const ErrorReason ERROR_REASON_DEVICE_ID_CONFLICT = ErrorReason._(
      45, _omitEnumNames ? '' : 'ERROR_REASON_DEVICE_ID_CONFLICT');

  /// [ALREADY_EXISTS] Push with a clip_id that already exists.
  static const ErrorReason ERROR_REASON_CLIP_ALREADY_EXISTS = ErrorReason._(
      46, _omitEnumNames ? '' : 'ERROR_REASON_CLIP_ALREADY_EXISTS');

  /// [ALREADY_EXISTS] Upload with a file_id that already exists. (v1.1)
  static const ErrorReason ERROR_REASON_FILE_ALREADY_EXISTS = ErrorReason._(
      47, _omitEnumNames ? '' : 'ERROR_REASON_FILE_ALREADY_EXISTS');

  /// [FAILED_PRECONDITION] Push of a TEXT/IMAGE clip into a namespace with
  /// hide_metadata = true. Client: push as CLIP_KIND_OPAQUE. (v1.2)
  static const ErrorReason ERROR_REASON_OPAQUE_REQUIRED =
      ErrorReason._(48, _omitEnumNames ? '' : 'ERROR_REASON_OPAQUE_REQUIRED');

  /// [FAILED_PRECONDITION] UploadResume.from_chunk != the server's
  /// next_chunk. metadata: "next_chunk". Client: resume from next_chunk.
  /// (v1.2)
  static const ErrorReason ERROR_REASON_UPLOAD_OFFSET_MISMATCH = ErrorReason._(
      49, _omitEnumNames ? '' : 'ERROR_REASON_UPLOAD_OFFSET_MISMATCH');

  /// [NOT_FOUND] Clip id unknown (or history empty for Fetch with empty id).
  static const ErrorReason ERROR_REASON_CLIP_NOT_FOUND =
      ErrorReason._(50, _omitEnumNames ? '' : 'ERROR_REASON_CLIP_NOT_FOUND');

  /// [NOT_FOUND] Device id unknown in the caller's namespace.
  static const ErrorReason ERROR_REASON_DEVICE_NOT_FOUND =
      ErrorReason._(51, _omitEnumNames ? '' : 'ERROR_REASON_DEVICE_NOT_FOUND');

  /// [NOT_FOUND] Envelope/RequestKey references an epoch that does not exist.
  static const ErrorReason ERROR_REASON_EPOCH_NOT_FOUND =
      ErrorReason._(52, _omitEnumNames ? '' : 'ERROR_REASON_EPOCH_NOT_FOUND');

  /// [NOT_FOUND] File id unknown, deleted or expired. (v1.1)
  static const ErrorReason ERROR_REASON_FILE_NOT_FOUND =
      ErrorReason._(53, _omitEnumNames ? '' : 'ERROR_REASON_FILE_NOT_FOUND');

  /// [NOT_FOUND] No resumable partial upload with this file_id for the
  /// caller (never started, expired, or discarded). Client: restart with a
  /// new file_id and fresh nonces. (v1.2)
  static const ErrorReason ERROR_REASON_UPLOAD_NOT_FOUND =
      ErrorReason._(54, _omitEnumNames ? '' : 'ERROR_REASON_UPLOAD_NOT_FOUND');

  /// [INVALID_ARGUMENT] Generic malformed request. metadata: "field".
  static const ErrorReason ERROR_REASON_MALFORMED_REQUEST =
      ErrorReason._(60, _omitEnumNames ? '' : 'ERROR_REASON_MALFORMED_REQUEST');

  /// [INVALID_ARGUMENT] Namespace name does not match the allowed pattern.
  static const ErrorReason ERROR_REASON_INVALID_NAMESPACE_NAME = ErrorReason._(
      61, _omitEnumNames ? '' : 'ERROR_REASON_INVALID_NAMESPACE_NAME');

  /// [INVALID_ARGUMENT] device_id/clip_id is not a canonical lowercase UUIDv7.
  /// metadata: "field".
  static const ErrorReason ERROR_REASON_INVALID_ID =
      ErrorReason._(62, _omitEnumNames ? '' : 'ERROR_REASON_INVALID_ID');

  /// [INVALID_ARGUMENT] public_key not 32 bytes, device_proof not 32 bytes, or
  /// auth_secret not 32 bytes. metadata: "field".
  static const ErrorReason ERROR_REASON_INVALID_KEY_MATERIAL = ErrorReason._(
      63, _omitEnumNames ? '' : 'ERROR_REASON_INVALID_KEY_MATERIAL');

  /// [INVALID_ARGUMENT] Display name empty/too long/control characters.
  static const ErrorReason ERROR_REASON_INVALID_DISPLAY_NAME = ErrorReason._(
      64, _omitEnumNames ? '' : 'ERROR_REASON_INVALID_DISPLAY_NAME');

  /// [INVALID_ARGUMENT] Clip header invalid (kind/mime mismatch, chunk_size
  /// out of range, chunk_count inconsistent, nonce_prefix not 8 bytes,
  /// plaintext_size 0, missing header). metadata: "field".
  static const ErrorReason ERROR_REASON_INVALID_CLIP_HEADER = ErrorReason._(
      65, _omitEnumNames ? '' : 'ERROR_REASON_INVALID_CLIP_HEADER');

  /// [INVALID_ARGUMENT] Push chunks out of order, wrong length, wrong is_last,
  /// too many/too few chunks, or a second header.
  static const ErrorReason ERROR_REASON_INVALID_CHUNK_SEQUENCE = ErrorReason._(
      66, _omitEnumNames ? '' : 'ERROR_REASON_INVALID_CHUNK_SEQUENCE');

  /// [INVALID_ARGUMENT] Envelope field sizes/epoch invalid. metadata: "field".
  static const ErrorReason ERROR_REASON_INVALID_ENVELOPE =
      ErrorReason._(67, _omitEnumNames ? '' : 'ERROR_REASON_INVALID_ENVELOPE');

  /// [INVALID_ARGUMENT] RevokeDevice targeting the caller.
  static const ErrorReason ERROR_REASON_CANNOT_REVOKE_SELF = ErrorReason._(
      68, _omitEnumNames ? '' : 'ERROR_REASON_CANNOT_REVOKE_SELF');

  /// [INVALID_ARGUMENT] File header invalid (chunk_size out of range,
  /// chunk_count inconsistent, nonce_prefix not 8 bytes, created_at nanos out
  /// of range, missing header). metadata: "field". (v1.1)
  static const ErrorReason ERROR_REASON_INVALID_FILE_HEADER = ErrorReason._(
      69, _omitEnumNames ? '' : 'ERROR_REASON_INVALID_FILE_HEADER');

  /// [INVALID_ARGUMENT] meta_nonce not 12 bytes or encrypted_meta length
  /// outside 33..4096. metadata: "field". (v1.1)
  static const ErrorReason ERROR_REASON_INVALID_FILE_META =
      ErrorReason._(70, _omitEnumNames ? '' : 'ERROR_REASON_INVALID_FILE_META');

  /// [INVALID_ARGUMENT] ContentSignature malformed (signature not 64 bytes).
  /// metadata: "field". (v1.2)
  static const ErrorReason ERROR_REASON_INVALID_SIGNATURE =
      ErrorReason._(71, _omitEnumNames ? '' : 'ERROR_REASON_INVALID_SIGNATURE');

  /// [UNAVAILABLE] Server is shutting down (graceful stop); reconnect later
  /// with backoff.
  static const ErrorReason ERROR_REASON_SERVER_SHUTTING_DOWN = ErrorReason._(
      80, _omitEnumNames ? '' : 'ERROR_REASON_SERVER_SHUTTING_DOWN');

  /// [INTERNAL] Unexpected server error (details only in server logs).
  static const ErrorReason ERROR_REASON_INTERNAL =
      ErrorReason._(81, _omitEnumNames ? '' : 'ERROR_REASON_INTERNAL');

  static const $core.List<ErrorReason> values = <ErrorReason>[
    ERROR_REASON_UNSPECIFIED,
    ERROR_REASON_INVALID_CREDENTIALS,
    ERROR_REASON_TOKEN_MISSING,
    ERROR_REASON_TOKEN_INVALID,
    ERROR_REASON_TOKEN_EXPIRED,
    ERROR_REASON_REFRESH_TOKEN_INVALID,
    ERROR_REASON_REFRESH_TOKEN_REUSED,
    ERROR_REASON_PASSWORD_CHANGED,
    ERROR_REASON_SESSION_REVOKED,
    ERROR_REASON_NAMESPACE_REMOVED,
    ERROR_REASON_DEVICE_REVOKED,
    ERROR_REASON_SENDER_MISMATCH,
    ERROR_REASON_RATE_LIMITED,
    ERROR_REASON_CLIP_TOO_LARGE,
    ERROR_REASON_TOO_MANY_DEVICES,
    ERROR_REASON_FILE_TOO_LARGE,
    ERROR_REASON_FILES_QUOTA_EXCEEDED,
    ERROR_REASON_STORAGE_FULL,
    ERROR_REASON_TOO_MANY_PINNED,
    ERROR_REASON_STALE_EPOCH,
    ERROR_REASON_NO_EPOCH,
    ERROR_REASON_EPOCH_ALREADY_EXISTS,
    ERROR_REASON_EPOCH_NOT_NEXT,
    ERROR_REASON_UNSUPPORTED_PROTOCOL_VERSION,
    ERROR_REASON_DEVICE_ID_CONFLICT,
    ERROR_REASON_CLIP_ALREADY_EXISTS,
    ERROR_REASON_FILE_ALREADY_EXISTS,
    ERROR_REASON_OPAQUE_REQUIRED,
    ERROR_REASON_UPLOAD_OFFSET_MISMATCH,
    ERROR_REASON_CLIP_NOT_FOUND,
    ERROR_REASON_DEVICE_NOT_FOUND,
    ERROR_REASON_EPOCH_NOT_FOUND,
    ERROR_REASON_FILE_NOT_FOUND,
    ERROR_REASON_UPLOAD_NOT_FOUND,
    ERROR_REASON_MALFORMED_REQUEST,
    ERROR_REASON_INVALID_NAMESPACE_NAME,
    ERROR_REASON_INVALID_ID,
    ERROR_REASON_INVALID_KEY_MATERIAL,
    ERROR_REASON_INVALID_DISPLAY_NAME,
    ERROR_REASON_INVALID_CLIP_HEADER,
    ERROR_REASON_INVALID_CHUNK_SEQUENCE,
    ERROR_REASON_INVALID_ENVELOPE,
    ERROR_REASON_CANNOT_REVOKE_SELF,
    ERROR_REASON_INVALID_FILE_HEADER,
    ERROR_REASON_INVALID_FILE_META,
    ERROR_REASON_INVALID_SIGNATURE,
    ERROR_REASON_SERVER_SHUTTING_DOWN,
    ERROR_REASON_INTERNAL,
  ];

  static final $core.Map<$core.int, ErrorReason> _byValue =
      $pb.ProtobufEnum.initByValue(values);
  static ErrorReason? valueOf($core.int value) => _byValue[value];

  const ErrorReason._(super.value, super.name);
}

const $core.bool _omitEnumNames =
    $core.bool.fromEnvironment('protobuf.omit_enum_names');
