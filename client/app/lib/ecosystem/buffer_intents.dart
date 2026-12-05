import 'dart:io';

import 'package:flutter/services.dart';
import 'package:oxwald_intents/oxwald_intents.dart';
import 'package:oxwald_proto/oxwald_proto.dart' as proto;
import 'package:url_launcher/url_launcher.dart';

import 'buffer_account.dart';
import 'buffer_identity.dart';
import 'buffer_pass_auth.dart';

const largeTransferAction = 'buffer.transfer.large_file';

/// Local handoff after Pass confirms a manifest's capability. The app ID and
/// action come from the manifest, and content stays on this device.
class BufferIntents {
  BufferIntents(BufferAccount account)
    : _client = OxwaldIntents(
        cache: ManifestCache(),
        installedChecker: const _NativeHandler(),
        launcher: const _NativeHandler(),
        manifestSource: GrpcManifestSource(
          proto.AppsServiceClient(account.auth.channel),
          callOptionsProvider: () async =>
              BufferPassAuth.options(await account.accessToken(false)),
        ),
        callerAppId: bufferAppId,
      ),
      _platform = account.devicePlatform;

  final OxwaldIntents _client;
  final proto.DevicePlatform _platform;
  DateTime? _lastSync;

  Future<bool> openFile(String path, {String? mimeType}) async {
    try {
      await _sync();
      final matches = await _client.resolveFileHandlers(
        path,
        mimeType: mimeType,
      );
      for (final match in matches) {
        if (match.handler.actionId == largeTransferAction) continue;
        final result = await const _NativeHandler().openFileWithApp(
          match.manifest,
          path,
          mimeType: mimeType,
          actionId: match.handler.actionId,
        );
        if (result.launched) return true;
      }
      return false;
    } on Exception {
      return false;
    }
  }

  Future<bool> handoffLargeFile(
    String path,
    String name,
    String mime, {
    required String namespace,
  }) async {
    try {
      await _sync();
      final matches = await _client.resolveFileHandlers(name, mimeType: mime);
      for (final match in matches) {
        final manifest = match.manifest;
        if (match.handler.actionId != largeTransferAction ||
            !manifest.supportedActions.any(
              (a) => a.actionId == largeTransferAction,
            )) {
          continue;
        }
        final result = await const _NativeHandler().openFileWithApp(
          manifest,
          path,
          mimeType: mime,
          actionId: largeTransferAction,
          namespace: namespace,
        );
        if (result.launched) return true;
      }
    } on Exception {
      return false;
    }
    return false;
  }

  Future<void> _sync() async {
    final last = _lastSync;
    if (last != null &&
        DateTime.now().difference(last) < const Duration(minutes: 2)) {
      return;
    }
    await _client.syncManifests(
      platformFilter: _platform,
      tierFilter: proto.AppTier.APP_TIER_ECOSYSTEM,
    );
    _lastSync = DateTime.now();
  }
}

class _NativeHandler implements InstalledAppChecker, PlatformIntentLauncher {
  const _NativeHandler();
  static const _channel = MethodChannel('ru.oxwald.buffer/intents');
  static final _package = RegExp(
    r'^[A-Za-z][A-Za-z0-9_]*(?:\.[A-Za-z][A-Za-z0-9_]*)+$',
  );
  static final _scheme = RegExp(r'^oxwald-[a-z0-9][a-z0-9-]{0,40}$');

  @override
  Future<bool> isInstalled(proto.AppManifest app) async {
    if (app.appId == bufferAppId) return false;
    if (Platform.isAndroid) {
      if (!_package.hasMatch(app.androidPackage)) return false;
      return await _channel.invokeMethod<bool>('isInstalled', {
            'package': app.androidPackage,
          }) ??
          false;
    }
    return _scheme.hasMatch(app.uriScheme) &&
        await canLaunchUrl(Uri(scheme: app.uriScheme, host: 'action'));
  }

  @override
  Future<LaunchResult> openFileWithApp(
    proto.AppManifest app,
    String path, {
    String? mimeType,
    String? actionId,
    String? namespace,
  }) async {
    if (!await isInstalled(app)) return const LaunchResult(launched: false);
    final launched = Platform.isAndroid
        ? await _channel.invokeMethod<bool>('open', {
                'package': app.androidPackage,
                'path': path,
                'mime': mimeType,
                'action': actionId,
                'namespace': namespace,
              }) ??
              false
        : await launchUrl(
            Uri(
              scheme: app.uriScheme,
              host: 'action',
              pathSegments: [actionId ?? 'open'],
              queryParameters: {
                'file': Uri.file(path, windows: Platform.isWindows).toString(),
                'namespace': ?namespace,
              },
            ),
            mode: LaunchMode.externalApplication,
          );
    return LaunchResult(launched: launched, appId: app.appId);
  }

  @override
  Future<LaunchResult> openUri(Uri uri, {proto.AppManifest? app}) async {
    if (app == null ||
        uri.scheme != app.uriScheme ||
        !_scheme.hasMatch(uri.scheme)) {
      return const LaunchResult(launched: false);
    }
    return LaunchResult(
      launched: await launchUrl(uri, mode: LaunchMode.externalApplication),
      appId: app.appId,
    );
  }
}
