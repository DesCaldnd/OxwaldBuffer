// This is a generated file - do not edit.
//
// Generated from buffer/v1/lan.proto.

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

@$core.Deprecated('Use lanAckStatusDescriptor instead')
const LanAckStatus$json = {
  '1': 'LanAckStatus',
  '2': [
    {'1': 'LAN_ACK_STATUS_UNSPECIFIED', '2': 0},
    {'1': 'LAN_ACK_STATUS_ACCEPTED', '2': 1},
    {'1': 'LAN_ACK_STATUS_DUPLICATE', '2': 2},
    {'1': 'LAN_ACK_STATUS_REJECTED', '2': 3},
    {'1': 'LAN_ACK_STATUS_NOT_FOUND', '2': 4},
    {'1': 'LAN_ACK_STATUS_BUSY', '2': 5},
  ],
};

/// Descriptor for `LanAckStatus`. Decode as a `google.protobuf.EnumDescriptorProto`.
final $typed_data.Uint8List lanAckStatusDescriptor = $convert.base64Decode(
    'CgxMYW5BY2tTdGF0dXMSHgoaTEFOX0FDS19TVEFUVVNfVU5TUEVDSUZJRUQQABIbChdMQU5fQU'
    'NLX1NUQVRVU19BQ0NFUFRFRBABEhwKGExBTl9BQ0tfU1RBVFVTX0RVUExJQ0FURRACEhsKF0xB'
    'Tl9BQ0tfU1RBVFVTX1JFSkVDVEVEEAMSHAoYTEFOX0FDS19TVEFUVVNfTk9UX0ZPVU5EEAQSFw'
    'oTTEFOX0FDS19TVEFUVVNfQlVTWRAF');

@$core.Deprecated('Use lanBeaconDescriptor instead')
const LanBeacon$json = {
  '1': 'LanBeacon',
  '2': [
    {'1': 'device_id', '3': 1, '4': 1, '5': 9, '10': 'deviceId'},
    {'1': 'tcp_port', '3': 2, '4': 1, '5': 13, '10': 'tcpPort'},
    {'1': 'sent_at_ms', '3': 3, '4': 1, '5': 3, '10': 'sentAtMs'},
    {'1': 'reply', '3': 4, '4': 1, '5': 8, '10': 'reply'},
  ],
};

/// Descriptor for `LanBeacon`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List lanBeaconDescriptor = $convert.base64Decode(
    'CglMYW5CZWFjb24SGwoJZGV2aWNlX2lkGAEgASgJUghkZXZpY2VJZBIZCgh0Y3BfcG9ydBgCIA'
    'EoDVIHdGNwUG9ydBIcCgpzZW50X2F0X21zGAMgASgDUghzZW50QXRNcxIUCgVyZXBseRgEIAEo'
    'CFIFcmVwbHk=');

@$core.Deprecated('Use lanHelloDescriptor instead')
const LanHello$json = {
  '1': 'LanHello',
  '2': [
    {'1': 'version', '3': 1, '4': 1, '5': 13, '10': 'version'},
    {'1': 'device_id', '3': 2, '4': 1, '5': 9, '10': 'deviceId'},
    {
      '1': 'static_public_key',
      '3': 3,
      '4': 1,
      '5': 12,
      '10': 'staticPublicKey'
    },
    {
      '1': 'ephemeral_public_key',
      '3': 4,
      '4': 1,
      '5': 12,
      '10': 'ephemeralPublicKey'
    },
    {'1': 'nonce', '3': 5, '4': 1, '5': 12, '10': 'nonce'},
    {'1': 'mac', '3': 6, '4': 1, '5': 12, '10': 'mac'},
  ],
};

/// Descriptor for `LanHello`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List lanHelloDescriptor = $convert.base64Decode(
    'CghMYW5IZWxsbxIYCgd2ZXJzaW9uGAEgASgNUgd2ZXJzaW9uEhsKCWRldmljZV9pZBgCIAEoCV'
    'IIZGV2aWNlSWQSKgoRc3RhdGljX3B1YmxpY19rZXkYAyABKAxSD3N0YXRpY1B1YmxpY0tleRIw'
    'ChRlcGhlbWVyYWxfcHVibGljX2tleRgEIAEoDFISZXBoZW1lcmFsUHVibGljS2V5EhQKBW5vbm'
    'NlGAUgASgMUgVub25jZRIQCgNtYWMYBiABKAxSA21hYw==');

@$core.Deprecated('Use lanFinishDescriptor instead')
const LanFinish$json = {
  '1': 'LanFinish',
  '2': [
    {'1': 'mac', '3': 1, '4': 1, '5': 12, '10': 'mac'},
  ],
};

/// Descriptor for `LanFinish`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List lanFinishDescriptor =
    $convert.base64Decode('CglMYW5GaW5pc2gSEAoDbWFjGAEgASgMUgNtYWM=');

@$core.Deprecated('Use lanFrameDescriptor instead')
const LanFrame$json = {
  '1': 'LanFrame',
  '2': [
    {
      '1': 'clip',
      '3': 1,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.FetchResponse',
      '9': 0,
      '10': 'clip'
    },
    {
      '1': 'end',
      '3': 2,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.LanClipEnd',
      '9': 0,
      '10': 'end'
    },
    {
      '1': 'ack',
      '3': 3,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.LanAck',
      '9': 0,
      '10': 'ack'
    },
    {
      '1': 'file_announce',
      '3': 4,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.LanFileAnnounce',
      '9': 0,
      '10': 'fileAnnounce'
    },
    {
      '1': 'file_request',
      '3': 5,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.LanFileRequest',
      '9': 0,
      '10': 'fileRequest'
    },
    {
      '1': 'file',
      '3': 6,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.DownloadResponse',
      '9': 0,
      '10': 'file'
    },
  ],
  '8': [
    {'1': 'msg'},
  ],
};

/// Descriptor for `LanFrame`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List lanFrameDescriptor = $convert.base64Decode(
    'CghMYW5GcmFtZRIuCgRjbGlwGAEgASgLMhguYnVmZmVyLnYxLkZldGNoUmVzcG9uc2VIAFIEY2'
    'xpcBIpCgNlbmQYAiABKAsyFS5idWZmZXIudjEuTGFuQ2xpcEVuZEgAUgNlbmQSJQoDYWNrGAMg'
    'ASgLMhEuYnVmZmVyLnYxLkxhbkFja0gAUgNhY2sSQQoNZmlsZV9hbm5vdW5jZRgEIAEoCzIaLm'
    'J1ZmZlci52MS5MYW5GaWxlQW5ub3VuY2VIAFIMZmlsZUFubm91bmNlEj4KDGZpbGVfcmVxdWVz'
    'dBgFIAEoCzIZLmJ1ZmZlci52MS5MYW5GaWxlUmVxdWVzdEgAUgtmaWxlUmVxdWVzdBIxCgRmaW'
    'xlGAYgASgLMhsuYnVmZmVyLnYxLkRvd25sb2FkUmVzcG9uc2VIAFIEZmlsZUIFCgNtc2c=');

@$core.Deprecated('Use lanFileAnnounceDescriptor instead')
const LanFileAnnounce$json = {
  '1': 'LanFileAnnounce',
  '2': [
    {
      '1': 'info',
      '3': 1,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.FileInfo',
      '10': 'info'
    },
  ],
};

/// Descriptor for `LanFileAnnounce`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List lanFileAnnounceDescriptor = $convert.base64Decode(
    'Cg9MYW5GaWxlQW5ub3VuY2USJwoEaW5mbxgBIAEoCzITLmJ1ZmZlci52MS5GaWxlSW5mb1IEaW'
    '5mbw==');

@$core.Deprecated('Use lanFileRequestDescriptor instead')
const LanFileRequest$json = {
  '1': 'LanFileRequest',
  '2': [
    {'1': 'file_id', '3': 1, '4': 1, '5': 9, '10': 'fileId'},
    {'1': 'from_chunk', '3': 2, '4': 1, '5': 13, '10': 'fromChunk'},
  ],
};

/// Descriptor for `LanFileRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List lanFileRequestDescriptor = $convert.base64Decode(
    'Cg5MYW5GaWxlUmVxdWVzdBIXCgdmaWxlX2lkGAEgASgJUgZmaWxlSWQSHQoKZnJvbV9jaHVuax'
    'gCIAEoDVIJZnJvbUNodW5r');

@$core.Deprecated('Use lanClipEndDescriptor instead')
const LanClipEnd$json = {
  '1': 'LanClipEnd',
};

/// Descriptor for `LanClipEnd`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List lanClipEndDescriptor =
    $convert.base64Decode('CgpMYW5DbGlwRW5k');

@$core.Deprecated('Use lanAckDescriptor instead')
const LanAck$json = {
  '1': 'LanAck',
  '2': [
    {
      '1': 'status',
      '3': 1,
      '4': 1,
      '5': 14,
      '6': '.buffer.v1.LanAckStatus',
      '10': 'status'
    },
  ],
};

/// Descriptor for `LanAck`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List lanAckDescriptor = $convert.base64Decode(
    'CgZMYW5BY2sSLwoGc3RhdHVzGAEgASgOMhcuYnVmZmVyLnYxLkxhbkFja1N0YXR1c1IGc3RhdH'
    'Vz');
