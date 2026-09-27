// This is a generated file - do not edit.
//
// Generated from buffer/v1/files.proto.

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

@$core.Deprecated('Use fileHeaderDescriptor instead')
const FileHeader$json = {
  '1': 'FileHeader',
  '2': [
    {'1': 'file_id', '3': 1, '4': 1, '5': 9, '10': 'fileId'},
    {'1': 'epoch', '3': 2, '4': 1, '5': 13, '10': 'epoch'},
    {'1': 'sender_device_id', '3': 3, '4': 1, '5': 9, '10': 'senderDeviceId'},
    {'1': 'plaintext_size', '3': 4, '4': 1, '5': 4, '10': 'plaintextSize'},
    {'1': 'chunk_size', '3': 5, '4': 1, '5': 13, '10': 'chunkSize'},
    {'1': 'chunk_count', '3': 6, '4': 1, '5': 13, '10': 'chunkCount'},
    {'1': 'nonce_prefix', '3': 7, '4': 1, '5': 12, '10': 'noncePrefix'},
    {
      '1': 'created_at',
      '3': 8,
      '4': 1,
      '5': 11,
      '6': '.google.protobuf.Timestamp',
      '10': 'createdAt'
    },
    {'1': 'meta_nonce', '3': 9, '4': 1, '5': 12, '10': 'metaNonce'},
    {'1': 'encrypted_meta', '3': 10, '4': 1, '5': 12, '10': 'encryptedMeta'},
  ],
};

/// Descriptor for `FileHeader`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List fileHeaderDescriptor = $convert.base64Decode(
    'CgpGaWxlSGVhZGVyEhcKB2ZpbGVfaWQYASABKAlSBmZpbGVJZBIUCgVlcG9jaBgCIAEoDVIFZX'
    'BvY2gSKAoQc2VuZGVyX2RldmljZV9pZBgDIAEoCVIOc2VuZGVyRGV2aWNlSWQSJQoOcGxhaW50'
    'ZXh0X3NpemUYBCABKARSDXBsYWludGV4dFNpemUSHQoKY2h1bmtfc2l6ZRgFIAEoDVIJY2h1bm'
    'tTaXplEh8KC2NodW5rX2NvdW50GAYgASgNUgpjaHVua0NvdW50EiEKDG5vbmNlX3ByZWZpeBgH'
    'IAEoDFILbm9uY2VQcmVmaXgSOQoKY3JlYXRlZF9hdBgIIAEoCzIaLmdvb2dsZS5wcm90b2J1Zi'
    '5UaW1lc3RhbXBSCWNyZWF0ZWRBdBIdCgptZXRhX25vbmNlGAkgASgMUgltZXRhTm9uY2USJQoO'
    'ZW5jcnlwdGVkX21ldGEYCiABKAxSDWVuY3J5cHRlZE1ldGE=');

@$core.Deprecated('Use fileInfoDescriptor instead')
const FileInfo$json = {
  '1': 'FileInfo',
  '2': [
    {
      '1': 'header',
      '3': 1,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.FileHeader',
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
      '1': 'expires_at',
      '3': 3,
      '4': 1,
      '5': 11,
      '6': '.google.protobuf.Timestamp',
      '10': 'expiresAt'
    },
    {
      '1': 'sender_display_name',
      '3': 4,
      '4': 1,
      '5': 9,
      '10': 'senderDisplayName'
    },
    {
      '1': 'sender_platform',
      '3': 5,
      '4': 1,
      '5': 14,
      '6': '.buffer.v1.Platform',
      '10': 'senderPlatform'
    },
    {'1': 'ciphertext_size', '3': 6, '4': 1, '5': 4, '10': 'ciphertextSize'},
  ],
};

/// Descriptor for `FileInfo`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List fileInfoDescriptor = $convert.base64Decode(
    'CghGaWxlSW5mbxItCgZoZWFkZXIYASABKAsyFS5idWZmZXIudjEuRmlsZUhlYWRlclIGaGVhZG'
    'VyEjsKC3JlY2VpdmVkX2F0GAIgASgLMhouZ29vZ2xlLnByb3RvYnVmLlRpbWVzdGFtcFIKcmVj'
    'ZWl2ZWRBdBI5CgpleHBpcmVzX2F0GAMgASgLMhouZ29vZ2xlLnByb3RvYnVmLlRpbWVzdGFtcF'
    'IJZXhwaXJlc0F0Ei4KE3NlbmRlcl9kaXNwbGF5X25hbWUYBCABKAlSEXNlbmRlckRpc3BsYXlO'
    'YW1lEjwKD3NlbmRlcl9wbGF0Zm9ybRgFIAEoDjITLmJ1ZmZlci52MS5QbGF0Zm9ybVIOc2VuZG'
    'VyUGxhdGZvcm0SJwoPY2lwaGVydGV4dF9zaXplGAYgASgEUg5jaXBoZXJ0ZXh0U2l6ZQ==');

@$core.Deprecated('Use uploadRequestDescriptor instead')
const UploadRequest$json = {
  '1': 'UploadRequest',
  '2': [
    {
      '1': 'header',
      '3': 1,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.FileHeader',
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
  ],
  '8': [
    {'1': 'msg'},
  ],
};

/// Descriptor for `UploadRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List uploadRequestDescriptor = $convert.base64Decode(
    'Cg1VcGxvYWRSZXF1ZXN0Ei8KBmhlYWRlchgBIAEoCzIVLmJ1ZmZlci52MS5GaWxlSGVhZGVySA'
    'BSBmhlYWRlchIxCgVjaHVuaxgCIAEoCzIZLmJ1ZmZlci52MS5FbmNyeXB0ZWRDaHVua0gAUgVj'
    'aHVua0IFCgNtc2c=');

@$core.Deprecated('Use uploadResponseDescriptor instead')
const UploadResponse$json = {
  '1': 'UploadResponse',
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

/// Descriptor for `UploadResponse`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List uploadResponseDescriptor = $convert.base64Decode(
    'Cg5VcGxvYWRSZXNwb25zZRInCgRmaWxlGAEgASgLMhMuYnVmZmVyLnYxLkZpbGVJbmZvUgRmaW'
    'xl');

@$core.Deprecated('Use listFilesRequestDescriptor instead')
const ListFilesRequest$json = {
  '1': 'ListFilesRequest',
  '2': [
    {'1': 'page_size', '3': 1, '4': 1, '5': 13, '10': 'pageSize'},
    {'1': 'page_token', '3': 2, '4': 1, '5': 9, '10': 'pageToken'},
  ],
};

/// Descriptor for `ListFilesRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List listFilesRequestDescriptor = $convert.base64Decode(
    'ChBMaXN0RmlsZXNSZXF1ZXN0EhsKCXBhZ2Vfc2l6ZRgBIAEoDVIIcGFnZVNpemUSHQoKcGFnZV'
    '90b2tlbhgCIAEoCVIJcGFnZVRva2Vu');

@$core.Deprecated('Use listFilesResponseDescriptor instead')
const ListFilesResponse$json = {
  '1': 'ListFilesResponse',
  '2': [
    {
      '1': 'files',
      '3': 1,
      '4': 3,
      '5': 11,
      '6': '.buffer.v1.FileInfo',
      '10': 'files'
    },
    {'1': 'next_page_token', '3': 2, '4': 1, '5': 9, '10': 'nextPageToken'},
    {'1': 'used_bytes', '3': 3, '4': 1, '5': 4, '10': 'usedBytes'},
    {'1': 'quota_bytes', '3': 4, '4': 1, '5': 4, '10': 'quotaBytes'},
  ],
};

/// Descriptor for `ListFilesResponse`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List listFilesResponseDescriptor = $convert.base64Decode(
    'ChFMaXN0RmlsZXNSZXNwb25zZRIpCgVmaWxlcxgBIAMoCzITLmJ1ZmZlci52MS5GaWxlSW5mb1'
    'IFZmlsZXMSJgoPbmV4dF9wYWdlX3Rva2VuGAIgASgJUg1uZXh0UGFnZVRva2VuEh0KCnVzZWRf'
    'Ynl0ZXMYAyABKARSCXVzZWRCeXRlcxIfCgtxdW90YV9ieXRlcxgEIAEoBFIKcXVvdGFCeXRlcw'
    '==');

@$core.Deprecated('Use downloadRequestDescriptor instead')
const DownloadRequest$json = {
  '1': 'DownloadRequest',
  '2': [
    {'1': 'file_id', '3': 1, '4': 1, '5': 9, '10': 'fileId'},
    {'1': 'from_chunk', '3': 2, '4': 1, '5': 13, '10': 'fromChunk'},
  ],
};

/// Descriptor for `DownloadRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List downloadRequestDescriptor = $convert.base64Decode(
    'Cg9Eb3dubG9hZFJlcXVlc3QSFwoHZmlsZV9pZBgBIAEoCVIGZmlsZUlkEh0KCmZyb21fY2h1bm'
    'sYAiABKA1SCWZyb21DaHVuaw==');

@$core.Deprecated('Use downloadResponseDescriptor instead')
const DownloadResponse$json = {
  '1': 'DownloadResponse',
  '2': [
    {
      '1': 'info',
      '3': 1,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.FileInfo',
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
  ],
  '8': [
    {'1': 'msg'},
  ],
};

/// Descriptor for `DownloadResponse`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List downloadResponseDescriptor = $convert.base64Decode(
    'ChBEb3dubG9hZFJlc3BvbnNlEikKBGluZm8YASABKAsyEy5idWZmZXIudjEuRmlsZUluZm9IAF'
    'IEaW5mbxIxCgVjaHVuaxgCIAEoCzIZLmJ1ZmZlci52MS5FbmNyeXB0ZWRDaHVua0gAUgVjaHVu'
    'a0IFCgNtc2c=');

@$core.Deprecated('Use deleteFileRequestDescriptor instead')
const DeleteFileRequest$json = {
  '1': 'DeleteFileRequest',
  '2': [
    {'1': 'file_id', '3': 1, '4': 1, '5': 9, '10': 'fileId'},
  ],
};

/// Descriptor for `DeleteFileRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List deleteFileRequestDescriptor = $convert.base64Decode(
    'ChFEZWxldGVGaWxlUmVxdWVzdBIXCgdmaWxlX2lkGAEgASgJUgZmaWxlSWQ=');

@$core.Deprecated('Use deleteFileResponseDescriptor instead')
const DeleteFileResponse$json = {
  '1': 'DeleteFileResponse',
};

/// Descriptor for `DeleteFileResponse`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List deleteFileResponseDescriptor =
    $convert.base64Decode('ChJEZWxldGVGaWxlUmVzcG9uc2U=');
