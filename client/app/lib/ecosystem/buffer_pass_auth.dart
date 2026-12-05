import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:grpc/grpc.dart';
import 'package:http/http.dart' as http;
import 'package:oxwald_auth/oxwald_auth.dart';
import 'package:oxwald_proto/oxwald_proto.dart' as proto;

import 'buffer_identity.dart';

class PassAuthFailure implements Exception {
  const PassAuthFailure(this.code);

  final String code;
}

class PassDeviceGrant {
  const PassDeviceGrant({
    required this.code,
    required this.userCode,
    required this.url,
    required this.expiresAt,
    required this.interval,
  });

  final String code;
  final String userCode;
  final Uri url;
  final DateTime expiresAt;
  final Duration interval;
}

class PassKeyChallenge {
  const PassKeyChallenge(this.sessionId, this.publicKey);

  final String sessionId;
  final Map<String, dynamic> publicKey;
}

/// OxwaldPass uses the public OAuth form endpoints and signs its protobuf wire
/// payload. The SDK supplies PKCE, Android broker trust and device key storage.
class BufferPassAuth {
  BufferPassAuth({
    required this.issuer,
    required this.channel,
    required this.storage,
    http.Client? client,
    DateTime Function()? clock,
  }) : _http = client ?? http.Client(),
       _clock = clock ?? DateTime.now;

  final Uri issuer;
  final ClientChannel channel;
  final SecureStorage storage;
  final http.Client _http;
  final DateTime Function() _clock;
  final _algorithm = Ed25519();
  static const _timeout = Duration(seconds: 10);

  String get _keysStore => 'buffer.pass.jwks.$issuer';
  Uri endpoint(String suffix) => issuer.replace(path: '${issuer.path}/$suffix');

  static CallOptions options(String token) => CallOptions(
    metadata: {'authorization': 'Bearer $token'},
    timeout: _timeout,
  );

  Future<Map<String, dynamic>> _form(
    String suffix,
    Map<String, String> fields,
  ) async {
    final request = http.Request('POST', endpoint(suffix))
      ..followRedirects = false
      ..bodyFields = fields;
    final response = await http.Response.fromStream(
      await _http.send(request).timeout(_timeout),
    ).timeout(_timeout);
    final body = _object(jsonDecode(response.body));
    if (response.statusCode != 200) {
      final code = body['error'];
      throw PassAuthFailure(code is String ? code : 'oauth_error');
    }
    return body;
  }

  Future<Map<String, dynamic>> exchange(
    String code,
    String verifier,
    String redirectUri,
  ) => _form('token', {
    'grant_type': 'authorization_code',
    'client_id': bufferAppId,
    'code': code,
    'code_verifier': verifier,
    'redirect_uri': redirectUri,
  });

  Future<PassDeviceGrant> authorizeDevice() async {
    final data = await _form('device/authorize', {
      'client_id': bufferAppId,
      'scope': bufferScopes.join(' '),
    });
    final userCode = _string(data, 'user_code');
    final link = Uri.tryParse(_string(data, 'verification_uri_complete'));
    if (link == null ||
        link.scheme != issuer.scheme ||
        link.host != issuer.host ||
        link.userInfo.isNotEmpty ||
        link.origin != issuer.origin ||
        link.path != endpoint('device').path ||
        link.hasFragment ||
        link.queryParametersAll['user_code']?.length != 1 ||
        link.queryParameters['user_code'] != userCode) {
      throw const PassAuthFailure('invalid_device_uri');
    }
    return PassDeviceGrant(
      code: _string(data, 'device_code'),
      userCode: userCode,
      url: link,
      expiresAt: _clock().add(
        Duration(seconds: _seconds(data, 'expires_in', 1800)),
      ),
      interval: Duration(seconds: _seconds(data, 'interval', 60)),
    );
  }

  Future<Map<String, dynamic>> poll(String code) => _form('token', {
    'grant_type': 'urn:ietf:params:oauth:grant-type:device_code',
    'client_id': bufferAppId,
    'device_code': code,
  });

  Future<Map<String, dynamic>> refresh(String refreshToken) => _form('token', {
    'grant_type': 'refresh_token',
    'client_id': bufferAppId,
    'refresh_token': refreshToken,
  });

  /// Approval of a Buffer grant does not mint a first-party OxwaldPass session.
  /// The app still polls the configured issuer's normal OAuth token endpoint.
  Future<PassKeyChallenge> beginDevicePasskey(
    PassDeviceGrant grant, {
    String? identifier,
  }) async {
    final response = await _nativeAuth('passkey/start', grant, {
      if (identifier != null && identifier.isNotEmpty) 'identifier': identifier,
    });
    final sessionId = _string(response, 'session_id');
    final publicKey = _object(response['publicKey']);
    if (sessionId.length > 192 ||
        publicKey['rpId'] != issuer.host ||
        publicKey['userVerification'] != 'required' ||
        _string(publicKey, 'challenge').length > 4096) {
      throw const PassAuthFailure('invalid_passkey_challenge');
    }
    return PassKeyChallenge(sessionId, publicKey);
  }

  Future<void> approveDeviceWithPasskey(
    PassDeviceGrant grant,
    PassKeyChallenge challenge,
    Map<String, dynamic> assertion,
  ) async {
    final response = await _nativeAuth('passkey/finish', grant, {
      'session_id': challenge.sessionId,
      'credential': assertion,
    });
    _requireApproval(response);
  }

  Future<void> approveDeviceWithPassword(
    PassDeviceGrant grant, {
    required String identifier,
    required String password,
    String? totp,
  }) async {
    final response = await _nativeAuth('password', grant, {
      'identifier': identifier,
      'password': password,
      if (totp != null && totp.isNotEmpty) 'totp_code': totp,
    });
    _requireApproval(response);
  }

  Future<Map<String, dynamic>> _nativeAuth(
    String route,
    PassDeviceGrant grant,
    Map<String, Object?> fields,
  ) async {
    if (!_clock().isBefore(grant.expiresAt)) {
      throw const PassAuthFailure('expired_token');
    }
    final request = http.Request('POST', endpoint('api/v1/auth/device/$route'))
      ..followRedirects = false
      ..headers['Content-Type'] = 'application/json; charset=utf-8'
      ..headers['Accept'] = 'application/json'
      ..bodyBytes = utf8.encode(
        jsonEncode({
          'client_id': bufferAppId,
          'device_code': grant.code,
          ...fields,
        }),
      );
    final response = await http.Response.fromStream(
      await _http.send(request).timeout(_timeout),
    ).timeout(_timeout);
    if (const {404, 405, 501}.contains(response.statusCode)) {
      throw const PassAuthFailure('native_auth_unavailable');
    }
    if (response.statusCode == 429) throw const PassAuthFailure('rate_limited');
    final payload = _object(jsonDecode(utf8.decode(response.bodyBytes)));
    if (response.statusCode != 200) {
      final error = payload['error'];
      final code = error is Map ? error['code'] : error;
      throw PassAuthFailure(code is String ? code : 'oauth_error');
    }
    return payload;
  }

  static void _requireApproval(Map<String, dynamic> payload) {
    if (payload['approved'] != true) {
      throw const PassAuthFailure('authorization_pending');
    }
  }

  Future<void> revoke(String refreshToken) async {
    final request = http.Request('POST', endpoint('revoke'))
      ..followRedirects = false
      ..bodyFields = {'client_id': bufferAppId, 'token': refreshToken};
    final response = await _http.send(request).timeout(_timeout);
    await response.stream.drain<void>().timeout(_timeout);
  }

  Future<List<int>?> _key(String kid, {required bool online}) async {
    final cached = await storage.read(_keysStore);
    List<int>? lookup(String? doc) {
      if (doc == null) return null;
      final keys = _object(jsonDecode(doc))['keys'];
      if (keys is! List) return null;
      for (final item in keys.whereType<Map<String, dynamic>>()) {
        if (item['kid'] != kid ||
            item['kty'] != 'OKP' ||
            item['crv'] != 'Ed25519') {
          continue;
        }
        final raw = _unbase64(_string(item, 'x'));
        return raw.length == 32 ? raw : null;
      }
      return null;
    }

    final key = lookup(cached);
    if (key != null || !online) return key;
    final request = http.Request('GET', endpoint('.well-known/jwks.json'))
      ..followRedirects = false;
    final response = await http.Response.fromStream(
      await _http.send(request).timeout(_timeout),
    ).timeout(_timeout);
    if (response.statusCode != 200 || response.bodyBytes.length > 65536) {
      throw const PassAuthFailure('jwks_unavailable');
    }
    final refreshed = lookup(response.body);
    if (refreshed != null) await storage.write(_keysStore, response.body);
    return refreshed;
  }

  Future<bool> _signed(
    List<int> message,
    List<int> signature,
    String kid, {
    required bool online,
  }) async {
    if (signature.length != 64 || kid.isEmpty || kid.length > 192) return false;
    final key = await _key(kid, online: online);
    if (key == null) return false;
    return _algorithm.verify(
      message,
      signature: Signature(
        signature,
        publicKey: SimplePublicKey(key, type: KeyPairType.ed25519),
      ),
    );
  }

  Future<AuthPrincipal> principal(
    String jwt,
    String deviceId, {
    required bool online,
  }) async {
    final claims = await verifiedClaims(jwt, online: online);
    return AuthPrincipal.fromJson({
      'user_id': _string(claims, 'sub'),
      'device_id': deviceId,
      'app_id': bufferAppId,
      'app_tier': 'ECOSYSTEM',
      'email': claims['email'],
      'display_name': claims['name'],
      'family_id': claims['family_id'],
      'teams': claims['teams'],
      'scopes': (claims['scope'] as String? ?? '')
          .split(' ')
          .where((scope) => scope.isNotEmpty),
    });
  }

  Future<Map<String, dynamic>> verifiedClaims(
    String jwt, {
    required bool online,
  }) async {
    final chunks = jwt.split('.');
    if (chunks.length != 3 || jwt.length > 65536) {
      throw const PassAuthFailure('invalid_token');
    }
    final header = _object(jsonDecode(utf8.decode(_unbase64(chunks[0]))));
    final claims = _object(jsonDecode(utf8.decode(_unbase64(chunks[1]))));
    final issued = claims['iat'];
    final expires = claims['exp'];
    final now = _clock().millisecondsSinceEpoch ~/ 1000;
    if (header['alg'] != 'EdDSA' ||
        claims['iss'] != issuer.toString() ||
        claims['aud'] != bufferAppId ||
        claims['azp'] != bufferAppId ||
        claims['app_tier'] != 'ECOSYSTEM' ||
        issued is! int ||
        issued > now + 300 ||
        expires is! int ||
        expires <= now ||
        !await _signed(
          ascii.encode('${chunks[0]}.${chunks[1]}'),
          _unbase64(chunks[2]),
          _string(header, 'kid'),
          online: online,
        )) {
      throw const PassAuthFailure('invalid_token');
    }
    return claims;
  }

  Future<void> bindDevice(
    String accessToken,
    String sessionId,
    String deviceId,
    SimpleKeyPair signingKey,
  ) async {
    final signature = await _algorithm.sign(
      utf8.encode(
        'oxwald-device-binding-v1\n$sessionId\n$bufferAppId\n$deviceId',
      ),
      keyPair: signingKey,
    );
    final request = http.Request('POST', endpoint('api/v1/auth/device/bind'))
      ..followRedirects = false
      ..headers['Content-Type'] = 'application/json; charset=utf-8'
      ..headers['authorization'] = 'Bearer $accessToken'
      ..body = jsonEncode({
        'device_id': deviceId,
        'signature': base64UrlEncode(signature.bytes).replaceAll('=', ''),
      });
    final response = await _http.send(request).timeout(_timeout);
    await response.stream.drain<void>().timeout(_timeout);
    if (response.statusCode != 204) {
      throw const PassAuthFailure('device_bind_failed');
    }
  }

  Future<proto.GroupDeviceKeysBundle> groupDeviceKeys(
    String token,
    proto.GroupType type,
    String id,
  ) async {
    final result = await proto.DevicesServiceClient(channel)
        .listGroupDeviceKeys(
          proto.ListGroupDeviceKeysRequest(groupType: type, groupId: id),
          options: options(token),
        );
    final envelope = result.bundle;
    if (envelope.payload.isEmpty ||
        envelope.payload.length > 1024 * 1024 ||
        !await _signed(
          envelope.payload,
          envelope.serverSignatureEd25519,
          envelope.signingKeyId,
          online: true,
        )) {
      throw const PassAuthFailure('invalid_device_directory');
    }
    final signed = proto.GroupDeviceKeysBundle.fromBuffer(envelope.payload);
    final now = _clock();
    if (signed.groupType != type ||
        signed.groupId != id ||
        !signed.hasIssuedAt() ||
        !signed.hasExpiresAt() ||
        signed.issuedAt.toDateTime().isAfter(
          now.add(const Duration(minutes: 5)),
        ) ||
        !signed.expiresAt.toDateTime().isAfter(now)) {
      throw const PassAuthFailure('invalid_device_directory');
    }
    return signed;
  }

  Future<String> getOrRegisterDevice(
    String token,
    String userId,
    List<int> publicKey, {
    required List<int> exchangeKey,
    required String deviceName,
    required proto.DevicePlatform platform,
  }) async {
    final devices = proto.DevicesServiceClient(channel);
    final listed = await devices.listMyDevices(
      proto.ListMyDevicesRequest(includeRevoked: true),
      options: options(token),
    );
    for (final device in listed.devices) {
      if (device.userId == userId && _sameBytes(device.ed25519Pub, publicKey)) {
        if (device.hasRevokedAt()) {
          throw const PassAuthFailure('device_revoked');
        }
        if (!_sameBytes(device.x25519Pub, exchangeKey)) {
          throw const PassAuthFailure('invalid_device');
        }
        return device.deviceId;
      }
    }
    final registered = await devices.registerDevice(
      proto.RegisterDeviceRequest(
        name: deviceName,
        platform: platform,
        ed25519Pub: publicKey,
        x25519Pub: exchangeKey,
        capabilities: const ['buffer.clipboard', 'buffer.file.receive'],
      ),
      options: options(token),
    );
    if (registered.device.userId != userId ||
        registered.device.deviceId.isEmpty ||
        !_sameBytes(registered.device.ed25519Pub, publicKey) ||
        !_sameBytes(registered.device.x25519Pub, exchangeKey)) {
      throw const PassAuthFailure('invalid_device');
    }
    return registered.device.deviceId;
  }

  String accessToken(Map<String, dynamic> response) =>
      _string(response, 'access_token');
  String refreshToken(Map<String, dynamic> response) =>
      _string(response, 'refresh_token');
  DateTime accessExpiry(Map<String, dynamic> response) =>
      _clock().add(Duration(seconds: _seconds(response, 'expires_in', 86400)));

  void close() {
    _http.close();
    channel.terminate().ignore();
  }
}

Map<String, dynamic> _object(Object? value) {
  if (value is Map<String, dynamic>) return value;
  throw const PassAuthFailure('invalid_response');
}

String _string(Map<String, dynamic> values, String name) {
  final value = values[name];
  if (value is String && value.isNotEmpty) return value;
  throw const PassAuthFailure('invalid_response');
}

int _seconds(Map<String, dynamic> values, String name, int maximum) {
  final value = values[name];
  if (value is int && value > 0 && value <= maximum) return value;
  throw const PassAuthFailure('invalid_response');
}

List<int> _unbase64(String value) =>
    base64Url.decode(base64Url.normalize(value));

bool _sameBytes(List<int> first, List<int> second) {
  if (first.length != second.length) return false;
  for (var index = 0; index < first.length; index++) {
    if (first[index] != second[index]) return false;
  }
  return true;
}
