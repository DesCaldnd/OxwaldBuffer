// This is a generated file - do not edit.
//
// Generated from buffer/v1/auth.proto.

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

@$core.Deprecated('Use getNamespaceParamsRequestDescriptor instead')
const GetNamespaceParamsRequest$json = {
  '1': 'GetNamespaceParamsRequest',
  '2': [
    {'1': 'namespace', '3': 1, '4': 1, '5': 9, '10': 'namespace'},
  ],
};

/// Descriptor for `GetNamespaceParamsRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List getNamespaceParamsRequestDescriptor =
    $convert.base64Decode(
        'ChlHZXROYW1lc3BhY2VQYXJhbXNSZXF1ZXN0EhwKCW5hbWVzcGFjZRgBIAEoCVIJbmFtZXNwYW'
        'Nl');

@$core.Deprecated('Use getNamespaceParamsResponseDescriptor instead')
const GetNamespaceParamsResponse$json = {
  '1': 'GetNamespaceParamsResponse',
  '2': [
    {'1': 'salt', '3': 1, '4': 1, '5': 12, '10': 'salt'},
    {
      '1': 'argon2',
      '3': 2,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.Argon2Params',
      '10': 'argon2'
    },
    {'1': 'protocol_version', '3': 3, '4': 1, '5': 13, '10': 'protocolVersion'},
    {'1': 'server_version', '3': 4, '4': 1, '5': 9, '10': 'serverVersion'},
    {
      '1': 'contract_revision',
      '3': 5,
      '4': 1,
      '5': 13,
      '10': 'contractRevision'
    },
  ],
};

/// Descriptor for `GetNamespaceParamsResponse`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List getNamespaceParamsResponseDescriptor = $convert.base64Decode(
    'ChpHZXROYW1lc3BhY2VQYXJhbXNSZXNwb25zZRISCgRzYWx0GAEgASgMUgRzYWx0Ei8KBmFyZ2'
    '9uMhgCIAEoCzIXLmJ1ZmZlci52MS5BcmdvbjJQYXJhbXNSBmFyZ29uMhIpChBwcm90b2NvbF92'
    'ZXJzaW9uGAMgASgNUg9wcm90b2NvbFZlcnNpb24SJQoOc2VydmVyX3ZlcnNpb24YBCABKAlSDX'
    'NlcnZlclZlcnNpb24SKwoRY29udHJhY3RfcmV2aXNpb24YBSABKA1SEGNvbnRyYWN0UmV2aXNp'
    'b24=');

@$core.Deprecated('Use loginRequestDescriptor instead')
const LoginRequest$json = {
  '1': 'LoginRequest',
  '2': [
    {'1': 'namespace', '3': 1, '4': 1, '5': 9, '10': 'namespace'},
    {'1': 'auth_secret', '3': 2, '4': 1, '5': 12, '10': 'authSecret'},
    {'1': 'device_id', '3': 3, '4': 1, '5': 9, '10': 'deviceId'},
    {'1': 'display_name', '3': 4, '4': 1, '5': 9, '10': 'displayName'},
    {
      '1': 'platform',
      '3': 5,
      '4': 1,
      '5': 14,
      '6': '.buffer.v1.Platform',
      '10': 'platform'
    },
    {'1': 'public_key', '3': 6, '4': 1, '5': 12, '10': 'publicKey'},
    {'1': 'device_proof', '3': 7, '4': 1, '5': 12, '10': 'deviceProof'},
    {'1': 'protocol_version', '3': 8, '4': 1, '5': 13, '10': 'protocolVersion'},
    {'1': 'client_version', '3': 9, '4': 1, '5': 9, '10': 'clientVersion'},
    {
      '1': 'signing_public_key',
      '3': 10,
      '4': 1,
      '5': 12,
      '10': 'signingPublicKey'
    },
    {
      '1': 'signing_key_proof',
      '3': 11,
      '4': 1,
      '5': 12,
      '10': 'signingKeyProof'
    },
  ],
};

/// Descriptor for `LoginRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List loginRequestDescriptor = $convert.base64Decode(
    'CgxMb2dpblJlcXVlc3QSHAoJbmFtZXNwYWNlGAEgASgJUgluYW1lc3BhY2USHwoLYXV0aF9zZW'
    'NyZXQYAiABKAxSCmF1dGhTZWNyZXQSGwoJZGV2aWNlX2lkGAMgASgJUghkZXZpY2VJZBIhCgxk'
    'aXNwbGF5X25hbWUYBCABKAlSC2Rpc3BsYXlOYW1lEi8KCHBsYXRmb3JtGAUgASgOMhMuYnVmZm'
    'VyLnYxLlBsYXRmb3JtUghwbGF0Zm9ybRIdCgpwdWJsaWNfa2V5GAYgASgMUglwdWJsaWNLZXkS'
    'IQoMZGV2aWNlX3Byb29mGAcgASgMUgtkZXZpY2VQcm9vZhIpChBwcm90b2NvbF92ZXJzaW9uGA'
    'ggASgNUg9wcm90b2NvbFZlcnNpb24SJQoOY2xpZW50X3ZlcnNpb24YCSABKAlSDWNsaWVudFZl'
    'cnNpb24SLAoSc2lnbmluZ19wdWJsaWNfa2V5GAogASgMUhBzaWduaW5nUHVibGljS2V5EioKEX'
    'NpZ25pbmdfa2V5X3Byb29mGAsgASgMUg9zaWduaW5nS2V5UHJvb2Y=');

@$core.Deprecated('Use loginResponseDescriptor instead')
const LoginResponse$json = {
  '1': 'LoginResponse',
  '2': [
    {
      '1': 'tokens',
      '3': 1,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.TokenPair',
      '10': 'tokens'
    },
    {'1': 'device_id', '3': 2, '4': 1, '5': 9, '10': 'deviceId'},
    {'1': 'current_epoch', '3': 3, '4': 1, '5': 13, '10': 'currentEpoch'},
    {
      '1': 'devices',
      '3': 4,
      '4': 3,
      '5': 11,
      '6': '.buffer.v1.DeviceInfo',
      '10': 'devices'
    },
    {
      '1': 'limits',
      '3': 5,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.ServerLimits',
      '10': 'limits'
    },
    {
      '1': 'rotation_required',
      '3': 6,
      '4': 1,
      '5': 8,
      '10': 'rotationRequired'
    },
    {
      '1': 'server_time',
      '3': 7,
      '4': 1,
      '5': 11,
      '6': '.google.protobuf.Timestamp',
      '10': 'serverTime'
    },
    {'1': 'protocol_version', '3': 8, '4': 1, '5': 13, '10': 'protocolVersion'},
    {
      '1': 'options',
      '3': 9,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.NamespaceOptions',
      '10': 'options'
    },
    {'1': 'min_live_epoch', '3': 10, '4': 1, '5': 13, '10': 'minLiveEpoch'},
    {
      '1': 'contract_revision',
      '3': 11,
      '4': 1,
      '5': 13,
      '10': 'contractRevision'
    },
  ],
};

/// Descriptor for `LoginResponse`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List loginResponseDescriptor = $convert.base64Decode(
    'Cg1Mb2dpblJlc3BvbnNlEiwKBnRva2VucxgBIAEoCzIULmJ1ZmZlci52MS5Ub2tlblBhaXJSBn'
    'Rva2VucxIbCglkZXZpY2VfaWQYAiABKAlSCGRldmljZUlkEiMKDWN1cnJlbnRfZXBvY2gYAyAB'
    'KA1SDGN1cnJlbnRFcG9jaBIvCgdkZXZpY2VzGAQgAygLMhUuYnVmZmVyLnYxLkRldmljZUluZm'
    '9SB2RldmljZXMSLwoGbGltaXRzGAUgASgLMhcuYnVmZmVyLnYxLlNlcnZlckxpbWl0c1IGbGlt'
    'aXRzEisKEXJvdGF0aW9uX3JlcXVpcmVkGAYgASgIUhByb3RhdGlvblJlcXVpcmVkEjsKC3Nlcn'
    'Zlcl90aW1lGAcgASgLMhouZ29vZ2xlLnByb3RvYnVmLlRpbWVzdGFtcFIKc2VydmVyVGltZRIp'
    'ChBwcm90b2NvbF92ZXJzaW9uGAggASgNUg9wcm90b2NvbFZlcnNpb24SNQoHb3B0aW9ucxgJIA'
    'EoCzIbLmJ1ZmZlci52MS5OYW1lc3BhY2VPcHRpb25zUgdvcHRpb25zEiQKDm1pbl9saXZlX2Vw'
    'b2NoGAogASgNUgxtaW5MaXZlRXBvY2gSKwoRY29udHJhY3RfcmV2aXNpb24YCyABKA1SEGNvbn'
    'RyYWN0UmV2aXNpb24=');

@$core.Deprecated('Use tokenPairDescriptor instead')
const TokenPair$json = {
  '1': 'TokenPair',
  '2': [
    {'1': 'access_token', '3': 1, '4': 1, '5': 9, '10': 'accessToken'},
    {
      '1': 'access_expires_at',
      '3': 2,
      '4': 1,
      '5': 11,
      '6': '.google.protobuf.Timestamp',
      '10': 'accessExpiresAt'
    },
    {'1': 'refresh_token', '3': 3, '4': 1, '5': 9, '10': 'refreshToken'},
    {
      '1': 'refresh_expires_at',
      '3': 4,
      '4': 1,
      '5': 11,
      '6': '.google.protobuf.Timestamp',
      '10': 'refreshExpiresAt'
    },
  ],
};

/// Descriptor for `TokenPair`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List tokenPairDescriptor = $convert.base64Decode(
    'CglUb2tlblBhaXISIQoMYWNjZXNzX3Rva2VuGAEgASgJUgthY2Nlc3NUb2tlbhJGChFhY2Nlc3'
    'NfZXhwaXJlc19hdBgCIAEoCzIaLmdvb2dsZS5wcm90b2J1Zi5UaW1lc3RhbXBSD2FjY2Vzc0V4'
    'cGlyZXNBdBIjCg1yZWZyZXNoX3Rva2VuGAMgASgJUgxyZWZyZXNoVG9rZW4SSAoScmVmcmVzaF'
    '9leHBpcmVzX2F0GAQgASgLMhouZ29vZ2xlLnByb3RvYnVmLlRpbWVzdGFtcFIQcmVmcmVzaEV4'
    'cGlyZXNBdA==');

@$core.Deprecated('Use refreshRequestDescriptor instead')
const RefreshRequest$json = {
  '1': 'RefreshRequest',
  '2': [
    {'1': 'refresh_token', '3': 1, '4': 1, '5': 9, '10': 'refreshToken'},
  ],
};

/// Descriptor for `RefreshRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List refreshRequestDescriptor = $convert.base64Decode(
    'Cg5SZWZyZXNoUmVxdWVzdBIjCg1yZWZyZXNoX3Rva2VuGAEgASgJUgxyZWZyZXNoVG9rZW4=');

@$core.Deprecated('Use refreshResponseDescriptor instead')
const RefreshResponse$json = {
  '1': 'RefreshResponse',
  '2': [
    {
      '1': 'tokens',
      '3': 1,
      '4': 1,
      '5': 11,
      '6': '.buffer.v1.TokenPair',
      '10': 'tokens'
    },
  ],
};

/// Descriptor for `RefreshResponse`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List refreshResponseDescriptor = $convert.base64Decode(
    'Cg9SZWZyZXNoUmVzcG9uc2USLAoGdG9rZW5zGAEgASgLMhQuYnVmZmVyLnYxLlRva2VuUGFpcl'
    'IGdG9rZW5z');

@$core.Deprecated('Use logoutRequestDescriptor instead')
const LogoutRequest$json = {
  '1': 'LogoutRequest',
  '2': [
    {'1': 'revoke_device', '3': 1, '4': 1, '5': 8, '10': 'revokeDevice'},
  ],
};

/// Descriptor for `LogoutRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List logoutRequestDescriptor = $convert.base64Decode(
    'Cg1Mb2dvdXRSZXF1ZXN0EiMKDXJldm9rZV9kZXZpY2UYASABKAhSDHJldm9rZURldmljZQ==');

@$core.Deprecated('Use logoutResponseDescriptor instead')
const LogoutResponse$json = {
  '1': 'LogoutResponse',
};

/// Descriptor for `LogoutResponse`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List logoutResponseDescriptor =
    $convert.base64Decode('Cg5Mb2dvdXRSZXNwb25zZQ==');

@$core.Deprecated('Use setPushRegistrationRequestDescriptor instead')
const SetPushRegistrationRequest$json = {
  '1': 'SetPushRegistrationRequest',
  '2': [
    {'1': 'fcm_token', '3': 1, '4': 1, '5': 9, '10': 'fcmToken'},
    {'1': 'files', '3': 2, '4': 1, '5': 8, '10': 'files'},
    {'1': 'clips', '3': 3, '4': 1, '5': 8, '10': 'clips'},
  ],
};

/// Descriptor for `SetPushRegistrationRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List setPushRegistrationRequestDescriptor =
    $convert.base64Decode(
        'ChpTZXRQdXNoUmVnaXN0cmF0aW9uUmVxdWVzdBIbCglmY21fdG9rZW4YASABKAlSCGZjbVRva2'
        'VuEhQKBWZpbGVzGAIgASgIUgVmaWxlcxIUCgVjbGlwcxgDIAEoCFIFY2xpcHM=');

@$core.Deprecated('Use setPushRegistrationResponseDescriptor instead')
const SetPushRegistrationResponse$json = {
  '1': 'SetPushRegistrationResponse',
};

/// Descriptor for `SetPushRegistrationResponse`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List setPushRegistrationResponseDescriptor =
    $convert.base64Decode('ChtTZXRQdXNoUmVnaXN0cmF0aW9uUmVzcG9uc2U=');
