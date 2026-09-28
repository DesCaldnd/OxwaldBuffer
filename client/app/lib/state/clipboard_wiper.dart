import 'dart:async';

import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../platform/platform_interfaces.dart';
import 'core_providers.dart';
import 'settings.dart';

/// Removes secret clips (contract v1.2, CONTRACT.md §13.2) from the system
/// clipboard: after the clear delay ([secretClearDelay]) or as soon as the
/// clip expires (`ClipDeleted` with `SENSITIVE_EXPIRED`) — but only while
/// the clipboard still holds that content (compared by SHA-256, so
/// something the user copied meanwhile is never wiped).
///
/// Pure Dart; [clipboardWiperProvider] wires it to the app.
class ClipboardWiper {
  ClipboardWiper(this._clipboard,
      {Timer Function(Duration, void Function())? timer})
      : _timer = timer ?? Timer.new;

  final ClipboardService Function() _clipboard;
  final Timer Function(Duration, void Function()) _timer;
  final _tracked = <String, _Tracked>{};

  /// Ids of secret clips that may still be in the clipboard.
  Iterable<String> get tracked => _tracked.keys;

  /// A secret clip [clipId] was written into the clipboard; [echoBytes] is
  /// what a later read returns (`clipboardEchoBytes`). Cleared after
  /// [delay].
  Future<void> track(String clipId, Uint8List echoBytes, Duration delay,
      {bool image = false}) async {
    final hash = await sha256(echoBytes);
    _tracked.remove(clipId)?.timer.cancel();
    final t = _timer(delay, () => unawaited(wipe(clipId)));
    _tracked[clipId] = _Tracked(hash, image, t);
  }

  /// Clears the clipboard now if it still holds [clipId]'s content.
  /// True when it was cleared.
  Future<bool> wipe(String clipId) async {
    final e = _tracked.remove(clipId);
    if (e == null) return false;
    e.timer.cancel();
    final cb = _clipboard();
    try {
      final p = await cb.read(preferImage: e.image);
      if (p == null && cb is OwnSecretClipboard) {
        // Unreadable (Android 10+ without window focus: the timer usually
        // fires in the background): the platform checks that the secret
        // it wrote is still there.
        return await (cb as OwnSecretClipboard).clearOwnSecret();
      }
      if (p == null || p.bytes.isEmpty) return false;
      if (!constantTimeEquals(await sha256(p.bytes), e.hash)) return false;
      await cb.clear();
      return true;
    } on Object catch (err) {
      debugPrint('clipboard wipe failed: $err');
      return false;
    }
  }

  /// Handles core events: an expired secret clip is wiped at once.
  void onEvent(SyncEvent e) {
    if (e is ClipDeletedEvent &&
        e.reason == ClipDeletedReason.CLIP_DELETED_REASON_SENSITIVE_EXPIRED) {
      unawaited(wipe(e.clipId));
    }
  }

  void dispose() {
    for (final e in _tracked.values) {
      e.timer.cancel();
    }
    _tracked.clear();
  }
}

class _Tracked {
  _Tracked(this.hash, this.image, this.timer);
  final Uint8List hash;
  final bool image;
  final Timer timer;
}

/// How long a received secret [item] may stay in the clipboard:
/// `min(expires_at − now, setting)` (CONTRACT.md §13.2).
Duration secretClearDelay(HistoryItem item, AppSettings s, DateTime now) =>
    item.clipboardClearDelay(now,
        localSetting: s.clipboardClearDelay.duration) ??
    s.clipboardClearDelay.duration;

/// The app's [ClipboardWiper], fed by the client's events.
final clipboardWiperProvider = Provider<ClipboardWiper>((ref) {
  final w = ClipboardWiper(() => ref.read(platformServicesProvider).clipboard);
  final sub = ref.watch(bufferClientProvider).events.listen(w.onEvent);
  ref.onDispose(() {
    sub.cancel();
    w.dispose();
  });
  return w;
});
