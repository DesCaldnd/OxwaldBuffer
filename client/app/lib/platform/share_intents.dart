import 'package:receive_sharing_intent/receive_sharing_intent.dart';

import 'platform_interfaces.dart';

/// «Поделиться → Buffer» (S18) via receive_sharing_intent: Android
/// `ACTION_SEND` / `SEND_MULTIPLE` (`*/*`, AndroidManifest.xml); shared
/// content URIs are copied to the app cache by the plugin. iOS needs a Share
/// Extension target with an App Group (not set up yet, see README §7.5).
class PluginShareIntents implements ShareIntentService {
  ReceiveSharingIntent get _p => ReceiveSharingIntent.instance;

  static List<SharedPayload> _map(List<SharedMediaFile> files) => [
        for (final f in files)
          if (f.type == SharedMediaType.text || f.type == SharedMediaType.url)
            SharedPayload.text(f.path)
          else
            SharedPayload.file(f.path, mime: f.mimeType ?? ''),
      ];

  @override
  Future<List<SharedPayload>> initial() async =>
      _map(await _p.getInitialMedia());

  @override
  Stream<List<SharedPayload>> get stream => _p.getMediaStream().map(_map);

  @override
  Future<void> reset() async => _p.reset();
}
