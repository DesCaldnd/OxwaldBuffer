import 'dart:async';

import 'package:buffer_core/buffer_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../platform/platform_interfaces.dart' show ClipboardHtml;
import 'core_providers.dart';
import 'settings.dart';

/// "Мой буфер сейчас" (S05, desktop): what the system clipboard holds.
class LocalClip {
  const LocalClip(
      {this.payload,
      this.sent = false,
      this.loaded = false,
      this.concealed = false,
      this.html});
  final ClipPayload? payload;

  /// Rich text in the clipboard next to the plain-text [payload] (copy from
  /// a browser / office app); null for plain text and images. Sending it as
  /// `text/html` is up to the push path (CONTRACT §13.5 sender rule).
  final ClipboardHtml? html;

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
    ClipboardHtml? html;
    var concealed = false;
    try {
      final snap = await ref
          .read(platformServicesProvider)
          .clipboard
          .snapshot(preferImage: prefer);
      p = snap.payload;
      concealed = snap.concealed;
      html = snap.html;
    } on Object {
      p = null;
    }
    state = LocalClip(
        payload: p, loaded: true, concealed: concealed, html: html);
    return p;
  }

  void markSent() => state = LocalClip(
      payload: state.payload,
      sent: true,
      loaded: true,
      concealed: state.concealed,
      html: state.html);
}

final localClipboardProvider =
    NotifierProvider<LocalClipboardNotifier, LocalClip>(LocalClipboardNotifier.new);
