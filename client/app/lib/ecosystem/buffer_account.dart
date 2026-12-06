import 'dart:async';
import 'dart:convert';

import 'package:buffer_core/buffer_core.dart' as buffer;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:grpc/grpc.dart';
import 'package:oxwald_auth/oxwald_auth.dart';
import 'package:oxwald_proto/oxwald_proto.dart' as proto;

import 'buffer_identity.dart';
import 'buffer_intents.dart';
import 'buffer_pass_auth.dart';
import 'vault_preferences.dart';

final bufferAccountProvider = ChangeNotifierProvider<BufferAccount?>(
  (_) => null,
);

abstract interface class PassLoginPlatform {
  Future<String> approveInstalled(PkceChallenge pkce);
  Future<Map<String, dynamic>> assertPasskey(Map<String, dynamic> options);
  Future<void> openPasskeyApproval(Uri uri);
  bool get browserPasskey;
  String get brokerRedirect;
}

class BufferAccount extends ChangeNotifier {
  BufferAccount({
    required this.client,
    required this.platform,
    required SecureStorage storage,
    required this.deviceName,
    required this.devicePlatform,
    BufferPassAuth? transport,
  }) : _storage = storage,
       auth = transport ?? _defaultAuth(storage);

  static const _stored = 'account';
  static final _uuid = RegExp(r'^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$');

  final buffer.BufferClient client;
  final PassLoginPlatform platform;
  final BufferPassAuth auth;
  final SecureStorage _storage;
  late final vault = VaultPreferences(_storage, auth.channel, accessToken);
  late final intents = BufferIntents(this);
  final String deviceName;
  final proto.DevicePlatform devicePlatform;
  final _directories = <String, Future<proto.GroupDeviceKeysBundle>>{};
  final _scopes = <String, (proto.GroupType, String)>{};
  List<buffer.NamespaceConfig> _spaces = const [];
  Set<String> _hiddenSpaces = const {};
  List<buffer.NamespaceConfig> get spaces => _spaces;
  bool isHidden(String name) => _hiddenSpaces.contains(name);
  AuthPrincipal? principal;
  PassDeviceGrant? qr;
  PassDeviceGrant? _passwordGrant;
  String? error;
  String? _refreshToken;
  String? _access;
  DateTime? _expires;
  Future<String>? _refreshing;
  Future<void> Function()? beforeSignOut;
  bool busy = false;
  bool restoring = true;
  bool needsTotp = false;
  bool awaitingBrowser = false;
  int _operation = 0;
  bool _disposed = false;

  static BufferPassAuth _defaultAuth(SecureStorage storage) {
    final issuer = Uri.parse(passIssuer);
    if (issuer.scheme != 'https' ||
        issuer.host.isEmpty ||
        issuer.userInfo.isNotEmpty ||
        issuer.hasQuery ||
        issuer.hasFragment ||
        issuer.path.endsWith('/')) {
      throw ArgumentError('Invalid OxwaldPass issuer');
    }
    return BufferPassAuth(
      issuer: issuer,
      storage: storage,
      channel: ClientChannel(
        issuer.host,
        port: issuer.port,
        options: const ChannelOptions(credentials: ChannelCredentials.secure()),
      ),
    );
  }

  Future<void> restore() async {
    try {
      final saved = await _storage.read(_stored);
      if (saved == null) return;
      final response = jsonDecode(saved) as Map<String, dynamic>;
      await _accept(await auth.refresh(auth.refreshToken(response)));
    } on PassAuthFailure catch (failure) {
      if (failure.code == 'invalid_grant' || failure.code == 'device_revoked') {
        await _storage.delete(_stored);
      }
      error = failure.code;
    } on Exception {
      error = 'unavailable';
    } finally {
      restoring = false;
      _changed();
    }
  }

  Future<void> signInInstalled() => _run((operation) async {
    final pkce = await PkceChallenge.generate();
    final code = await platform.approveInstalled(pkce);
    if (!_current(operation)) return;
    final response = await auth.exchange(
      code,
      pkce.codeVerifier,
      platform.brokerRedirect,
    );
    if (_current(operation)) await _accept(response, allowNewDevice: true);
  });

  Future<void> signInPassword(String login, String password, String? totp) =>
      _run((operation) async {
        final identifier = login.trim();
        if (identifier.isEmpty || password.isEmpty) {
          throw const PassAuthFailure('invalid_credentials');
        }
        final cached = _passwordGrant;
        final grant =
            cached != null && DateTime.now().isBefore(cached.expiresAt)
            ? cached
            : await auth.authorizeDevice();
        if (!_current(operation)) return;
        _passwordGrant = grant;
        await auth.approveDeviceWithPassword(
          grant,
          identifier: identifier,
          password: password,
          totp: totp?.trim(),
        );
        if (!_current(operation)) return;
        _passwordGrant = null;
        needsTotp = false;
        await _poll(grant, operation);
      });

  Future<void> signInPasskey(String login) => _run((operation) async {
    final grant = await auth.authorizeDevice();
    if (!_current(operation)) return;
    if (platform.browserPasskey) {
      final link = auth
          .endpoint('device/passkey')
          .replace(queryParameters: {'user_code': grant.userCode});
      awaitingBrowser = true;
      _changed();
      await platform.openPasskeyApproval(link);
      await _poll(grant, operation);
      return;
    }
    final challenge = await auth.beginDevicePasskey(
      grant,
      identifier: login.trim(),
    );
    if (!_current(operation)) return;
    final assertion = await platform.assertPasskey(challenge.publicKey);
    if (!_current(operation)) return;
    await auth.approveDeviceWithPasskey(grant, challenge, assertion);
    await _poll(grant, operation);
  });

  Future<void> signInQr() => _run((operation) async {
    final grant = await auth.authorizeDevice();
    final link = await nativeQrLink(grant);
    if (!_current(operation)) return;
    qr = PassDeviceGrant(
      code: grant.code,
      userCode: grant.userCode,
      url: link,
      expiresAt: grant.expiresAt,
      interval: grant.interval,
    );
    _changed();
    await _poll(grant, operation);
  });

  Future<void> _poll(PassDeviceGrant grant, int operation) async {
    var interval = grant.interval;
    while (_current(operation) && DateTime.now().isBefore(grant.expiresAt)) {
      try {
        final response = await auth.poll(grant.code);
        if (_current(operation)) {
          qr = null;
          awaitingBrowser = false;
          _changed();
          await _accept(response, allowNewDevice: true);
        }
        return;
      } on PassAuthFailure catch (failure) {
        if (failure.code == 'slow_down') {
          interval += const Duration(seconds: 5);
        } else if (failure.code != 'authorization_pending') {
          rethrow;
        }
      }
      await Future<void>.delayed(interval);
    }
    if (_current(operation)) throw const PassAuthFailure('expired_token');
  }

  Future<void> _run(Future<void> Function(int) operation) async {
    if (busy || restoring || principal != null) return;
    final generation = ++_operation;
    busy = true;
    error = null;
    _changed();
    try {
      await operation(generation);
    } on Exception catch (failure) {
      if (_current(generation)) {
        final code = failure is PassAuthFailure ? failure.code : 'unavailable';
        if (code == 'totp_required') needsTotp = true;
        error = code;
      }
    } finally {
      if (_current(generation)) {
        busy = false;
        qr = null;
        awaitingBrowser = false;
        _changed();
      }
    }
  }

  void cancelQr() {
    if (qr == null && !awaitingBrowser) return;
    _operation++;
    qr = null;
    awaitingBrowser = false;
    busy = false;
    _changed();
  }

  Future<void> _accept(
    Map<String, dynamic> response, {
    bool allowNewDevice = false,
  }) async {
    var token = auth.accessToken(response);
    var claims = await auth.verifiedClaims(token, online: true);
    final userId = claims['sub'];
    if (userId is! String || !_uuid.hasMatch(userId)) {
      throw const PassAuthFailure('invalid_token');
    }
    // Refresh tokens rotate before group/device calls. Preserve the new token
    // if provisioning or loading a directory is temporarily unavailable.
    await _saveTokens(response);
    final keys = DeviceKeyManager(
      storage: _storage,
      keyPrefix: 'device.$userId',
    );
    final keyPath = 'device.$userId.x25519';
    var signing = await keys.getOrCreateKeyPair();
    var exchangePrivate = await _exchangeKey(keyPath);
    var exchangePublic = await buffer.x25519PublicKey(exchangePrivate);
    Future<String> register() async {
      final signingKey = await signing.extractPublicKey();
      return auth.getOrRegisterDevice(
        token,
        userId,
        signingKey.bytes,
        exchangeKey: exchangePublic,
        deviceName: deviceName,
        platform: devicePlatform,
      );
    }

    String deviceId;
    try {
      deviceId = await register();
    } on PassAuthFailure catch (failure) {
      if (!allowNewDevice || failure.code != 'device_revoked') rethrow;
      // Only a freshly approved sign-in may register a new device identity.
      await _storage.delete(keyPath);
      await keys.clear();
      signing = await keys.getOrCreateKeyPair();
      exchangePrivate = await _exchangeKey(keyPath);
      exchangePublic = await buffer.x25519PublicKey(exchangePrivate);
      deviceId = await register();
    }
    if (!_uuid.hasMatch(deviceId)) {
      throw const PassAuthFailure('invalid_device');
    }
    if (claims['did'] != deviceId) {
      final sessionId = claims['sid'];
      if (sessionId is! String || !_uuid.hasMatch(sessionId)) {
        throw const PassAuthFailure('invalid_token');
      }
      await auth.bindDevice(token, sessionId, deviceId, signing);
      response = await auth.refresh(auth.refreshToken(response));
      token = auth.accessToken(response);
      claims = await auth.verifiedClaims(token, online: true);
    }
    if (claims['did'] != deviceId || claims['sub'] != userId) {
      throw const PassAuthFailure('invalid_device');
    }
    await _saveTokens(response);
    final user = await auth.principal(token, deviceId, online: true);
    final groups = await proto.GroupsServiceClient(auth.channel).getMyGroups(
      proto.GetMyGroupsRequest(),
      options: BufferPassAuth.options(token),
    );
    final scopes = <buffer.NamespaceConfig>[];
    _scopes.clear();
    _directories.clear();
    void add(String kind, String id, String label, proto.GroupType type) {
      if (!_uuid.hasMatch(id)) return;
      final name = '$kind-$id';
      _scopes[name] = (type, kind == 'personal' ? '' : id);
      scopes.add(
        buffer.NamespaceConfig(
          id: '$userId:$name',
          address: const buffer.ServerAddress(bufferHost, bufferPort),
          name: name,
          label: label,
          color: buffer.defaultColorFor(name),
        ),
      );
    }

    add(
      'personal',
      userId,
      'OxwaldPass',
      proto.GroupType.GROUP_TYPE_UNSPECIFIED,
    );
    if (groups.hasFamily()) {
      add(
        'family',
        groups.family.id,
        groups.family.name,
        proto.GroupType.GROUP_TYPE_FAMILY,
      );
    }
    for (final team in groups.teams) {
      if (team.appPermissions.any(
        (permission) =>
            permission.appId == bufferAppId &&
            permission.scopes.contains(bufferGroupScope),
      )) {
        add('team', team.id, team.name, proto.GroupType.GROUP_TYPE_TEAM);
      }
    }
    final session = buffer.BufferAccountSession(
      identity: buffer.DeviceIdentity(
        deviceId: deviceId,
        privateKey: Uint8List.fromList(exchangePrivate),
        publicKey: exchangePublic,
      ),
      signingSeed: Uint8List.fromList(await signing.extractPrivateKeyBytes()),
      accessToken: accessToken,
      verifyDevice: _verifyDevice,
    );
    _spaces = List.unmodifiable(scopes);
    _hiddenSpaces = await _readHiddenSpaces(userId);
    await client.configureAccount(session, _visibleSpaces());
    principal = user;
    _changed();
  }

  Future<Uint8List> _exchangeKey(String path) async {
    final saved = await _storage.read(path);
    if (saved != null) return base64Decode(saved);
    final key = buffer.randomBytes(32);
    await _storage.write(path, base64Encode(key));
    return key;
  }

  Future<void> _saveTokens(Map<String, dynamic> response) async {
    final token = auth.accessToken(response);
    final refresh = auth.refreshToken(response);
    final expiry = auth.accessExpiry(response);
    await _storage.write(_stored, jsonEncode({'refresh_token': refresh}));
    _access = token;
    _refreshToken = refresh;
    _expires = expiry;
  }

  Future<String> accessToken(bool forceRefresh) async {
    final token = _access;
    if (!forceRefresh &&
        token != null &&
        _expires!.isAfter(DateTime.now().add(const Duration(seconds: 30)))) {
      return token;
    }
    return _refreshing ??= _refresh().whenComplete(() => _refreshing = null);
  }

  Future<String> _refresh() async {
    final saved = _refreshToken;
    if (saved == null) throw const PassAuthFailure('invalid_grant');
    final response = await auth.refresh(saved);
    final token = auth.accessToken(response);
    final claims = await auth.verifiedClaims(token, online: true);
    if (principal case final user?) {
      if (claims['sub'] != user.userId || claims['did'] != user.deviceId) {
        throw const PassAuthFailure('invalid_device');
      }
    }
    await _saveTokens(response);
    return token;
  }

  Future<bool> _verifyDevice(
    String namespace,
    String deviceId,
    List<int> exchangeKey, {
    List<int>? signingKey,
  }) async {
    final scope = _scopes[namespace];
    if (scope == null) return false;
    Future<proto.GroupDeviceKeysBundle> fetch() async =>
        auth.groupDeviceKeys(await accessToken(false), scope.$1, scope.$2);
    try {
      final directory = await (_directories[namespace] ??= fetch());
      bool matches(proto.GroupDeviceKeysBundle keys) => keys.devices.any(
        (d) =>
            d.deviceId == deviceId &&
            buffer.constantTimeEquals(d.x25519Pub, exchangeKey) &&
            (signingKey == null ||
                buffer.constantTimeEquals(d.ed25519Pub, signingKey)),
      );
      final valid = directory.expiresAt.toDateTime().isAfter(DateTime.now());
      if (valid && matches(directory)) return true;
      final refreshed = fetch();
      _directories[namespace] = refreshed;
      return matches(await refreshed);
    } on Exception {
      _directories.remove(namespace);
      return false;
    }
  }

  Future<void> createGroup(String label, {required bool family}) async {
    final name = label.trim();
    if (busy || principal == null || name.isEmpty) return;
    busy = true;
    error = null;
    _changed();
    try {
      final token = await accessToken(false);
      final groups = proto.GroupsServiceClient(auth.channel);
      final options = BufferPassAuth.options(token);
      if (family) {
        await groups.createFamily(
          proto.CreateFamilyRequest(name: name),
          options: options,
        );
      } else {
        await groups.createTeam(
          proto.CreateTeamRequest(
            name: name,
            appPermissions: [
              proto.AppPermission(
                appId: bufferAppId,
                scopes: [bufferGroupScope],
              ),
            ],
          ),
          options: options,
        );
      }
      final remaining = _expires!.difference(DateTime.now()).inSeconds;
      await _accept({
        'access_token': token,
        'refresh_token': _refreshToken,
        'expires_in': remaining.clamp(1, 86400),
      });
    } on Exception {
      error = 'unavailable';
    } finally {
      busy = false;
      _changed();
    }
  }

  static String _hiddenKey(String userId) => 'hidden-spaces.$userId';

  Future<Set<String>> _readHiddenSpaces(String userId) async {
    final raw = await _storage.read(_hiddenKey(userId));
    if (raw == null) return {};
    try {
      final values = jsonDecode(raw);
      if (values is List) {
        return values.whereType<String>().where(_isSharedSpace).toSet();
      }
    } on FormatException {
      // Ignore damaged local preferences.
    }
    return {};
  }

  static bool _isSharedSpace(String name) =>
      name.startsWith('family-') || name.startsWith('team-');

  List<buffer.NamespaceConfig> _visibleSpaces() => [
    for (final scope in _spaces)
      if (!isHidden(scope.name)) scope,
  ];

  Future<void> setSpaceHidden(buffer.NamespaceConfig scope, bool hidden) async {
    final userId = principal?.userId;
    if (userId == null ||
        busy ||
        !_isSharedSpace(scope.name) ||
        !_spaces.contains(scope) ||
        isHidden(scope.name) == hidden) {
      return;
    }
    busy = true;
    error = null;
    _changed();
    try {
      final updated = {..._hiddenSpaces};
      if (hidden) {
        updated.add(scope.name);
      } else {
        updated.remove(scope.name);
      }
      await _storage.write(_hiddenKey(userId), jsonEncode(updated.toList()));
      _hiddenSpaces = updated;
      await client.updateAccountScopes(
        _visibleSpaces(),
        removeFromCache: hidden ? scope.id : null,
      );
    } on Exception {
      error = 'unavailable';
    } finally {
      busy = false;
      _changed();
    }
  }

  Future<void> signOut() async {
    if (busy) return;
    busy = true;
    _changed();
    try {
      try {
        await beforeSignOut?.call();
      } on Exception {
        /* best effort */
      }
      try {
        await _refreshing;
      } on Exception {
        /* best effort */
      }
      final refresh = _refreshToken;
      await _storage.delete(_stored);
      _access = _refreshToken = null;
      _expires = null;
      _directories.clear();
      _scopes.clear();
      _spaces = const [];
      _hiddenSpaces = const {};
      vault.close();
      await client.configureAccount(null, const []);
      principal = null;
      if (refresh != null) auth.revoke(refresh).ignore();
    } finally {
      busy = false;
      _changed();
    }
  }

  bool _current(int operation) => !_disposed && operation == _operation;
  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    auth.close();
    super.dispose();
  }
}

Future<Uri> nativeQrLink(PassDeviceGrant grant) async {
  final deviceHash = buffer.hexEncode(
    await buffer.sha256(utf8.encode(grant.code)),
  );
  final proof = buffer.hexEncode(
    await buffer.sha256(
      utf8.encode('oxwald-native-device-qr-proof-v1\u0000$deviceHash'),
    ),
  );
  return grant.url.replace(
    queryParameters: {'user_code': grant.userCode, 'proof': proof},
  );
}

/// Limit the SDK's secure storage operations to this app's Pass keys.
class BufferPassStorage implements SecureStorage {
  const BufferPassStorage(this.store);
  final buffer.SecureStore store;
  static const _prefix = 'buffer.pass.';

  @override
  Future<String?> read(String key) => store.read('$_prefix$key');

  @override
  Future<void> write(String key, String value) =>
      store.write('$_prefix$key', value);

  @override
  Future<void> delete(String key) => store.delete('$_prefix$key');

  @override
  Future<void> deleteAll() async {
    for (final key in (await store.readAll()).keys) {
      if (key.startsWith(_prefix)) await store.delete(key);
    }
  }
}
