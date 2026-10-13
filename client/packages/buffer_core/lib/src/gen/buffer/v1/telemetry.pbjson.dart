// This is a generated file - do not edit.
//
// Generated from buffer/v1/telemetry.proto.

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

@$core.Deprecated('Use errorKindDescriptor instead')
const ErrorKind$json = {
  '1': 'ErrorKind',
  '2': [
    {'1': 'ERROR_KIND_UNSPECIFIED', '2': 0},
    {'1': 'ERROR_KIND_DART_EXCEPTION', '2': 1},
    {'1': 'ERROR_KIND_FLUTTER_ERROR', '2': 2},
    {'1': 'ERROR_KIND_ISOLATE_ERROR', '2': 3},
    {'1': 'ERROR_KIND_NATIVE_CRASH', '2': 4},
    {'1': 'ERROR_KIND_ANR', '2': 5},
    {'1': 'ERROR_KIND_OTHER', '2': 6},
  ],
};

/// Descriptor for `ErrorKind`. Decode as a `google.protobuf.EnumDescriptorProto`.
final $typed_data.Uint8List errorKindDescriptor = $convert.base64Decode(
    'CglFcnJvcktpbmQSGgoWRVJST1JfS0lORF9VTlNQRUNJRklFRBAAEh0KGUVSUk9SX0tJTkRfRE'
    'FSVF9FWENFUFRJT04QARIcChhFUlJPUl9LSU5EX0ZMVVRURVJfRVJST1IQAhIcChhFUlJPUl9L'
    'SU5EX0lTT0xBVEVfRVJST1IQAxIbChdFUlJPUl9LSU5EX05BVElWRV9DUkFTSBAEEhIKDkVSUk'
    '9SX0tJTkRfQU5SEAUSFAoQRVJST1JfS0lORF9PVEhFUhAG');

@$core.Deprecated('Use clientInfoDescriptor instead')
const ClientInfo$json = {
  '1': 'ClientInfo',
  '2': [
    {
      '1': 'platform',
      '3': 1,
      '4': 1,
      '5': 14,
      '6': '.buffer.v1.Platform',
      '10': 'platform'
    },
    {'1': 'os_version', '3': 2, '4': 1, '5': 9, '10': 'osVersion'},
    {'1': 'app_version', '3': 3, '4': 1, '5': 9, '10': 'appVersion'},
    {'1': 'core_version', '3': 4, '4': 1, '5': 9, '10': 'coreVersion'},
    {'1': 'device_model', '3': 5, '4': 1, '5': 9, '10': 'deviceModel'},
    {'1': 'build_mode', '3': 6, '4': 1, '5': 9, '10': 'buildMode'},
  ],
};

/// Descriptor for `ClientInfo`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List clientInfoDescriptor = $convert.base64Decode(
    'CgpDbGllbnRJbmZvEi8KCHBsYXRmb3JtGAEgASgOMhMuYnVmZmVyLnYxLlBsYXRmb3JtUghwbG'
    'F0Zm9ybRIdCgpvc192ZXJzaW9uGAIgASgJUglvc1ZlcnNpb24SHwoLYXBwX3ZlcnNpb24YAyAB'
    'KAlSCmFwcFZlcnNpb24SIQoMY29yZV92ZXJzaW9uGAQgASgJUgtjb3JlVmVyc2lvbhIhCgxkZX'
    'ZpY2VfbW9kZWwYBSABKAlSC2RldmljZU1vZGVsEh0KCmJ1aWxkX21vZGUYBiABKAlSCWJ1aWxk'
    'TW9kZQ==');

@$core.Deprecated('Use counterValueDescriptor instead')
const CounterValue$json = {
  '1': 'CounterValue',
  '2': [
    {'1': 'name', '3': 1, '4': 1, '5': 9, '10': 'name'},
    {'1': 'reason', '3': 2, '4': 1, '5': 9, '10': 'reason'},
    {'1': 'value', '3': 3, '4': 1, '5': 4, '10': 'value'},
  ],
};

/// Descriptor for `CounterValue`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List counterValueDescriptor = $convert.base64Decode(
    'CgxDb3VudGVyVmFsdWUSEgoEbmFtZRgBIAEoCVIEbmFtZRIWCgZyZWFzb24YAiABKAlSBnJlYX'
    'NvbhIUCgV2YWx1ZRgDIAEoBFIFdmFsdWU=');

@$core.Deprecated('Use histogramValueDescriptor instead')
const HistogramValue$json = {
  '1': 'HistogramValue',
  '2': [
    {'1': 'name', '3': 1, '4': 1, '5': 9, '10': 'name'},
    {'1': 'bucket_counts', '3': 2, '4': 3, '5': 4, '10': 'bucketCounts'},
    {'1': 'sum_seconds', '3': 3, '4': 1, '5': 1, '10': 'sumSeconds'},
  ],
};

/// Descriptor for `HistogramValue`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List histogramValueDescriptor = $convert.base64Decode(
    'Cg5IaXN0b2dyYW1WYWx1ZRISCgRuYW1lGAEgASgJUgRuYW1lEiMKDWJ1Y2tldF9jb3VudHMYAi'
    'ADKARSDGJ1Y2tldENvdW50cxIfCgtzdW1fc2Vjb25kcxgDIAEoAVIKc3VtU2Vjb25kcw==');

@$core.Deprecated('Use errorReportDescriptor instead')
const ErrorReport$json = {
  '1': 'ErrorReport',
  '2': [
    {
      '1': 'kind',
      '3': 1,
      '4': 1,
      '5': 14,
      '6': '.buffer.v1.ErrorKind',
      '10': 'kind'
    },
    {'1': 'type', '3': 2, '4': 1, '5': 9, '10': 'type'},
    {'1': 'message', '3': 3, '4': 1, '5': 9, '10': 'message'},
    {'1': 'stack_trace', '3': 4, '4': 1, '5': 9, '10': 'stackTrace'},
    {
      '1': 'occurred_at',
      '3': 5,
      '4': 1,
      '5': 11,
      '6': '.google.protobuf.Timestamp',
      '10': 'occurredAt'
    },
    {'1': 'app_version', '3': 6, '4': 1, '5': 9, '10': 'appVersion'},
    {'1': 'count', '3': 7, '4': 1, '5': 13, '10': 'count'},
    {'1': 'fingerprint', '3': 8, '4': 1, '5': 9, '10': 'fingerprint'},
    {'1': 'fatal', '3': 9, '4': 1, '5': 8, '10': 'fatal'},
  ],
};

/// Descriptor for `ErrorReport`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List errorReportDescriptor = $convert.base64Decode(
    'CgtFcnJvclJlcG9ydBIoCgRraW5kGAEgASgOMhQuYnVmZmVyLnYxLkVycm9yS2luZFIEa2luZB'
    'ISCgR0eXBlGAIgASgJUgR0eXBlEhgKB21lc3NhZ2UYAyABKAlSB21lc3NhZ2USHwoLc3RhY2tf'
    'dHJhY2UYBCABKAlSCnN0YWNrVHJhY2USOwoLb2NjdXJyZWRfYXQYBSABKAsyGi5nb29nbGUucH'
    'JvdG9idWYuVGltZXN0YW1wUgpvY2N1cnJlZEF0Eh8KC2FwcF92ZXJzaW9uGAYgASgJUgphcHBW'
    'ZXJzaW9uEhQKBWNvdW50GAcgASgNUgVjb3VudBIgCgtmaW5nZXJwcmludBgIIAEoCVILZmluZ2'
    'VycHJpbnQSFAoFZmF0YWwYCSABKAhSBWZhdGFs');

@$core.Deprecated('Use reportRequestDescriptor instead')
const ReportRequest$json = {
  '1': 'ReportRequest',
  '2': [
    {
      '1': 'client',
      '3': 1,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.ClientInfo',
      '10': 'client'
    },
    {
      '1': 'counters',
      '3': 2,
      '4': 3,
      '5': 11,
      '6': '.buffer.v1.CounterValue',
      '10': 'counters'
    },
    {
      '1': 'histograms',
      '3': 3,
      '4': 3,
      '5': 11,
      '6': '.buffer.v1.HistogramValue',
      '10': 'histograms'
    },
    {
      '1': 'errors',
      '3': 4,
      '4': 3,
      '5': 11,
      '6': '.buffer.v1.ErrorReport',
      '10': 'errors'
    },
  ],
};

/// Descriptor for `ReportRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List reportRequestDescriptor = $convert.base64Decode(
    'Cg1SZXBvcnRSZXF1ZXN0Ei0KBmNsaWVudBgBIAEoCzIVLmJ1ZmZlci52MS5DbGllbnRJbmZvUg'
    'ZjbGllbnQSMwoIY291bnRlcnMYAiADKAsyFy5idWZmZXIudjEuQ291bnRlclZhbHVlUghjb3Vu'
    'dGVycxI5CgpoaXN0b2dyYW1zGAMgAygLMhkuYnVmZmVyLnYxLkhpc3RvZ3JhbVZhbHVlUgpoaX'
    'N0b2dyYW1zEi4KBmVycm9ycxgEIAMoCzIWLmJ1ZmZlci52MS5FcnJvclJlcG9ydFIGZXJyb3Jz');

@$core.Deprecated('Use reportResponseDescriptor instead')
const ReportResponse$json = {
  '1': 'ReportResponse',
  '2': [
    {'1': 'disabled', '3': 1, '4': 1, '5': 8, '10': 'disabled'},
    {
      '1': 'next_report_seconds',
      '3': 2,
      '4': 1,
      '5': 13,
      '10': 'nextReportSeconds'
    },
  ],
};

/// Descriptor for `ReportResponse`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List reportResponseDescriptor = $convert.base64Decode(
    'Cg5SZXBvcnRSZXNwb25zZRIaCghkaXNhYmxlZBgBIAEoCFIIZGlzYWJsZWQSLgoTbmV4dF9yZX'
    'BvcnRfc2Vjb25kcxgCIAEoDVIRbmV4dFJlcG9ydFNlY29uZHM=');
