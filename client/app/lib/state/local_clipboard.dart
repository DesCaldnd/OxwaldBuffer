import 'dart:async';

import 'package:buffer_core/buffer_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core_providers.dart';
import 'settings.dart';

/// "Мой буфер сейчас" (S05, desktop): what the system clipboard holds.
class LocalClip {
  const LocalClip({this.payload, this.sent = false, this.loaded = false});
  final ClipPayload? payload;

  /// Already pushed to the shared buffer ("Отправлено" badge).
  final bool sent;
  final bool loaded;

  bool get isEmpty => payload == null || payload!.bytes.isEmpty;
}

class LocalClipboardNotifier extends Notifier<LocalClip> {
  @override
  LocalClip build() {
    final p = ref.watch(platformServicesProvider);
    final sub = p.watcher.changes.listen((_) => refresh());
    ref.onDispose(sub.cancel);
    scheduleMicrotask(refresh);
    return const LocalClip();
  }

  Future<ClipPayload?> refresh() async {
    final prefer = ref.read(settingsProvider).preferImage;
    ClipPayload? p;
    try {
      p = await ref.read(platformServicesProvider).clipboard.read(preferImage: prefer);
    } on Object {
      p = null;
    }
    state = LocalClip(payload: p, loaded: true);
    return p;
  }

  void markSent() => state = LocalClip(payload: state.payload, sent: true, loaded: true);
}

final localClipboardProvider =
    NotifierProvider<LocalClipboardNotifier, LocalClip>(LocalClipboardNotifier.new);
