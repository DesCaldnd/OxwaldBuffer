import 'dart:async';

import 'package:buffer_core/buffer_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core_providers.dart';
import 'settings.dart';

/// "Мой буфер сейчас" (S05, desktop): what the system clipboard holds.
class LocalClip {
  const LocalClip(
      {this.payload,
      this.sent = false,
      this.loaded = false,
      this.concealed = false});
  final ClipPayload? payload;

  /// Marked concealed by a password manager: the card must not show it.
  final bool concealed;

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
    var concealed = false;
    try {
      final snap = await ref
          .read(platformServicesProvider)
          .clipboard
          .snapshot(preferImage: prefer);
      p = snap.payload;
      concealed = snap.concealed;
    } on Object {
      p = null;
    }
    state = LocalClip(payload: p, loaded: true, concealed: concealed);
    return p;
  }

  void markSent() => state = LocalClip(
      payload: state.payload,
      sent: true,
      loaded: true,
      concealed: state.concealed);
}

final localClipboardProvider =
    NotifierProvider<LocalClipboardNotifier, LocalClip>(LocalClipboardNotifier.new);
