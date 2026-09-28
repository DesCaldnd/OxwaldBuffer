// This is a generated file - do not edit.
//
// Generated from buffer/v1/events.proto.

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

@$core.Deprecated('Use clipDeletedReasonDescriptor instead')
const ClipDeletedReason$json = {
  '1': 'ClipDeletedReason',
  '2': [
    {'1': 'CLIP_DELETED_REASON_UNSPECIFIED', '2': 0},
    {'1': 'CLIP_DELETED_REASON_USER', '2': 1},
    {'1': 'CLIP_DELETED_REASON_EXPIRED', '2': 2},
    {'1': 'CLIP_DELETED_REASON_EVICTED', '2': 3},
    {'1': 'CLIP_DELETED_REASON_SENSITIVE_EXPIRED', '2': 4},
  ],
};

/// Descriptor for `ClipDeletedReason`. Decode as a `google.protobuf.EnumDescriptorProto`.
final $typed_data.Uint8List clipDeletedReasonDescriptor = $convert.base64Decode(
    'ChFDbGlwRGVsZXRlZFJlYXNvbhIjCh9DTElQX0RFTEVURURfUkVBU09OX1VOU1BFQ0lGSUVEEA'
    'ASHAoYQ0xJUF9ERUxFVEVEX1JFQVNPTl9VU0VSEAESHwobQ0xJUF9ERUxFVEVEX1JFQVNPTl9F'
    'WFBJUkVEEAISHwobQ0xJUF9ERUxFVEVEX1JFQVNPTl9FVklDVEVEEAMSKQolQ0xJUF9ERUxFVE'
    'VEX1JFQVNPTl9TRU5TSVRJVkVfRVhQSVJFRBAE');

@$core.Deprecated('Use fileDeletedReasonDescriptor instead')
const FileDeletedReason$json = {
  '1': 'FileDeletedReason',
  '2': [
    {'1': 'FILE_DELETED_REASON_UNSPECIFIED', '2': 0},
    {'1': 'FILE_DELETED_REASON_USER', '2': 1},
    {'1': 'FILE_DELETED_REASON_TTL', '2': 2},
    {'1': 'FILE_DELETED_REASON_NAMESPACE_REMOVED', '2': 3},
  ],
};

/// Descriptor for `FileDeletedReason`. Decode as a `google.protobuf.EnumDescriptorProto`.
final $typed_data.Uint8List fileDeletedReasonDescriptor = $convert.base64Decode(
    'ChFGaWxlRGVsZXRlZFJlYXNvbhIjCh9GSUxFX0RFTEVURURfUkVBU09OX1VOU1BFQ0lGSUVEEA'
    'ASHAoYRklMRV9ERUxFVEVEX1JFQVNPTl9VU0VSEAESGwoXRklMRV9ERUxFVEVEX1JFQVNPTl9U'
    'VEwQAhIpCiVGSUxFX0RFTEVURURfUkVBU09OX05BTUVTUEFDRV9SRU1PVkVEEAM=');

@$core.Deprecated('Use sessionInvalidatedReasonDescriptor instead')
const SessionInvalidatedReason$json = {
  '1': 'SessionInvalidatedReason',
  '2': [
    {'1': 'SESSION_INVALIDATED_REASON_UNSPECIFIED', '2': 0},
    {'1': 'SESSION_INVALIDATED_REASON_PASSWORD_CHANGED', '2': 1},
    {'1': 'SESSION_INVALIDATED_REASON_REFRESH_TOKEN_REUSED', '2': 2},
    {'1': 'SESSION_INVALIDATED_REASON_NAMESPACE_REMOVED', '2': 3},
    {'1': 'SESSION_INVALIDATED_REASON_LOGGED_OUT', '2': 4},
    {'1': 'SESSION_INVALIDATED_REASON_SUPERSEDED', '2': 5},
  ],
};

/// Descriptor for `SessionInvalidatedReason`. Decode as a `google.protobuf.EnumDescriptorProto`.
final $typed_data.Uint8List sessionInvalidatedReasonDescriptor = $convert.base64Decode(
    'ChhTZXNzaW9uSW52YWxpZGF0ZWRSZWFzb24SKgomU0VTU0lPTl9JTlZBTElEQVRFRF9SRUFTT0'
    '5fVU5TUEVDSUZJRUQQABIvCitTRVNTSU9OX0lOVkFMSURBVEVEX1JFQVNPTl9QQVNTV09SRF9D'
    'SEFOR0VEEAESMwovU0VTU0lPTl9JTlZBTElEQVRFRF9SRUFTT05fUkVGUkVTSF9UT0tFTl9SRV'
    'VTRUQQAhIwCixTRVNTSU9OX0lOVkFMSURBVEVEX1JFQVNPTl9OQU1FU1BBQ0VfUkVNT1ZFRBAD'
    'EikKJVNFU1NJT05fSU5WQUxJREFURURfUkVBU09OX0xPR0dFRF9PVVQQBBIpCiVTRVNTSU9OX0'
    'lOVkFMSURBVEVEX1JFQVNPTl9TVVBFUlNFREVEEAU=');

@$core.Deprecated('Use subscribeRequestDescriptor instead')
const SubscribeRequest$json = {
  '1': 'SubscribeRequest',
  '2': [
    {'1': 'resume_after_seq', '3': 1, '4': 1, '5': 4, '10': 'resumeAfterSeq'},
    {
      '1': 'resume_generation',
      '3': 2,
      '4': 1,
      '5': 9,
      '10': 'resumeGeneration'
    },
  ],
};

/// Descriptor for `SubscribeRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List subscribeRequestDescriptor = $convert.base64Decode(
    'ChBTdWJzY3JpYmVSZXF1ZXN0EigKEHJlc3VtZV9hZnRlcl9zZXEYASABKARSDnJlc3VtZUFmdG'
    'VyU2VxEisKEXJlc3VtZV9nZW5lcmF0aW9uGAIgASgJUhByZXN1bWVHZW5lcmF0aW9u');

@$core.Deprecated('Use eventDescriptor instead')
const Event$json = {
  '1': 'Event',
  '2': [
    {'1': 'seq', '3': 1, '4': 1, '5': 4, '10': 'seq'},
    {
      '1': 'at',
      '3': 2,
      '4': 1,
      '5': 11,
      '6': '.google.protobuf.Timestamp',
      '10': 'at'
    },
    {
      '1': 'clip_added',
      '3': 10,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.ClipAdded',
      '9': 0,
      '10': 'clipAdded'
    },
    {
      '1': 'clip_deleted',
      '3': 11,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.ClipDeleted',
      '9': 0,
      '10': 'clipDeleted'
    },
    {
      '1': 'device_joined',
      '3': 12,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.DeviceJoined',
      '9': 0,
      '10': 'deviceJoined'
    },
    {
      '1': 'device_revoked',
      '3': 13,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.DeviceRevoked',
      '9': 0,
      '10': 'deviceRevoked'
    },
    {
      '1': 'key_requested',
      '3': 14,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.KeyRequested',
      '9': 0,
      '10': 'keyRequested'
    },
    {
      '1': 'envelope_available',
      '3': 15,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.EnvelopeAvailable',
      '9': 0,
      '10': 'envelopeAvailable'
    },
    {
      '1': 'epoch_rotated',
      '3': 16,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.EpochRotated',
      '9': 0,
      '10': 'epochRotated'
    },
    {
      '1': 'presence_changed',
      '3': 17,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.PresenceChanged',
      '9': 0,
      '10': 'presenceChanged'
    },
    {
      '1': 'heartbeat',
      '3': 18,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.Heartbeat',
      '9': 0,
      '10': 'heartbeat'
    },
    {
      '1': 'session_invalidated',
      '3': 19,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.SessionInvalidated',
      '9': 0,
      '10': 'sessionInvalidated'
    },
    {
      '1': 'device_updated',
      '3': 20,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.DeviceUpdated',
      '9': 0,
      '10': 'deviceUpdated'
    },
    {
      '1': 'welcome',
      '3': 21,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.Welcome',
      '9': 0,
      '10': 'welcome'
    },
    {
      '1': 'file_added',
      '3': 22,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.FileAdded',
      '9': 0,
      '10': 'fileAdded'
    },
    {
      '1': 'file_deleted',
      '3': 23,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.FileDeleted',
      '9': 0,
      '10': 'fileDeleted'
    },
    {
      '1': 'clip_pinned',
      '3': 24,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.ClipPinned',
      '9': 0,
      '10': 'clipPinned'
    },
    {
      '1': 'min_live_epoch_changed',
      '3': 25,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.MinLiveEpochChanged',
      '9': 0,
      '10': 'minLiveEpochChanged'
    },
    {
      '1': 'namespace_settings_changed',
      '3': 26,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.NamespaceSettingsChanged',
      '9': 0,
      '10': 'namespaceSettingsChanged'
    },
  ],
  '8': [
    {'1': 'payload'},
  ],
};

/// Descriptor for `Event`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List eventDescriptor = $convert.base64Decode(
    'CgVFdmVudBIQCgNzZXEYASABKARSA3NlcRIqCgJhdBgCIAEoCzIaLmdvb2dsZS5wcm90b2J1Zi'
    '5UaW1lc3RhbXBSAmF0EjUKCmNsaXBfYWRkZWQYCiABKAsyFC5idWZmZXIudjEuQ2xpcEFkZGVk'
    'SABSCWNsaXBBZGRlZBI7CgxjbGlwX2RlbGV0ZWQYCyABKAsyFi5idWZmZXIudjEuQ2xpcERlbG'
    'V0ZWRIAFILY2xpcERlbGV0ZWQSPgoNZGV2aWNlX2pvaW5lZBgMIAEoCzIXLmJ1ZmZlci52MS5E'
    'ZXZpY2VKb2luZWRIAFIMZGV2aWNlSm9pbmVkEkEKDmRldmljZV9yZXZva2VkGA0gASgLMhguYn'
    'VmZmVyLnYxLkRldmljZVJldm9rZWRIAFINZGV2aWNlUmV2b2tlZBI+Cg1rZXlfcmVxdWVzdGVk'
    'GA4gASgLMhcuYnVmZmVyLnYxLktleVJlcXVlc3RlZEgAUgxrZXlSZXF1ZXN0ZWQSTQoSZW52ZW'
    'xvcGVfYXZhaWxhYmxlGA8gASgLMhwuYnVmZmVyLnYxLkVudmVsb3BlQXZhaWxhYmxlSABSEWVu'
    'dmVsb3BlQXZhaWxhYmxlEj4KDWVwb2NoX3JvdGF0ZWQYECABKAsyFy5idWZmZXIudjEuRXBvY2'
    'hSb3RhdGVkSABSDGVwb2NoUm90YXRlZBJHChBwcmVzZW5jZV9jaGFuZ2VkGBEgASgLMhouYnVm'
    'ZmVyLnYxLlByZXNlbmNlQ2hhbmdlZEgAUg9wcmVzZW5jZUNoYW5nZWQSNAoJaGVhcnRiZWF0GB'
    'IgASgLMhQuYnVmZmVyLnYxLkhlYXJ0YmVhdEgAUgloZWFydGJlYXQSUAoTc2Vzc2lvbl9pbnZh'
    'bGlkYXRlZBgTIAEoCzIdLmJ1ZmZlci52MS5TZXNzaW9uSW52YWxpZGF0ZWRIAFISc2Vzc2lvbk'
    'ludmFsaWRhdGVkEkEKDmRldmljZV91cGRhdGVkGBQgASgLMhguYnVmZmVyLnYxLkRldmljZVVw'
    'ZGF0ZWRIAFINZGV2aWNlVXBkYXRlZBIuCgd3ZWxjb21lGBUgASgLMhIuYnVmZmVyLnYxLldlbG'
    'NvbWVIAFIHd2VsY29tZRI1CgpmaWxlX2FkZGVkGBYgASgLMhQuYnVmZmVyLnYxLkZpbGVBZGRl'
    'ZEgAUglmaWxlQWRkZWQSOwoMZmlsZV9kZWxldGVkGBcgASgLMhYuYnVmZmVyLnYxLkZpbGVEZW'
    'xldGVkSABSC2ZpbGVEZWxldGVkEjgKC2NsaXBfcGlubmVkGBggASgLMhUuYnVmZmVyLnYxLkNs'
    'aXBQaW5uZWRIAFIKY2xpcFBpbm5lZBJVChZtaW5fbGl2ZV9lcG9jaF9jaGFuZ2VkGBkgASgLMh'
    '4uYnVmZmVyLnYxLk1pbkxpdmVFcG9jaENoYW5nZWRIAFITbWluTGl2ZUVwb2NoQ2hhbmdlZBJj'
    'ChpuYW1lc3BhY2Vfc2V0dGluZ3NfY2hhbmdlZBgaIAEoCzIjLmJ1ZmZlci52MS5OYW1lc3BhY2'
    'VTZXR0aW5nc0NoYW5nZWRIAFIYbmFtZXNwYWNlU2V0dGluZ3NDaGFuZ2VkQgkKB3BheWxvYWQ=');

@$core.Deprecated('Use welcomeDescriptor instead')
const Welcome$json = {
  '1': 'Welcome',
  '2': [
    {'1': 'generation', '3': 1, '4': 1, '5': 9, '10': 'generation'},
    {'1': 'resumed', '3': 2, '4': 1, '5': 8, '10': 'resumed'},
    {'1': 'latest_seq', '3': 3, '4': 1, '5': 4, '10': 'latestSeq'},
    {'1': 'current_epoch', '3': 4, '4': 1, '5': 13, '10': 'currentEpoch'},
    {
      '1': 'rotation_required',
      '3': 5,
      '4': 1,
      '5': 8,
      '10': 'rotationRequired'
    },
    {
      '1': 'heartbeat_interval_seconds',
      '3': 6,
      '4': 1,
      '5': 13,
      '10': 'heartbeatIntervalSeconds'
    },
    {'1': 'min_live_epoch', '3': 7, '4': 1, '5': 13, '10': 'minLiveEpoch'},
    {
      '1': 'options',
      '3': 8,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.NamespaceOptions',
      '10': 'options'
    },
    {
      '1': 'limits',
      '3': 9,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.ServerLimits',
      '10': 'limits'
    },
  ],
};

/// Descriptor for `Welcome`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List welcomeDescriptor = $convert.base64Decode(
    'CgdXZWxjb21lEh4KCmdlbmVyYXRpb24YASABKAlSCmdlbmVyYXRpb24SGAoHcmVzdW1lZBgCIA'
    'EoCFIHcmVzdW1lZBIdCgpsYXRlc3Rfc2VxGAMgASgEUglsYXRlc3RTZXESIwoNY3VycmVudF9l'
    'cG9jaBgEIAEoDVIMY3VycmVudEVwb2NoEisKEXJvdGF0aW9uX3JlcXVpcmVkGAUgASgIUhByb3'
    'RhdGlvblJlcXVpcmVkEjwKGmhlYXJ0YmVhdF9pbnRlcnZhbF9zZWNvbmRzGAYgASgNUhhoZWFy'
    'dGJlYXRJbnRlcnZhbFNlY29uZHMSJAoObWluX2xpdmVfZXBvY2gYByABKA1SDG1pbkxpdmVFcG'
    '9jaBI1CgdvcHRpb25zGAggASgLMhsuYnVmZmVyLnYxLk5hbWVzcGFjZU9wdGlvbnNSB29wdGlv'
    'bnMSLwoGbGltaXRzGAkgASgLMhcuYnVmZmVyLnYxLlNlcnZlckxpbWl0c1IGbGltaXRz');

@$core.Deprecated('Use clipAddedDescriptor instead')
const ClipAdded$json = {
  '1': 'ClipAdded',
  '2': [
    {
      '1': 'clip',
      '3': 1,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.ClipInfo',
      '10': 'clip'
    },
  ],
};

/// Descriptor for `ClipAdded`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List clipAddedDescriptor = $convert.base64Decode(
    'CglDbGlwQWRkZWQSJwoEY2xpcBgBIAEoCzITLmJ1ZmZlci52MS5DbGlwSW5mb1IEY2xpcA==');

@$core.Deprecated('Use clipDeletedDescriptor instead')
const ClipDeleted$json = {
  '1': 'ClipDeleted',
  '2': [
    {'1': 'clip_id', '3': 1, '4': 1, '5': 9, '10': 'clipId'},
    {
      '1': 'reason',
      '3': 2,
      '4': 1,
      '5': 14,
      '6': '.buffer.v1.ClipDeletedReason',
      '10': 'reason'
    },
    {
      '1': 'deleted_by_device_id',
      '3': 3,
      '4': 1,
      '5': 9,
      '10': 'deletedByDeviceId'
    },
  ],
};

/// Descriptor for `ClipDeleted`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List clipDeletedDescriptor = $convert.base64Decode(
    'CgtDbGlwRGVsZXRlZBIXCgdjbGlwX2lkGAEgASgJUgZjbGlwSWQSNAoGcmVhc29uGAIgASgOMh'
    'wuYnVmZmVyLnYxLkNsaXBEZWxldGVkUmVhc29uUgZyZWFzb24SLwoUZGVsZXRlZF9ieV9kZXZp'
    'Y2VfaWQYAyABKAlSEWRlbGV0ZWRCeURldmljZUlk');

@$core.Deprecated('Use fileAddedDescriptor instead')
const FileAdded$json = {
  '1': 'FileAdded',
  '2': [
    {
      '1': 'file',
      '3': 1,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.FileInfo',
      '10': 'file'
    },
  ],
};

/// Descriptor for `FileAdded`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List fileAddedDescriptor = $convert.base64Decode(
    'CglGaWxlQWRkZWQSJwoEZmlsZRgBIAEoCzITLmJ1ZmZlci52MS5GaWxlSW5mb1IEZmlsZQ==');

@$core.Deprecated('Use fileDeletedDescriptor instead')
const FileDeleted$json = {
  '1': 'FileDeleted',
  '2': [
    {'1': 'file_id', '3': 1, '4': 1, '5': 9, '10': 'fileId'},
    {
      '1': 'reason',
      '3': 2,
      '4': 1,
      '5': 14,
      '6': '.buffer.v1.FileDeletedReason',
      '10': 'reason'
    },
    {
      '1': 'deleted_by_device_id',
      '3': 3,
      '4': 1,
      '5': 9,
      '10': 'deletedByDeviceId'
    },
  ],
};

/// Descriptor for `FileDeleted`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List fileDeletedDescriptor = $convert.base64Decode(
    'CgtGaWxlRGVsZXRlZBIXCgdmaWxlX2lkGAEgASgJUgZmaWxlSWQSNAoGcmVhc29uGAIgASgOMh'
    'wuYnVmZmVyLnYxLkZpbGVEZWxldGVkUmVhc29uUgZyZWFzb24SLwoUZGVsZXRlZF9ieV9kZXZp'
    'Y2VfaWQYAyABKAlSEWRlbGV0ZWRCeURldmljZUlk');

@$core.Deprecated('Use deviceJoinedDescriptor instead')
const DeviceJoined$json = {
  '1': 'DeviceJoined',
  '2': [
    {
      '1': 'device',
      '3': 1,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.DeviceInfo',
      '10': 'device'
    },
  ],
};

/// Descriptor for `DeviceJoined`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List deviceJoinedDescriptor = $convert.base64Decode(
    'CgxEZXZpY2VKb2luZWQSLQoGZGV2aWNlGAEgASgLMhUuYnVmZmVyLnYxLkRldmljZUluZm9SBm'
    'RldmljZQ==');

@$core.Deprecated('Use deviceUpdatedDescriptor instead')
const DeviceUpdated$json = {
  '1': 'DeviceUpdated',
  '2': [
    {
      '1': 'device',
      '3': 1,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.DeviceInfo',
      '10': 'device'
    },
  ],
};

/// Descriptor for `DeviceUpdated`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List deviceUpdatedDescriptor = $convert.base64Decode(
    'Cg1EZXZpY2VVcGRhdGVkEi0KBmRldmljZRgBIAEoCzIVLmJ1ZmZlci52MS5EZXZpY2VJbmZvUg'
    'ZkZXZpY2U=');

@$core.Deprecated('Use deviceRevokedDescriptor instead')
const DeviceRevoked$json = {
  '1': 'DeviceRevoked',
  '2': [
    {'1': 'device_id', '3': 1, '4': 1, '5': 9, '10': 'deviceId'},
    {
      '1': 'revoked_by_device_id',
      '3': 2,
      '4': 1,
      '5': 9,
      '10': 'revokedByDeviceId'
    },
    {
      '1': 'rotation_required',
      '3': 3,
      '4': 1,
      '5': 8,
      '10': 'rotationRequired'
    },
  ],
};

/// Descriptor for `DeviceRevoked`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List deviceRevokedDescriptor = $convert.base64Decode(
    'Cg1EZXZpY2VSZXZva2VkEhsKCWRldmljZV9pZBgBIAEoCVIIZGV2aWNlSWQSLwoUcmV2b2tlZF'
    '9ieV9kZXZpY2VfaWQYAiABKAlSEXJldm9rZWRCeURldmljZUlkEisKEXJvdGF0aW9uX3JlcXVp'
    'cmVkGAMgASgIUhByb3RhdGlvblJlcXVpcmVk');

@$core.Deprecated('Use keyRequestedDescriptor instead')
const KeyRequested$json = {
  '1': 'KeyRequested',
  '2': [
    {
      '1': 'device',
      '3': 1,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.DeviceInfo',
      '10': 'device'
    },
    {'1': 'epoch', '3': 2, '4': 1, '5': 13, '10': 'epoch'},
  ],
};

/// Descriptor for `KeyRequested`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List keyRequestedDescriptor = $convert.base64Decode(
    'CgxLZXlSZXF1ZXN0ZWQSLQoGZGV2aWNlGAEgASgLMhUuYnVmZmVyLnYxLkRldmljZUluZm9SBm'
    'RldmljZRIUCgVlcG9jaBgCIAEoDVIFZXBvY2g=');

@$core.Deprecated('Use envelopeAvailableDescriptor instead')
const EnvelopeAvailable$json = {
  '1': 'EnvelopeAvailable',
  '2': [
    {
      '1': 'envelope',
      '3': 1,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.KeyEnvelope',
      '10': 'envelope'
    },
  ],
};

/// Descriptor for `EnvelopeAvailable`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List envelopeAvailableDescriptor = $convert.base64Decode(
    'ChFFbnZlbG9wZUF2YWlsYWJsZRIyCghlbnZlbG9wZRgBIAEoCzIWLmJ1ZmZlci52MS5LZXlFbn'
    'ZlbG9wZVIIZW52ZWxvcGU=');

@$core.Deprecated('Use epochRotatedDescriptor instead')
const EpochRotated$json = {
  '1': 'EpochRotated',
  '2': [
    {
      '1': 'epoch',
      '3': 1,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.EpochInfo',
      '10': 'epoch'
    },
  ],
};

/// Descriptor for `EpochRotated`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List epochRotatedDescriptor = $convert.base64Decode(
    'CgxFcG9jaFJvdGF0ZWQSKgoFZXBvY2gYASABKAsyFC5idWZmZXIudjEuRXBvY2hJbmZvUgVlcG'
    '9jaA==');

@$core.Deprecated('Use presenceChangedDescriptor instead')
const PresenceChanged$json = {
  '1': 'PresenceChanged',
  '2': [
    {'1': 'device_id', '3': 1, '4': 1, '5': 9, '10': 'deviceId'},
    {'1': 'online', '3': 2, '4': 1, '5': 8, '10': 'online'},
    {
      '1': 'last_seen_at',
      '3': 3,
      '4': 1,
      '5': 11,
      '6': '.google.protobuf.Timestamp',
      '10': 'lastSeenAt'
    },
  ],
};

/// Descriptor for `PresenceChanged`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List presenceChangedDescriptor = $convert.base64Decode(
    'Cg9QcmVzZW5jZUNoYW5nZWQSGwoJZGV2aWNlX2lkGAEgASgJUghkZXZpY2VJZBIWCgZvbmxpbm'
    'UYAiABKAhSBm9ubGluZRI8CgxsYXN0X3NlZW5fYXQYAyABKAsyGi5nb29nbGUucHJvdG9idWYu'
    'VGltZXN0YW1wUgpsYXN0U2VlbkF0');

@$core.Deprecated('Use heartbeatDescriptor instead')
const Heartbeat$json = {
  '1': 'Heartbeat',
  '2': [
    {
      '1': 'server_time',
      '3': 1,
      '4': 1,
      '5': 11,
      '6': '.google.protobuf.Timestamp',
      '10': 'serverTime'
    },
  ],
};

/// Descriptor for `Heartbeat`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List heartbeatDescriptor = $convert.base64Decode(
    'CglIZWFydGJlYXQSOwoLc2VydmVyX3RpbWUYASABKAsyGi5nb29nbGUucHJvdG9idWYuVGltZX'
    'N0YW1wUgpzZXJ2ZXJUaW1l');

@$core.Deprecated('Use sessionInvalidatedDescriptor instead')
const SessionInvalidated$json = {
  '1': 'SessionInvalidated',
  '2': [
    {
      '1': 'reason',
      '3': 1,
      '4': 1,
      '5': 14,
      '6': '.buffer.v1.SessionInvalidatedReason',
      '10': 'reason'
    },
  ],
};

/// Descriptor for `SessionInvalidated`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List sessionInvalidatedDescriptor = $convert.base64Decode(
    'ChJTZXNzaW9uSW52YWxpZGF0ZWQSOwoGcmVhc29uGAEgASgOMiMuYnVmZmVyLnYxLlNlc3Npb2'
    '5JbnZhbGlkYXRlZFJlYXNvblIGcmVhc29u');

@$core.Deprecated('Use clipPinnedDescriptor instead')
const ClipPinned$json = {
  '1': 'ClipPinned',
  '2': [
    {'1': 'clip_id', '3': 1, '4': 1, '5': 9, '10': 'clipId'},
    {'1': 'pinned', '3': 2, '4': 1, '5': 8, '10': 'pinned'},
    {'1': 'by_device_id', '3': 3, '4': 1, '5': 9, '10': 'byDeviceId'},
    {
      '1': 'clip',
      '3': 4,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.ClipInfo',
      '10': 'clip'
    },
  ],
};

/// Descriptor for `ClipPinned`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List clipPinnedDescriptor = $convert.base64Decode(
    'CgpDbGlwUGlubmVkEhcKB2NsaXBfaWQYASABKAlSBmNsaXBJZBIWCgZwaW5uZWQYAiABKAhSBn'
    'Bpbm5lZBIgCgxieV9kZXZpY2VfaWQYAyABKAlSCmJ5RGV2aWNlSWQSJwoEY2xpcBgEIAEoCzIT'
    'LmJ1ZmZlci52MS5DbGlwSW5mb1IEY2xpcA==');

@$core.Deprecated('Use minLiveEpochChangedDescriptor instead')
const MinLiveEpochChanged$json = {
  '1': 'MinLiveEpochChanged',
  '2': [
    {'1': 'min_live_epoch', '3': 1, '4': 1, '5': 13, '10': 'minLiveEpoch'},
  ],
};

/// Descriptor for `MinLiveEpochChanged`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List minLiveEpochChangedDescriptor = $convert.base64Decode(
    'ChNNaW5MaXZlRXBvY2hDaGFuZ2VkEiQKDm1pbl9saXZlX2Vwb2NoGAEgASgNUgxtaW5MaXZlRX'
    'BvY2g=');

@$core.Deprecated('Use namespaceSettingsChangedDescriptor instead')
const NamespaceSettingsChanged$json = {
  '1': 'NamespaceSettingsChanged',
  '2': [
    {
      '1': 'limits',
      '3': 1,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.ServerLimits',
      '10': 'limits'
    },
    {
      '1': 'options',
      '3': 2,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.NamespaceOptions',
      '10': 'options'
    },
  ],
};

/// Descriptor for `NamespaceSettingsChanged`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List namespaceSettingsChangedDescriptor = $convert.base64Decode(
    'ChhOYW1lc3BhY2VTZXR0aW5nc0NoYW5nZWQSLwoGbGltaXRzGAEgASgLMhcuYnVmZmVyLnYxLl'
    'NlcnZlckxpbWl0c1IGbGltaXRzEjUKB29wdGlvbnMYAiABKAsyGy5idWZmZXIudjEuTmFtZXNw'
    'YWNlT3B0aW9uc1IHb3B0aW9ucw==');
