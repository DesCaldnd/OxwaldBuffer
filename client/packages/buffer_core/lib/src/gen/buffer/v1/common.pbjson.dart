// This is a generated file - do not edit.
//
// Generated from buffer/v1/common.proto.

// @dart = 3.3

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names
// ignore_for_file: curly_braces_in_flow_control_structures
// ignore_for_file: deprecated_member_use_from_same_package, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_relative_imports
// ignore_for_file: unused_import

import 'dart:convert' as $convert;
import 'dart:core' as $core;
import 'dart:typed_data' as $typed_data;

@$core.Deprecated('Use clipKindDescriptor instead')
const ClipKind$json = {
  '1': 'ClipKind',
  '2': [
    {'1': 'CLIP_KIND_UNSPECIFIED', '2': 0},
    {'1': 'CLIP_KIND_TEXT', '2': 1},
    {'1': 'CLIP_KIND_IMAGE', '2': 2},
    {'1': 'CLIP_KIND_OPAQUE', '2': 3},
  ],
};

/// Descriptor for `ClipKind`. Decode as a `google.protobuf.EnumDescriptorProto`.
final $typed_data.Uint8List clipKindDescriptor = $convert.base64Decode(
    'CghDbGlwS2luZBIZChVDTElQX0tJTkRfVU5TUEVDSUZJRUQQABISCg5DTElQX0tJTkRfVEVYVB'
    'ABEhMKD0NMSVBfS0lORF9JTUFHRRACEhQKEENMSVBfS0lORF9PUEFRVUUQAw==');

@$core.Deprecated('Use platformDescriptor instead')
const Platform$json = {
  '1': 'Platform',
  '2': [
    {'1': 'PLATFORM_UNSPECIFIED', '2': 0},
    {'1': 'PLATFORM_MACOS', '2': 1},
    {'1': 'PLATFORM_WINDOWS', '2': 2},
    {'1': 'PLATFORM_LINUX', '2': 3},
    {'1': 'PLATFORM_ANDROID', '2': 4},
    {'1': 'PLATFORM_IOS', '2': 5},
  ],
};

/// Descriptor for `Platform`. Decode as a `google.protobuf.EnumDescriptorProto`.
final $typed_data.Uint8List platformDescriptor = $convert.base64Decode(
    'CghQbGF0Zm9ybRIYChRQTEFURk9STV9VTlNQRUNJRklFRBAAEhIKDlBMQVRGT1JNX01BQ09TEA'
    'ESFAoQUExBVEZPUk1fV0lORE9XUxACEhIKDlBMQVRGT1JNX0xJTlVYEAMSFAoQUExBVEZPUk1f'
    'QU5EUk9JRBAEEhAKDFBMQVRGT1JNX0lPUxAF');

@$core.Deprecated('Use argon2ParamsDescriptor instead')
const Argon2Params$json = {
  '1': 'Argon2Params',
  '2': [
    {'1': 'memory_kib', '3': 1, '4': 1, '5': 13, '10': 'memoryKib'},
    {'1': 'iterations', '3': 2, '4': 1, '5': 13, '10': 'iterations'},
    {'1': 'parallelism', '3': 3, '4': 1, '5': 13, '10': 'parallelism'},
  ],
};

/// Descriptor for `Argon2Params`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List argon2ParamsDescriptor = $convert.base64Decode(
    'CgxBcmdvbjJQYXJhbXMSHQoKbWVtb3J5X2tpYhgBIAEoDVIJbWVtb3J5S2liEh4KCml0ZXJhdG'
    'lvbnMYAiABKA1SCml0ZXJhdGlvbnMSIAoLcGFyYWxsZWxpc20YAyABKA1SC3BhcmFsbGVsaXNt');

@$core.Deprecated('Use deviceInfoDescriptor instead')
const DeviceInfo$json = {
  '1': 'DeviceInfo',
  '2': [
    {'1': 'device_id', '3': 1, '4': 1, '5': 9, '10': 'deviceId'},
    {'1': 'display_name', '3': 2, '4': 1, '5': 9, '10': 'displayName'},
    {
      '1': 'platform',
      '3': 3,
      '4': 1,
      '5': 14,
      '6': '.buffer.v1.Platform',
      '10': 'platform'
    },
    {'1': 'public_key', '3': 4, '4': 1, '5': 12, '10': 'publicKey'},
    {'1': 'device_proof', '3': 5, '4': 1, '5': 12, '10': 'deviceProof'},
    {
      '1': 'registered_at',
      '3': 6,
      '4': 1,
      '5': 11,
      '6': '.google.protobuf.Timestamp',
      '10': 'registeredAt'
    },
    {
      '1': 'last_seen_at',
      '3': 7,
      '4': 1,
      '5': 11,
      '6': '.google.protobuf.Timestamp',
      '10': 'lastSeenAt'
    },
    {'1': 'online', '3': 8, '4': 1, '5': 8, '10': 'online'},
    {'1': 'key_epoch', '3': 9, '4': 1, '5': 13, '10': 'keyEpoch'},
    {'1': 'needs_relogin', '3': 10, '4': 1, '5': 8, '10': 'needsRelogin'},
    {'1': 'revoked', '3': 11, '4': 1, '5': 8, '10': 'revoked'},
    {'1': 'client_version', '3': 12, '4': 1, '5': 9, '10': 'clientVersion'},
    {
      '1': 'signing_public_key',
      '3': 13,
      '4': 1,
      '5': 12,
      '10': 'signingPublicKey'
    },
    {
      '1': 'signing_key_proof',
      '3': 14,
      '4': 1,
      '5': 12,
      '10': 'signingKeyProof'
    },
  ],
};

/// Descriptor for `DeviceInfo`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List deviceInfoDescriptor = $convert.base64Decode(
    'CgpEZXZpY2VJbmZvEhsKCWRldmljZV9pZBgBIAEoCVIIZGV2aWNlSWQSIQoMZGlzcGxheV9uYW'
    '1lGAIgASgJUgtkaXNwbGF5TmFtZRIvCghwbGF0Zm9ybRgDIAEoDjITLmJ1ZmZlci52MS5QbGF0'
    'Zm9ybVIIcGxhdGZvcm0SHQoKcHVibGljX2tleRgEIAEoDFIJcHVibGljS2V5EiEKDGRldmljZV'
    '9wcm9vZhgFIAEoDFILZGV2aWNlUHJvb2YSPwoNcmVnaXN0ZXJlZF9hdBgGIAEoCzIaLmdvb2ds'
    'ZS5wcm90b2J1Zi5UaW1lc3RhbXBSDHJlZ2lzdGVyZWRBdBI8CgxsYXN0X3NlZW5fYXQYByABKA'
    'syGi5nb29nbGUucHJvdG9idWYuVGltZXN0YW1wUgpsYXN0U2VlbkF0EhYKBm9ubGluZRgIIAEo'
    'CFIGb25saW5lEhsKCWtleV9lcG9jaBgJIAEoDVIIa2V5RXBvY2gSIwoNbmVlZHNfcmVsb2dpbh'
    'gKIAEoCFIMbmVlZHNSZWxvZ2luEhgKB3Jldm9rZWQYCyABKAhSB3Jldm9rZWQSJQoOY2xpZW50'
    'X3ZlcnNpb24YDCABKAlSDWNsaWVudFZlcnNpb24SLAoSc2lnbmluZ19wdWJsaWNfa2V5GA0gAS'
    'gMUhBzaWduaW5nUHVibGljS2V5EioKEXNpZ25pbmdfa2V5X3Byb29mGA4gASgMUg9zaWduaW5n'
    'S2V5UHJvb2Y=');

@$core.Deprecated('Use serverLimitsDescriptor instead')
const ServerLimits$json = {
  '1': 'ServerLimits',
  '2': [
    {'1': 'max_clip_bytes', '3': 1, '4': 1, '5': 4, '10': 'maxClipBytes'},
    {'1': 'max_text_bytes', '3': 2, '4': 1, '5': 4, '10': 'maxTextBytes'},
    {'1': 'history_size', '3': 3, '4': 1, '5': 13, '10': 'historySize'},
    {'1': 'clip_ttl_seconds', '3': 4, '4': 1, '5': 13, '10': 'clipTtlSeconds'},
    {'1': 'max_devices', '3': 5, '4': 1, '5': 13, '10': 'maxDevices'},
    {'1': 'max_chunk_size', '3': 6, '4': 1, '5': 13, '10': 'maxChunkSize'},
    {
      '1': 'heartbeat_interval_seconds',
      '3': 7,
      '4': 1,
      '5': 13,
      '10': 'heartbeatIntervalSeconds'
    },
    {
      '1': 'access_token_ttl_seconds',
      '3': 8,
      '4': 1,
      '5': 13,
      '10': 'accessTokenTtlSeconds'
    },
    {
      '1': 'refresh_token_ttl_seconds',
      '3': 9,
      '4': 1,
      '5': 13,
      '10': 'refreshTokenTtlSeconds'
    },
    {'1': 'max_file_bytes', '3': 10, '4': 1, '5': 4, '10': 'maxFileBytes'},
    {'1': 'file_ttl_seconds', '3': 11, '4': 1, '5': 13, '10': 'fileTtlSeconds'},
    {
      '1': 'files_quota_bytes',
      '3': 12,
      '4': 1,
      '5': 4,
      '10': 'filesQuotaBytes'
    },
    {'1': 'max_pinned', '3': 13, '4': 1, '5': 13, '10': 'maxPinned'},
    {
      '1': 'upload_resume_seconds',
      '3': 14,
      '4': 1,
      '5': 13,
      '10': 'uploadResumeSeconds'
    },
  ],
};

/// Descriptor for `ServerLimits`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List serverLimitsDescriptor = $convert.base64Decode(
    'CgxTZXJ2ZXJMaW1pdHMSJAoObWF4X2NsaXBfYnl0ZXMYASABKARSDG1heENsaXBCeXRlcxIkCg'
    '5tYXhfdGV4dF9ieXRlcxgCIAEoBFIMbWF4VGV4dEJ5dGVzEiEKDGhpc3Rvcnlfc2l6ZRgDIAEo'
    'DVILaGlzdG9yeVNpemUSKAoQY2xpcF90dGxfc2Vjb25kcxgEIAEoDVIOY2xpcFR0bFNlY29uZH'
    'MSHwoLbWF4X2RldmljZXMYBSABKA1SCm1heERldmljZXMSJAoObWF4X2NodW5rX3NpemUYBiAB'
    'KA1SDG1heENodW5rU2l6ZRI8ChpoZWFydGJlYXRfaW50ZXJ2YWxfc2Vjb25kcxgHIAEoDVIYaG'
    'VhcnRiZWF0SW50ZXJ2YWxTZWNvbmRzEjcKGGFjY2Vzc190b2tlbl90dGxfc2Vjb25kcxgIIAEo'
    'DVIVYWNjZXNzVG9rZW5UdGxTZWNvbmRzEjkKGXJlZnJlc2hfdG9rZW5fdHRsX3NlY29uZHMYCS'
    'ABKA1SFnJlZnJlc2hUb2tlblR0bFNlY29uZHMSJAoObWF4X2ZpbGVfYnl0ZXMYCiABKARSDG1h'
    'eEZpbGVCeXRlcxIoChBmaWxlX3R0bF9zZWNvbmRzGAsgASgNUg5maWxlVHRsU2Vjb25kcxIqCh'
    'FmaWxlc19xdW90YV9ieXRlcxgMIAEoBFIPZmlsZXNRdW90YUJ5dGVzEh0KCm1heF9waW5uZWQY'
    'DSABKA1SCW1heFBpbm5lZBIyChV1cGxvYWRfcmVzdW1lX3NlY29uZHMYDiABKA1SE3VwbG9hZF'
    'Jlc3VtZVNlY29uZHM=');

@$core.Deprecated('Use namespaceOptionsDescriptor instead')
const NamespaceOptions$json = {
  '1': 'NamespaceOptions',
  '2': [
    {'1': 'hide_metadata', '3': 1, '4': 1, '5': 8, '10': 'hideMetadata'},
    {
      '1': 'key_rotation_days',
      '3': 2,
      '4': 1,
      '5': 13,
      '10': 'keyRotationDays'
    },
  ],
};

/// Descriptor for `NamespaceOptions`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List namespaceOptionsDescriptor = $convert.base64Decode(
    'ChBOYW1lc3BhY2VPcHRpb25zEiMKDWhpZGVfbWV0YWRhdGEYASABKAhSDGhpZGVNZXRhZGF0YR'
    'IqChFrZXlfcm90YXRpb25fZGF5cxgCIAEoDVIPa2V5Um90YXRpb25EYXlz');
