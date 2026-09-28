// This is a generated file - do not edit.
//
// Generated from buffer/v1/keys.proto.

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

@$core.Deprecated('Use epochReasonDescriptor instead')
const EpochReason$json = {
  '1': 'EpochReason',
  '2': [
    {'1': 'EPOCH_REASON_UNSPECIFIED', '2': 0},
    {'1': 'EPOCH_REASON_INITIAL', '2': 1},
    {'1': 'EPOCH_REASON_DEVICE_REVOKED', '2': 2},
    {'1': 'EPOCH_REASON_PASSWORD_CHANGED', '2': 3},
    {'1': 'EPOCH_REASON_MANUAL', '2': 4},
    {'1': 'EPOCH_REASON_SCHEDULED', '2': 5},
  ],
};

/// Descriptor for `EpochReason`. Decode as a `google.protobuf.EnumDescriptorProto`.
final $typed_data.Uint8List epochReasonDescriptor = $convert.base64Decode(
    'CgtFcG9jaFJlYXNvbhIcChhFUE9DSF9SRUFTT05fVU5TUEVDSUZJRUQQABIYChRFUE9DSF9SRU'
    'FTT05fSU5JVElBTBABEh8KG0VQT0NIX1JFQVNPTl9ERVZJQ0VfUkVWT0tFRBACEiEKHUVQT0NI'
    'X1JFQVNPTl9QQVNTV09SRF9DSEFOR0VEEAMSFwoTRVBPQ0hfUkVBU09OX01BTlVBTBAEEhoKFk'
    'VQT0NIX1JFQVNPTl9TQ0hFRFVMRUQQBQ==');

@$core.Deprecated('Use epochInfoDescriptor instead')
const EpochInfo$json = {
  '1': 'EpochInfo',
  '2': [
    {'1': 'epoch', '3': 1, '4': 1, '5': 13, '10': 'epoch'},
    {
      '1': 'created_at',
      '3': 2,
      '4': 1,
      '5': 11,
      '6': '.google.protobuf.Timestamp',
      '10': 'createdAt'
    },
    {
      '1': 'created_by_device_id',
      '3': 3,
      '4': 1,
      '5': 9,
      '10': 'createdByDeviceId'
    },
    {
      '1': 'reason',
      '3': 4,
      '4': 1,
      '5': 14,
      '6': '.buffer.v1.EpochReason',
      '10': 'reason'
    },
  ],
};

/// Descriptor for `EpochInfo`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List epochInfoDescriptor = $convert.base64Decode(
    'CglFcG9jaEluZm8SFAoFZXBvY2gYASABKA1SBWVwb2NoEjkKCmNyZWF0ZWRfYXQYAiABKAsyGi'
    '5nb29nbGUucHJvdG9idWYuVGltZXN0YW1wUgljcmVhdGVkQXQSLwoUY3JlYXRlZF9ieV9kZXZp'
    'Y2VfaWQYAyABKAlSEWNyZWF0ZWRCeURldmljZUlkEi4KBnJlYXNvbhgEIAEoDjIWLmJ1ZmZlci'
    '52MS5FcG9jaFJlYXNvblIGcmVhc29u');

@$core.Deprecated('Use keyEnvelopeDescriptor instead')
const KeyEnvelope$json = {
  '1': 'KeyEnvelope',
  '2': [
    {'1': 'epoch', '3': 1, '4': 1, '5': 13, '10': 'epoch'},
    {'1': 'sender_device_id', '3': 2, '4': 1, '5': 9, '10': 'senderDeviceId'},
    {
      '1': 'recipient_device_id',
      '3': 3,
      '4': 1,
      '5': 9,
      '10': 'recipientDeviceId'
    },
    {'1': 'hkdf_salt', '3': 4, '4': 1, '5': 12, '10': 'hkdfSalt'},
    {'1': 'nonce', '3': 5, '4': 1, '5': 12, '10': 'nonce'},
    {'1': 'ciphertext', '3': 6, '4': 1, '5': 12, '10': 'ciphertext'},
    {
      '1': 'sender_public_key',
      '3': 7,
      '4': 1,
      '5': 12,
      '10': 'senderPublicKey'
    },
    {
      '1': 'sender_device_proof',
      '3': 8,
      '4': 1,
      '5': 12,
      '10': 'senderDeviceProof'
    },
    {
      '1': 'created_at',
      '3': 9,
      '4': 1,
      '5': 11,
      '6': '.google.protobuf.Timestamp',
      '10': 'createdAt'
    },
  ],
};

/// Descriptor for `KeyEnvelope`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List keyEnvelopeDescriptor = $convert.base64Decode(
    'CgtLZXlFbnZlbG9wZRIUCgVlcG9jaBgBIAEoDVIFZXBvY2gSKAoQc2VuZGVyX2RldmljZV9pZB'
    'gCIAEoCVIOc2VuZGVyRGV2aWNlSWQSLgoTcmVjaXBpZW50X2RldmljZV9pZBgDIAEoCVIRcmVj'
    'aXBpZW50RGV2aWNlSWQSGwoJaGtkZl9zYWx0GAQgASgMUghoa2RmU2FsdBIUCgVub25jZRgFIA'
    'EoDFIFbm9uY2USHgoKY2lwaGVydGV4dBgGIAEoDFIKY2lwaGVydGV4dBIqChFzZW5kZXJfcHVi'
    'bGljX2tleRgHIAEoDFIPc2VuZGVyUHVibGljS2V5Ei4KE3NlbmRlcl9kZXZpY2VfcHJvb2YYCC'
    'ABKAxSEXNlbmRlckRldmljZVByb29mEjkKCmNyZWF0ZWRfYXQYCSABKAsyGi5nb29nbGUucHJv'
    'dG9idWYuVGltZXN0YW1wUgljcmVhdGVkQXQ=');

@$core.Deprecated('Use listDevicesRequestDescriptor instead')
const ListDevicesRequest$json = {
  '1': 'ListDevicesRequest',
  '2': [
    {'1': 'include_revoked', '3': 1, '4': 1, '5': 8, '10': 'includeRevoked'},
  ],
};

/// Descriptor for `ListDevicesRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List listDevicesRequestDescriptor = $convert.base64Decode(
    'ChJMaXN0RGV2aWNlc1JlcXVlc3QSJwoPaW5jbHVkZV9yZXZva2VkGAEgASgIUg5pbmNsdWRlUm'
    'V2b2tlZA==');

@$core.Deprecated('Use listDevicesResponseDescriptor instead')
const ListDevicesResponse$json = {
  '1': 'ListDevicesResponse',
  '2': [
    {
      '1': 'devices',
      '3': 1,
      '4': 3,
      '5': 11,
      '6': '.buffer.v1.DeviceInfo',
      '10': 'devices'
    },
    {'1': 'current_epoch', '3': 2, '4': 1, '5': 13, '10': 'currentEpoch'},
    {
      '1': 'current_epoch_info',
      '3': 3,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.EpochInfo',
      '10': 'currentEpochInfo'
    },
    {
      '1': 'rotation_required',
      '3': 4,
      '4': 1,
      '5': 8,
      '10': 'rotationRequired'
    },
    {'1': 'min_live_epoch', '3': 5, '4': 1, '5': 13, '10': 'minLiveEpoch'},
  ],
};

/// Descriptor for `ListDevicesResponse`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List listDevicesResponseDescriptor = $convert.base64Decode(
    'ChNMaXN0RGV2aWNlc1Jlc3BvbnNlEi8KB2RldmljZXMYASADKAsyFS5idWZmZXIudjEuRGV2aW'
    'NlSW5mb1IHZGV2aWNlcxIjCg1jdXJyZW50X2Vwb2NoGAIgASgNUgxjdXJyZW50RXBvY2gSQgoS'
    'Y3VycmVudF9lcG9jaF9pbmZvGAMgASgLMhQuYnVmZmVyLnYxLkVwb2NoSW5mb1IQY3VycmVudE'
    'Vwb2NoSW5mbxIrChFyb3RhdGlvbl9yZXF1aXJlZBgEIAEoCFIQcm90YXRpb25SZXF1aXJlZBIk'
    'Cg5taW5fbGl2ZV9lcG9jaBgFIAEoDVIMbWluTGl2ZUVwb2No');

@$core.Deprecated('Use createEpochRequestDescriptor instead')
const CreateEpochRequest$json = {
  '1': 'CreateEpochRequest',
  '2': [
    {'1': 'epoch', '3': 1, '4': 1, '5': 13, '10': 'epoch'},
    {
      '1': 'reason',
      '3': 2,
      '4': 1,
      '5': 14,
      '6': '.buffer.v1.EpochReason',
      '10': 'reason'
    },
    {
      '1': 'envelopes',
      '3': 3,
      '4': 3,
      '5': 11,
      '6': '.buffer.v1.KeyEnvelope',
      '10': 'envelopes'
    },
  ],
};

/// Descriptor for `CreateEpochRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List createEpochRequestDescriptor = $convert.base64Decode(
    'ChJDcmVhdGVFcG9jaFJlcXVlc3QSFAoFZXBvY2gYASABKA1SBWVwb2NoEi4KBnJlYXNvbhgCIA'
    'EoDjIWLmJ1ZmZlci52MS5FcG9jaFJlYXNvblIGcmVhc29uEjQKCWVudmVsb3BlcxgDIAMoCzIW'
    'LmJ1ZmZlci52MS5LZXlFbnZlbG9wZVIJZW52ZWxvcGVz');

@$core.Deprecated('Use createEpochResponseDescriptor instead')
const CreateEpochResponse$json = {
  '1': 'CreateEpochResponse',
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

/// Descriptor for `CreateEpochResponse`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List createEpochResponseDescriptor = $convert.base64Decode(
    'ChNDcmVhdGVFcG9jaFJlc3BvbnNlEioKBWVwb2NoGAEgASgLMhQuYnVmZmVyLnYxLkVwb2NoSW'
    '5mb1IFZXBvY2g=');

@$core.Deprecated('Use submitEnvelopesRequestDescriptor instead')
const SubmitEnvelopesRequest$json = {
  '1': 'SubmitEnvelopesRequest',
  '2': [
    {
      '1': 'envelopes',
      '3': 1,
      '4': 3,
      '5': 11,
      '6': '.buffer.v1.KeyEnvelope',
      '10': 'envelopes'
    },
  ],
};

/// Descriptor for `SubmitEnvelopesRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List submitEnvelopesRequestDescriptor =
    $convert.base64Decode(
        'ChZTdWJtaXRFbnZlbG9wZXNSZXF1ZXN0EjQKCWVudmVsb3BlcxgBIAMoCzIWLmJ1ZmZlci52MS'
        '5LZXlFbnZlbG9wZVIJZW52ZWxvcGVz');

@$core.Deprecated('Use submitEnvelopesResponseDescriptor instead')
const SubmitEnvelopesResponse$json = {
  '1': 'SubmitEnvelopesResponse',
  '2': [
    {'1': 'stored', '3': 1, '4': 1, '5': 13, '10': 'stored'},
  ],
};

/// Descriptor for `SubmitEnvelopesResponse`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List submitEnvelopesResponseDescriptor =
    $convert.base64Decode(
        'ChdTdWJtaXRFbnZlbG9wZXNSZXNwb25zZRIWCgZzdG9yZWQYASABKA1SBnN0b3JlZA==');

@$core.Deprecated('Use getEnvelopesRequestDescriptor instead')
const GetEnvelopesRequest$json = {
  '1': 'GetEnvelopesRequest',
  '2': [
    {'1': 'min_epoch', '3': 1, '4': 1, '5': 13, '10': 'minEpoch'},
  ],
};

/// Descriptor for `GetEnvelopesRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List getEnvelopesRequestDescriptor =
    $convert.base64Decode(
        'ChNHZXRFbnZlbG9wZXNSZXF1ZXN0EhsKCW1pbl9lcG9jaBgBIAEoDVIIbWluRXBvY2g=');

@$core.Deprecated('Use getEnvelopesResponseDescriptor instead')
const GetEnvelopesResponse$json = {
  '1': 'GetEnvelopesResponse',
  '2': [
    {
      '1': 'envelopes',
      '3': 1,
      '4': 3,
      '5': 11,
      '6': '.buffer.v1.KeyEnvelope',
      '10': 'envelopes'
    },
  ],
};

/// Descriptor for `GetEnvelopesResponse`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List getEnvelopesResponseDescriptor = $convert.base64Decode(
    'ChRHZXRFbnZlbG9wZXNSZXNwb25zZRI0CgllbnZlbG9wZXMYASADKAsyFi5idWZmZXIudjEuS2'
    'V5RW52ZWxvcGVSCWVudmVsb3Blcw==');

@$core.Deprecated('Use requestKeyRequestDescriptor instead')
const RequestKeyRequest$json = {
  '1': 'RequestKeyRequest',
  '2': [
    {'1': 'epoch', '3': 1, '4': 1, '5': 13, '10': 'epoch'},
  ],
};

/// Descriptor for `RequestKeyRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List requestKeyRequestDescriptor = $convert
    .base64Decode('ChFSZXF1ZXN0S2V5UmVxdWVzdBIUCgVlcG9jaBgBIAEoDVIFZXBvY2g=');

@$core.Deprecated('Use requestKeyResponseDescriptor instead')
const RequestKeyResponse$json = {
  '1': 'RequestKeyResponse',
  '2': [
    {'1': 'online_devices', '3': 1, '4': 1, '5': 13, '10': 'onlineDevices'},
  ],
};

/// Descriptor for `RequestKeyResponse`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List requestKeyResponseDescriptor = $convert.base64Decode(
    'ChJSZXF1ZXN0S2V5UmVzcG9uc2USJQoOb25saW5lX2RldmljZXMYASABKA1SDW9ubGluZURldm'
    'ljZXM=');

@$core.Deprecated('Use revokeDeviceRequestDescriptor instead')
const RevokeDeviceRequest$json = {
  '1': 'RevokeDeviceRequest',
  '2': [
    {'1': 'device_id', '3': 1, '4': 1, '5': 9, '10': 'deviceId'},
  ],
};

/// Descriptor for `RevokeDeviceRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List revokeDeviceRequestDescriptor =
    $convert.base64Decode(
        'ChNSZXZva2VEZXZpY2VSZXF1ZXN0EhsKCWRldmljZV9pZBgBIAEoCVIIZGV2aWNlSWQ=');

@$core.Deprecated('Use revokeDeviceResponseDescriptor instead')
const RevokeDeviceResponse$json = {
  '1': 'RevokeDeviceResponse',
  '2': [
    {
      '1': 'rotation_required',
      '3': 1,
      '4': 1,
      '5': 8,
      '10': 'rotationRequired'
    },
  ],
};

/// Descriptor for `RevokeDeviceResponse`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List revokeDeviceResponseDescriptor = $convert.base64Decode(
    'ChRSZXZva2VEZXZpY2VSZXNwb25zZRIrChFyb3RhdGlvbl9yZXF1aXJlZBgBIAEoCFIQcm90YX'
    'Rpb25SZXF1aXJlZA==');

@$core.Deprecated('Use renameDeviceRequestDescriptor instead')
const RenameDeviceRequest$json = {
  '1': 'RenameDeviceRequest',
  '2': [
    {'1': 'device_id', '3': 1, '4': 1, '5': 9, '10': 'deviceId'},
    {'1': 'display_name', '3': 2, '4': 1, '5': 9, '10': 'displayName'},
  ],
};

/// Descriptor for `RenameDeviceRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List renameDeviceRequestDescriptor = $convert.base64Decode(
    'ChNSZW5hbWVEZXZpY2VSZXF1ZXN0EhsKCWRldmljZV9pZBgBIAEoCVIIZGV2aWNlSWQSIQoMZG'
    'lzcGxheV9uYW1lGAIgASgJUgtkaXNwbGF5TmFtZQ==');

@$core.Deprecated('Use renameDeviceResponseDescriptor instead')
const RenameDeviceResponse$json = {
  '1': 'RenameDeviceResponse',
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

/// Descriptor for `RenameDeviceResponse`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List renameDeviceResponseDescriptor = $convert.base64Decode(
    'ChRSZW5hbWVEZXZpY2VSZXNwb25zZRItCgZkZXZpY2UYASABKAsyFS5idWZmZXIudjEuRGV2aW'
    'NlSW5mb1IGZGV2aWNl');

@$core.Deprecated('Use registerSigningKeyRequestDescriptor instead')
const RegisterSigningKeyRequest$json = {
  '1': 'RegisterSigningKeyRequest',
  '2': [
    {
      '1': 'signing_public_key',
      '3': 1,
      '4': 1,
      '5': 12,
      '10': 'signingPublicKey'
    },
    {
      '1': 'signing_key_proof',
      '3': 2,
      '4': 1,
      '5': 12,
      '10': 'signingKeyProof'
    },
  ],
};

/// Descriptor for `RegisterSigningKeyRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List registerSigningKeyRequestDescriptor = $convert.base64Decode(
    'ChlSZWdpc3RlclNpZ25pbmdLZXlSZXF1ZXN0EiwKEnNpZ25pbmdfcHVibGljX2tleRgBIAEoDF'
    'IQc2lnbmluZ1B1YmxpY0tleRIqChFzaWduaW5nX2tleV9wcm9vZhgCIAEoDFIPc2lnbmluZ0tl'
    'eVByb29m');

@$core.Deprecated('Use registerSigningKeyResponseDescriptor instead')
const RegisterSigningKeyResponse$json = {
  '1': 'RegisterSigningKeyResponse',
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

/// Descriptor for `RegisterSigningKeyResponse`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List registerSigningKeyResponseDescriptor =
    $convert.base64Decode(
        'ChpSZWdpc3RlclNpZ25pbmdLZXlSZXNwb25zZRItCgZkZXZpY2UYASABKAsyFS5idWZmZXIudj'
        'EuRGV2aWNlSW5mb1IGZGV2aWNl');

@$core.Deprecated('Use listEpochsRequestDescriptor instead')
const ListEpochsRequest$json = {
  '1': 'ListEpochsRequest',
};

/// Descriptor for `ListEpochsRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List listEpochsRequestDescriptor =
    $convert.base64Decode('ChFMaXN0RXBvY2hzUmVxdWVzdA==');

@$core.Deprecated('Use listEpochsResponseDescriptor instead')
const ListEpochsResponse$json = {
  '1': 'ListEpochsResponse',
  '2': [
    {
      '1': 'epochs',
      '3': 1,
      '4': 3,
      '5': 11,
      '6': '.buffer.v1.EpochInfo',
      '10': 'epochs'
    },
    {'1': 'current_epoch', '3': 2, '4': 1, '5': 13, '10': 'currentEpoch'},
    {'1': 'min_live_epoch', '3': 3, '4': 1, '5': 13, '10': 'minLiveEpoch'},
  ],
};

/// Descriptor for `ListEpochsResponse`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List listEpochsResponseDescriptor = $convert.base64Decode(
    'ChJMaXN0RXBvY2hzUmVzcG9uc2USLAoGZXBvY2hzGAEgAygLMhQuYnVmZmVyLnYxLkVwb2NoSW'
    '5mb1IGZXBvY2hzEiMKDWN1cnJlbnRfZXBvY2gYAiABKA1SDGN1cnJlbnRFcG9jaBIkCg5taW5f'
    'bGl2ZV9lcG9jaBgDIAEoDVIMbWluTGl2ZUVwb2No');
