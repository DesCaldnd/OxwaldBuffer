import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:oxwald_auth/oxwald_auth.dart';
import 'package:passkeys_android/passkeys_android.dart';
import 'package:passkeys_platform_interface/types/types.dart';
import 'package:url_launcher/url_launcher.dart';

import 'buffer_account.dart';
import 'buffer_identity.dart';
import 'buffer_pass_auth.dart';
import 'windows_pass_pipe.dart';

class NativePassLogin implements PassLoginPlatform {
  static const _package = 'ru.oxwald.pass';
  static const _action = 'ru.oxwald.pass.ACTION_SSO_AUTH';
  static const _certificate = String.fromEnvironment(
    'OXWALD_PASS_ANDROID_CERT',
    defaultValue:
        '66a3c263bc295c3194204e1917f9c8c25b22580fa791e97932d190f248cee87e',
  );

  String? _pendingState;
  Completer<String>? _callback;

  @override
  String get brokerRedirect =>
      Platform.isAndroid ? 'oxwald-sso://android' : 'oxwald-sso://desktop';

  @override
  Future<String> approveInstalled(PkceChallenge pkce) async {
    final state = PkceChallenge.generateState();
    if (Platform.isAndroid) {
      final broker = AndroidSsoCoordinator(
        bridge: const _AndroidPassBridge(),
        packageName: _package,
        trustedCertSha256: _certificate,
      );
      final result = await broker.tryAuthorize(
        AndroidSsoRequest(
          clientId: bufferAppId,
          codeChallenge: pkce.codeChallenge,
          scopes: bufferScopes,
          state: state,
          packageName: _package,
          action: _action,
        ),
      );
      if (result == null || result.redirectUri != brokerRedirect) {
        throw const PassAuthFailure('pass_unavailable');
      }
      return result.authorizationCode;
    }
    if (Platform.isMacOS) return _approveMac(pkce, state);
    final DesktopSsoBroker broker;
    if (Platform.isWindows) {
      broker = const WindowsNamedPipeSsoBroker(
        transport: WindowsPassPipe(),
        pipeName: r'\\.\pipe\oxwald-pass-sso',
        timeout: Duration(minutes: 2),
      );
      if (!await broker.isAvailable()) await _startWindowsPass();
    } else if (Platform.isLinux) {
      final runtime = Platform.environment['XDG_RUNTIME_DIR'];
      if (runtime == null || !runtime.startsWith('/')) {
        throw const PassAuthFailure('pass_unavailable');
      }
      broker = UnixSocketSsoBroker(
        socketPath: '$runtime/oxwald-pass/sso.sock',
        timeout: const Duration(minutes: 2),
      );
      if (!await broker.isAvailable()) await _startLinuxPass();
    } else {
      throw const PassAuthFailure('pass_unavailable');
    }
    for (
      var attempt = 0;
      attempt < 20 && !await broker.isAvailable();
      attempt++
    ) {
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }
    final result = await broker.requestAuthorization(
      DesktopSsoRequest(
        clientId: bufferAppId,
        codeChallenge: pkce.codeChallenge,
        scopes: bufferScopes,
        state: state,
        appName: 'OxwaldBuffer',
      ),
    );
    if (result == null || result.redirectUri != brokerRedirect) {
      throw const PassAuthFailure('pass_unavailable');
    }
    return result.authorizationCode;
  }

  Future<void> _startLinuxPass() async {
    for (final name in const ['oxwald_pass', 'oxwald-pass']) {
      try {
        await Process.start(name, const [], mode: ProcessStartMode.detached);
        return;
      } on ProcessException {
        // A portable installation may expose the other executable name.
      }
    }
  }

  Future<void> _startWindowsPass() async {
    for (final home in [
      Platform.environment['LOCALAPPDATA'],
      Platform.environment['ProgramFiles'],
    ]) {
      if (home == null) continue;
      final exe = File('$home\\Programs\\OxwaldPass\\OxwaldPass.exe');
      final alternative = File('$home\\OxwaldPass\\OxwaldPass.exe');
      for (final candidate in [exe, alternative]) {
        if (!await candidate.exists()) continue;
        await Process.start(
          candidate.path,
          const [],
          mode: ProcessStartMode.detached,
        );
        return;
      }
    }
  }

  Future<String> _approveMac(PkceChallenge pkce, String state) async {
    final callback = _callback = Completer<String>();
    _pendingState = state;
    try {
      final uri = Uri(
        scheme: 'oxwald-pass',
        host: 'sso',
        path: '/start',
        queryParameters: {
          'client_id': bufferAppId,
          'code_challenge': pkce.codeChallenge,
          'code_challenge_method': 'S256',
          'state': state,
          'scope': bufferScopes.join(' '),
        },
      );
      final result = await Process.run('/usr/bin/open', [
        '-b',
        _package,
        uri.toString(),
      ]);
      if (result.exitCode != 0) throw const PassAuthFailure('pass_unavailable');
      return await callback.future.timeout(const Duration(minutes: 2));
    } finally {
      _pendingState = null;
      _callback = null;
    }
  }

  bool handleCallback(Uri uri) {
    if (uri.scheme != 'oxwald-buffer' ||
        uri.host != 'sso' ||
        uri.path != '/complete') {
      return false;
    }
    final callback = _callback;
    if (callback == null ||
        callback.isCompleted ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        uri.queryParametersAll['state']?.length != 1 ||
        uri.queryParameters['state'] != _pendingState) {
      return true;
    }
    final code = uri.queryParameters['code'];
    if (code != null &&
        code.isNotEmpty &&
        code.length <= 2048 &&
        uri.queryParametersAll['code']?.length == 1) {
      callback.complete(code);
    } else {
      callback.completeError(const PassAuthFailure('access_denied'));
    }
    return true;
  }

  @override
  bool get browserPasskey =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  @override
  Future<void> openPasskeyApproval(Uri uri) async {
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      throw const PassAuthFailure('passkey_unavailable');
    }
  }

  @override
  Future<Map<String, dynamic>> assertPasskey(
    Map<String, dynamic> options,
  ) async {
    if (!Platform.isAndroid) throw const PassAuthFailure('passkey_unavailable');
    final request = AuthenticateRequestType.fromJson(
      options,
      preferImmediatelyAvailableCredentials: false,
    );
    final base64Url = RegExp(r'^[A-Za-z0-9_-]+$');
    bool valid(String value) =>
        base64Url.hasMatch(value) && value.length % 4 != 1;
    if (!valid(request.challenge) ||
        (request.allowCredentials?.any((credential) => !valid(credential.id)) ??
            false)) {
      throw const PassAuthFailure('invalid_passkey_challenge');
    }
    final authenticator = PasskeysAndroid();
    await authenticator.cancelCurrentAuthenticatorOperation();
    final response = await authenticator.authenticate(request);
    return response.toJson();
  }
}

class _AndroidPassBridge implements AndroidSsoBridge {
  const _AndroidPassBridge();
  static const _channel = MethodChannel('ru.oxwald.buffer/pass');

  @override
  Future<bool> isPackageInstalled(String packageName) async =>
      await _channel.invokeMethod<bool>('hasBroker') ?? false;

  @override
  Future<String?> getPackageSigningCertSha256(String packageName) =>
      _channel.invokeMethod<String>('brokerCertificate');

  @override
  Future<AndroidSsoResult?> launchSsoIntent(AndroidSsoRequest request) async {
    final result = await _channel.invokeMapMethod<String, String>('authorize', {
      'client_id': request.clientId,
      'code_challenge': request.codeChallenge,
      'code_challenge_method': request.codeChallengeMethod,
      'state': request.state,
      'scopes': request.scopes,
    });
    final code = result?['authorization_code'];
    final state = result?['state'];
    final redirect = result?['redirect_uri'];
    if (code == null || state == null || redirect == null) return null;
    return AndroidSsoResult(
      authorizationCode: code,
      state: state,
      redirectUri: redirect,
    );
  }
}

/// Lets the Pass updater find an unpacked, versioned Linux archive.
Future<void> rememberLinuxInstall() async {
  if (!Platform.isLinux) return;
  final path = File(Platform.resolvedExecutable).parent.path;
  if (!await File('$path/build-number').exists()) return;
  final home = Platform.environment['HOME'];
  final data =
      Platform.environment['XDG_DATA_HOME'] ??
      (home == null ? null : '$home/.local/share');
  if (data == null || !data.startsWith('/')) return;
  final marker = File('$data/oxwald-buffer/install-dir');
  await marker.parent.create(recursive: true);
  await marker.writeAsString('$path\n', flush: true);
}
