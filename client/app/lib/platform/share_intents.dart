import 'dart:async';

import 'package:receive_sharing_intent/receive_sharing_intent.dart';

import 'native_files.dart';
import 'platform_interfaces.dart';

/// «Поделиться → Buffer» (S18).
///
/// * Android: MainActivity.kt takes shared streams (`EXTRA_STREAM`) out of
///   the intent before receive_sharing_intent sees it — the plugin would
///   copy every shared file into the cache on the main thread (a 4 GiB
///   share = minutes of frozen UI + a duplicate). They arrive here as
///   `content://` URIs via [NativeFiles.takeShared] and are streamed on
///   upload. Plain-text shares still go through the plugin.
/// * iOS needs a Share Extension target with an App Group (not set up yet,
///   see README §7.5).
class PluginShareIntents implements ShareIntentService {
  PluginShareIntents({this.native});

  /// Android only.
  final NativeFiles? native;

  ReceiveSharingIntent get _p => ReceiveSharingIntent.instance;

  static List<SharedPayload> _map(List<SharedMediaFile> files) => [
        for (final f in files)
          if (f.type == SharedMediaType.text || f.type == SharedMediaType.url)
            SharedPayload.text(f.path)
          else
            SharedPayload.file(f.path, mime: f.mimeType ?? ''),
      ];

  @override
  Future<List<SharedPayload>> initial() async => [
        ..._map(await _p.getInitialMedia()),
        ...?await native?.takeShared(),
      ];

  @override
  Stream<List<SharedPayload>> get stream {
    final n = native;
    if (n == null) return _p.getMediaStream().map(_map);
    late final StreamController<List<SharedPayload>> c;
    final subs = <StreamSubscription<Object?>>[];
    c = StreamController<List<SharedPayload>>(
      onListen: () {
        subs
          ..add(_p.getMediaStream().map(_map).listen(c.add, onError: c.addError))
          ..add(n.sharedSignals.asyncMap((_) => n.takeShared()).listen((l) {
            if (l.isNotEmpty) c.add(l);
          }, onError: c.addError));
      },
      onCancel: () async {
        for (final s in subs) {
          await s.cancel();
        }
      },
    );
    return c.stream;
  }

  @override
  Future<void> reset() async => _p.reset();
}
