// This is a generated file - do not edit.
//
// Generated from buffer/v1/clips.proto.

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

@$core.Deprecated('Use clipHeaderDescriptor instead')
const ClipHeader$json = {
  '1': 'ClipHeader',
  '2': [
    {'1': 'clip_id', '3': 1, '4': 1, '5': 9, '10': 'clipId'},
    {'1': 'epoch', '3': 2, '4': 1, '5': 13, '10': 'epoch'},
    {'1': 'sender_device_id', '3': 3, '4': 1, '5': 9, '10': 'senderDeviceId'},
    {
      '1': 'kind',
      '3': 4,
      '4': 1,
      '5': 14,
      '6': '.buffer.v1.ClipKind',
      '10': 'kind'
    },
    {'1': 'mime', '3': 5, '4': 1, '5': 9, '10': 'mime'},
    {'1': 'plaintext_size', '3': 6, '4': 1, '5': 4, '10': 'plaintextSize'},
    {'1': 'chunk_size', '3': 7, '4': 1, '5': 13, '10': 'chunkSize'},
    {'1': 'chunk_count', '3': 8, '4': 1, '5': 13, '10': 'chunkCount'},
    {'1': 'nonce_prefix', '3': 9, '4': 1, '5': 12, '10': 'noncePrefix'},
    {
      '1': 'created_at',
      '3': 10,
      '4': 1,
      '5': 11,
      '6': '.google.protobuf.Timestamp',
      '10': 'createdAt'
    },
    {
      '1': 'sensitive_ttl_seconds',
      '3': 11,
      '4': 1,
      '5': 13,
      '10': 'sensitiveTtlSeconds'
    },
  ],
};

/// Descriptor for `ClipHeader`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List clipHeaderDescriptor = $convert.base64Decode(
    'CgpDbGlwSGVhZGVyEhcKB2NsaXBfaWQYASABKAlSBmNsaXBJZBIUCgVlcG9jaBgCIAEoDVIFZX'
    'BvY2gSKAoQc2VuZGVyX2RldmljZV9pZBgDIAEoCVIOc2VuZGVyRGV2aWNlSWQSJwoEa2luZBgE'
    'IAEoDjITLmJ1ZmZlci52MS5DbGlwS2luZFIEa2luZBISCgRtaW1lGAUgASgJUgRtaW1lEiUKDn'
    'BsYWludGV4dF9zaXplGAYgASgEUg1wbGFpbnRleHRTaXplEh0KCmNodW5rX3NpemUYByABKA1S'
    'CWNodW5rU2l6ZRIfCgtjaHVua19jb3VudBgIIAEoDVIKY2h1bmtDb3VudBIhCgxub25jZV9wcm'
    'VmaXgYCSABKAxSC25vbmNlUHJlZml4EjkKCmNyZWF0ZWRfYXQYCiABKAsyGi5nb29nbGUucHJv'
    'dG9idWYuVGltZXN0YW1wUgljcmVhdGVkQXQSMgoVc2Vuc2l0aXZlX3R0bF9zZWNvbmRzGAsgAS'
    'gNUhNzZW5zaXRpdmVUdGxTZWNvbmRz');

@$core.Deprecated('Use contentSignatureDescriptor instead')
const ContentSignature$json = {
  '1': 'ContentSignature',
  '2': [
    {'1': 'signature', '3': 1, '4': 1, '5': 12, '10': 'signature'},
  ],
};

/// Descriptor for `ContentSignature`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List contentSignatureDescriptor = $convert.base64Decode(
    'ChBDb250ZW50U2lnbmF0dXJlEhwKCXNpZ25hdHVyZRgBIAEoDFIJc2lnbmF0dXJl');

@$core.Deprecated('Use encryptedChunkDescriptor instead')
const EncryptedChunk$json = {
  '1': 'EncryptedChunk',
  '2': [
    {'1': 'index', '3': 1, '4': 1, '5': 13, '10': 'index'},
    {'1': 'is_last', '3': 2, '4': 1, '5': 8, '10': 'isLast'},
    {'1': 'ciphertext', '3': 3, '4': 1, '5': 12, '10': 'ciphertext'},
  ],
};

/// Descriptor for `EncryptedChunk`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List encryptedChunkDescriptor = $convert.base64Decode(
    'Cg5FbmNyeXB0ZWRDaHVuaxIUCgVpbmRleBgBIAEoDVIFaW5kZXgSFwoHaXNfbGFzdBgCIAEoCF'
    'IGaXNMYXN0Eh4KCmNpcGhlcnRleHQYAyABKAxSCmNpcGhlcnRleHQ=');

@$core.Deprecated('Use clipInfoDescriptor instead')
const ClipInfo$json = {
  '1': 'ClipInfo',
  '2': [
    {
      '1': 'header',
      '3': 1,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.ClipHeader',
      '10': 'header'
    },
    {
      '1': 'received_at',
      '3': 2,
      '4': 1,
      '5': 11,
      '6': '.google.protobuf.Timestamp',
      '10': 'receivedAt'
    },
    {
      '1': 'sender_display_name',
      '3': 3,
      '4': 1,
      '5': 9,
      '10': 'senderDisplayName'
    },
    {'1': 'ciphertext_size', '3': 4, '4': 1, '5': 4, '10': 'ciphertextSize'},
    {
      '1': 'sender_platform',
      '3': 5,
      '4': 1,
      '5': 14,
      '6': '.buffer.v1.Platform',
      '10': 'senderPlatform'
    },
    {'1': 'pinned', '3': 6, '4': 1, '5': 8, '10': 'pinned'},
    {
      '1': 'pinned_at',
      '3': 7,
      '4': 1,
      '5': 11,
      '6': '.google.protobuf.Timestamp',
      '10': 'pinnedAt'
    },
    {
      '1': 'pinned_by_device_id',
      '3': 8,
      '4': 1,
      '5': 9,
      '10': 'pinnedByDeviceId'
    },
    {
      '1': 'expires_at',
      '3': 9,
      '4': 1,
      '5': 11,
      '6': '.google.protobuf.Timestamp',
      '10': 'expiresAt'
    },
    {'1': 'signed', '3': 10, '4': 1, '5': 8, '10': 'signed'},
  ],
};

/// Descriptor for `ClipInfo`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List clipInfoDescriptor = $convert.base64Decode(
    'CghDbGlwSW5mbxItCgZoZWFkZXIYASABKAsyFS5idWZmZXIudjEuQ2xpcEhlYWRlclIGaGVhZG'
    'VyEjsKC3JlY2VpdmVkX2F0GAIgASgLMhouZ29vZ2xlLnByb3RvYnVmLlRpbWVzdGFtcFIKcmVj'
    'ZWl2ZWRBdBIuChNzZW5kZXJfZGlzcGxheV9uYW1lGAMgASgJUhFzZW5kZXJEaXNwbGF5TmFtZR'
    'InCg9jaXBoZXJ0ZXh0X3NpemUYBCABKARSDmNpcGhlcnRleHRTaXplEjwKD3NlbmRlcl9wbGF0'
    'Zm9ybRgFIAEoDjITLmJ1ZmZlci52MS5QbGF0Zm9ybVIOc2VuZGVyUGxhdGZvcm0SFgoGcGlubm'
    'VkGAYgASgIUgZwaW5uZWQSNwoJcGlubmVkX2F0GAcgASgLMhouZ29vZ2xlLnByb3RvYnVmLlRp'
    'bWVzdGFtcFIIcGlubmVkQXQSLQoTcGlubmVkX2J5X2RldmljZV9pZBgIIAEoCVIQcGlubmVkQn'
    'lEZXZpY2VJZBI5CgpleHBpcmVzX2F0GAkgASgLMhouZ29vZ2xlLnByb3RvYnVmLlRpbWVzdGFt'
    'cFIJZXhwaXJlc0F0EhYKBnNpZ25lZBgKIAEoCFIGc2lnbmVk');

@$core.Deprecated('Use pushRequestDescriptor instead')
const PushRequest$json = {
  '1': 'PushRequest',
  '2': [
    {
      '1': 'header',
      '3': 1,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.ClipHeader',
      '9': 0,
      '10': 'header'
    },
    {
      '1': 'chunk',
      '3': 2,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.EncryptedChunk',
      '9': 0,
      '10': 'chunk'
    },
    {
      '1': 'signature',
      '3': 3,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.ContentSignature',
      '9': 0,
      '10': 'signature'
    },
  ],
  '8': [
    {'1': 'msg'},
  ],
};

/// Descriptor for `PushRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List pushRequestDescriptor = $convert.base64Decode(
    'CgtQdXNoUmVxdWVzdBIvCgZoZWFkZXIYASABKAsyFS5idWZmZXIudjEuQ2xpcEhlYWRlckgAUg'
    'ZoZWFkZXISMQoFY2h1bmsYAiABKAsyGS5idWZmZXIudjEuRW5jcnlwdGVkQ2h1bmtIAFIFY2h1'
    'bmsSOwoJc2lnbmF0dXJlGAMgASgLMhsuYnVmZmVyLnYxLkNvbnRlbnRTaWduYXR1cmVIAFIJc2'
    'lnbmF0dXJlQgUKA21zZw==');

@$core.Deprecated('Use pushResponseDescriptor instead')
const PushResponse$json = {
  '1': 'PushResponse',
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

/// Descriptor for `PushResponse`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List pushResponseDescriptor = $convert.base64Decode(
    'CgxQdXNoUmVzcG9uc2USJwoEY2xpcBgBIAEoCzITLmJ1ZmZlci52MS5DbGlwSW5mb1IEY2xpcA'
    '==');

@$core.Deprecated('Use fetchRequestDescriptor instead')
const FetchRequest$json = {
  '1': 'FetchRequest',
  '2': [
    {'1': 'clip_id', '3': 1, '4': 1, '5': 9, '10': 'clipId'},
    {
      '1': 'include_signature',
      '3': 2,
      '4': 1,
      '5': 8,
      '10': 'includeSignature'
    },
  ],
};

/// Descriptor for `FetchRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List fetchRequestDescriptor = $convert.base64Decode(
    'CgxGZXRjaFJlcXVlc3QSFwoHY2xpcF9pZBgBIAEoCVIGY2xpcElkEisKEWluY2x1ZGVfc2lnbm'
    'F0dXJlGAIgASgIUhBpbmNsdWRlU2lnbmF0dXJl');

@$core.Deprecated('Use fetchResponseDescriptor instead')
const FetchResponse$json = {
  '1': 'FetchResponse',
  '2': [
    {
      '1': 'info',
      '3': 1,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.ClipInfo',
      '9': 0,
      '10': 'info'
    },
    {
      '1': 'chunk',
      '3': 2,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.EncryptedChunk',
      '9': 0,
      '10': 'chunk'
    },
    {
      '1': 'signature',
      '3': 3,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.ContentSignature',
      '9': 0,
      '10': 'signature'
    },
  ],
  '8': [
    {'1': 'msg'},
  ],
};

/// Descriptor for `FetchResponse`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List fetchResponseDescriptor = $convert.base64Decode(
    'Cg1GZXRjaFJlc3BvbnNlEikKBGluZm8YASABKAsyEy5idWZmZXIudjEuQ2xpcEluZm9IAFIEaW'
    '5mbxIxCgVjaHVuaxgCIAEoCzIZLmJ1ZmZlci52MS5FbmNyeXB0ZWRDaHVua0gAUgVjaHVuaxI7'
    'CglzaWduYXR1cmUYAyABKAsyGy5idWZmZXIudjEuQ29udGVudFNpZ25hdHVyZUgAUglzaWduYX'
    'R1cmVCBQoDbXNn');

@$core.Deprecated('Use listHistoryRequestDescriptor instead')
const ListHistoryRequest$json = {
  '1': 'ListHistoryRequest',
  '2': [
    {'1': 'limit', '3': 1, '4': 1, '5': 13, '10': 'limit'},
  ],
};

/// Descriptor for `ListHistoryRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List listHistoryRequestDescriptor = $convert
    .base64Decode('ChJMaXN0SGlzdG9yeVJlcXVlc3QSFAoFbGltaXQYASABKA1SBWxpbWl0');

@$core.Deprecated('Use listHistoryResponseDescriptor instead')
const ListHistoryResponse$json = {
  '1': 'ListHistoryResponse',
  '2': [
    {
      '1': 'clips',
      '3': 1,
      '4': 3,
      '5': 11,
      '6': '.buffer.v1.ClipInfo',
      '10': 'clips'
    },
  ],
};

/// Descriptor for `ListHistoryResponse`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List listHistoryResponseDescriptor = $convert.base64Decode(
    'ChNMaXN0SGlzdG9yeVJlc3BvbnNlEikKBWNsaXBzGAEgAygLMhMuYnVmZmVyLnYxLkNsaXBJbm'
    'ZvUgVjbGlwcw==');

@$core.Deprecated('Use deleteClipRequestDescriptor instead')
const DeleteClipRequest$json = {
  '1': 'DeleteClipRequest',
  '2': [
    {'1': 'clip_id', '3': 1, '4': 1, '5': 9, '10': 'clipId'},
  ],
};

/// Descriptor for `DeleteClipRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List deleteClipRequestDescriptor = $convert.base64Decode(
    'ChFEZWxldGVDbGlwUmVxdWVzdBIXCgdjbGlwX2lkGAEgASgJUgZjbGlwSWQ=');

@$core.Deprecated('Use deleteClipResponseDescriptor instead')
const DeleteClipResponse$json = {
  '1': 'DeleteClipResponse',
};

/// Descriptor for `DeleteClipResponse`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List deleteClipResponseDescriptor =
    $convert.base64Decode('ChJEZWxldGVDbGlwUmVzcG9uc2U=');

@$core.Deprecated('Use pinClipRequestDescriptor instead')
const PinClipRequest$json = {
  '1': 'PinClipRequest',
  '2': [
    {'1': 'clip_id', '3': 1, '4': 1, '5': 9, '10': 'clipId'},
    {'1': 'pinned', '3': 2, '4': 1, '5': 8, '10': 'pinned'},
  ],
};

/// Descriptor for `PinClipRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List pinClipRequestDescriptor = $convert.base64Decode(
    'Cg5QaW5DbGlwUmVxdWVzdBIXCgdjbGlwX2lkGAEgASgJUgZjbGlwSWQSFgoGcGlubmVkGAIgAS'
    'gIUgZwaW5uZWQ=');

@$core.Deprecated('Use pinClipResponseDescriptor instead')
const PinClipResponse$json = {
  '1': 'PinClipResponse',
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

/// Descriptor for `PinClipResponse`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List pinClipResponseDescriptor = $convert.base64Decode(
    'Cg9QaW5DbGlwUmVzcG9uc2USJwoEY2xpcBgBIAEoCzITLmJ1ZmZlci52MS5DbGlwSW5mb1IEY2'
    'xpcA==');
