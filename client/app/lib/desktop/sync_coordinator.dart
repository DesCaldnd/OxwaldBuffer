import 'dart:async';

import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/foundation.dart';

import '../l10n/gen/app_localizations.dart';
import '../platform/clipboard_formats.dart';
import '../platform/platform_services.dart';
import '../state/clipboard_wiper.dart';
import '../state/settings.dart';
import '../ui/util/clip_text.dart';
import 'loop_guard.dart';

/// Why a clipboard change was (not) auto-sent.
enum AutoSendOutcome {
  disabled,
  paused,

  /// Within the ignore window after our own write.
  echo,

  /// Marked concealed/transient by a password manager.
  concealed,
  empty,

  /// Same SHA-256 as the last written/sent content.
  known,

  /// No active namespace, session not active or no key.
  notReady,
  sent,
  queued,
  duplicate,
  failed,
}

/// What happened to a clip added by another device.
enum AutoReceiveOutcome {
  fromSelf,
  disabled,
  paused,

  /// Superseded by a newer clip or a namespace switch while fetching.
  stale,

  /// Replayed / older than the newest clip already seen
  /// ([HistoryItem.isReplay]): never auto-written, not notified.
  replay,

  /// The sender signature is invalid or from a revoked device (contract v1.2,
  /// [HistoryItem.canAutoCopy]): never auto-written; the UI warns.
  untrusted,
  written,
  failed,
}

/// Desktop clipboard sync (README §8): auto-send on local clipboard
/// changes, auto-receive of clips from other devices, loop protection,
/// pause, password-manager exclusion and S15 system notifications.
///
/// Contract v1.2: password-manager content is sent as a secret clip when
/// «Не отправлять содержимое менеджеров паролей» is off and «Отправлять как
/// самоуничтожающийся» on; rich text goes as `text/html` («Отправлять
/// форматированный текст»); received secret clips are written with the
/// sensitive markers and wiped by [wiper]; clips with an invalid signature
/// are never written automatically.
///
/// Pure Dart over [BufferClient] + [PlatformServices], so it is unit-tested
/// with fakes; `desktop_integration.dart` wires it to Riverpod.
class SyncCoordinator {
  SyncCoordinator({
    required this.client,
    required this.services,
    required this.settings,
    required this.l10n,
    DateTime Function()? clock,
    LoopGuard? guard,
    this.wiper,
    bool Function()? locked,
  })  : locked = locked ?? _never,
        clock = clock ?? DateTime.now,
        guard = guard ?? LoopGuard();

  /// Clears received secret clips from the clipboard (null: never).
  final ClipboardWiper? wiper;

  /// The app lock is engaged (S12): notifications show no clip content.
  final bool Function() locked;
  static bool _never() => false;

  final BufferClient client;
  final PlatformServices services;
  final AppSettings Function() settings;
  final AppLocalizations Function() l10n;
  final DateTime Function() clock;
  final LoopGuard guard;

  final _subs = <StreamSubscription<Object?>>[];
  final _changes = StreamController<void>.broadcast();
  Future<void> _sendChain = Future.value();
  var _recvSeq = 0;
  var _running = false;

  /// Last auto-send / auto-receive failure (tray error icon); null after a
  /// success.
  Object? get lastError => _lastError;
  Object? _lastError;

  /// Fires when [lastError] changes.
  Stream<void> get changes => _changes.stream;

  bool get isRunning => _running;

  Future<void> start() async {
    if (_running || !services.isDesktop) return;
    _running = true;
    _subs
      ..add(services.watcher.changes.listen((_) => handleClipboardChange()))
      ..add(client.events.listen((e) {
        if (e is ClipAddedEvent) unawaited(handleClipAdded(e.item));
      }));
    await services.watcher.start();
  }

  Future<void> stop() async {
    if (!_running) return;
    _running = false;
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    _recvSeq++;
    await services.watcher.stop();
  }

  Future<void> dispose() async {
    await stop();
    await _changes.close();
  }

  void _setError(Object? e) {
    if (identical(e, _lastError) || (e == null && _lastError == null)) return;
    _lastError = e;
    if (!_changes.isClosed) _changes.add(null);
  }

  bool get _ready {
    final s = client.state;
    return s.active != null &&
        s.session.status == SessionStatus.active &&
        s.keys.status == KeyStatus.ready &&
        !s.certificateChanged;
  }

  // ------------------------------------------------------------ auto-send

  /// Handles one system clipboard change. Changes are processed one at a
  /// time, in order.
  Future<AutoSendOutcome> handleClipboardChange() {
    final seen = clock();
    final f = _sendChain.then((_) => _autoSend(seen));
    _sendChain = f.then((_) {}, onError: (Object _) {});
    return f;
  }

  Future<AutoSendOutcome> _autoSend(DateTime seen) async {
    final s = settings();
    if (!s.autoSend) return AutoSendOutcome.disabled;
    if (s.isPaused(seen)) return AutoSendOutcome.paused;
    if (guard.inIgnoreWindow(seen)) return AutoSendOutcome.echo;
    final ClipboardSnapshot snap;
    try {
      // One snapshot for the password-manager check and the content, so
      // the clipboard cannot change in between.
      snap = await services.clipboard.snapshot(
          preferImage: s.preferImage, skipConcealed: s.skipPasswordManagers);
    } on Object catch (e) {
      debugPrint('auto-send: clipboard read failed: $e');
      return AutoSendOutcome.empty;
    }
    if (s.skipPasswordManagers && snap.concealed) {
      return AutoSendOutcome.concealed;
    }
    final p = snap.payload;
    if (p == null || p.bytes.isEmpty) return AutoSendOutcome.empty;
    final hash = await LoopGuard.hashOf(p.bytes);
    if (guard.isKnown(hash)) return AutoSendOutcome.known;
    if (!_ready) return AutoSendOutcome.notReady;
    guard.remember(hash);
    final ttl = snap.concealed && s.sendConcealedAsSensitive
        ? s.sensitiveLifetime.duration
        : null;
    final html = snap.html;
    final rich = s.sendRichText && html != null && !p.isImage
        ? ClipPayload.html(html.html, plainText: html.plainText)
        : null;
    try {
      final PushResult r;
      if (rich == null && ttl == null) {
        r = await client.push(p, auto: true);
      } else {
        r = (await _pushClip(rich ?? p, p, ttl)).result;
      }
      _setError(null);
      return switch (r) {
        PushResult.sent => AutoSendOutcome.sent,
        PushResult.queued => AutoSendOutcome.queued,
        PushResult.duplicate => AutoSendOutcome.duplicate,
      };
    } on Object catch (e) {
      debugPrint('auto-send failed: $e');
      _setError(e);
      return AutoSendOutcome.failed;
    }
  }

  Future<PushOutcome> _pushClip(
      ClipPayload p, ClipPayload fallback, Duration? ttl) async {
    try {
      return await client.pushClip(p, auto: true, sensitiveTtl: ttl);
    } on ClipTooLargeException {
      if (!p.isHtml) rethrow;
      return client.pushClip(fallback, auto: true, sensitiveTtl: ttl);
    }
  }

  // ---------------------------------------------------------- auto-receive

  /// Handles a clip added to the active namespace: writes it into the
  /// system clipboard (auto-receive) and shows a notification when the
  /// window is hidden.
  Future<AutoReceiveOutcome> handleClipAdded(HistoryItem item) async {
    if (item.fromSelf) return AutoReceiveOutcome.fromSelf;
    // A server (or network attacker) replaying an old clip must not be able
    // to overwrite the clipboard with it; manual «Скопировать» still works.
    if (item.isReplay) return AutoReceiveOutcome.replay;
    final seq = ++_recvSeq;
    final ns = client.state.active;
    final s = settings();
    final write = s.autoReceive && !s.isPaused(clock());
    ClipPayload? payload = item.payload;
    if (write || s.notifications) {
      try {
        payload ??= await client.pull(item.id);
      } on Object catch (e) {
        debugPrint('auto-receive: fetch failed: $e');
        if (write) {
          _setError(e);
          return AutoReceiveOutcome.failed;
        }
      }
    }
    if (seq != _recvSeq || client.state.active?.id != ns?.id) {
      return AutoReceiveOutcome.stale;
    }
    // The signature is known once decrypted: look at the fresh item.
    final fresh =
        client.state.history.where((h) => h.id == item.id).firstOrNull ?? item;
    if ((fresh.signature?.untrusted ?? false) ||
        (item.signature?.untrusted ?? false)) {
      return AutoReceiveOutcome.untrusted;
    }
    final secret = item.isSensitive || fresh.isSensitive;

    var outcome = !s.autoReceive
        ? AutoReceiveOutcome.disabled
        : (write ? AutoReceiveOutcome.written : AutoReceiveOutcome.paused);
    if (write && payload != null) {
      try {
        // HTML clips come back from the clipboard as their plain text.
        final echo = clipboardEchoBytes(payload);
        final hash = await LoopGuard.hashOf(echo);
        guard.markWritten(hash, clock());
        await services.clipboard.write(payload, sensitive: secret);
        guard.markWritten(hash, clock());
        await client.rememberContent(echo);
        if (secret) {
          await wiper?.track(
              item.id, echo, secretClearDelay(fresh, settings(), clock()),
              image: payload.isImage);
        }
        _setError(null);
      } on Object catch (e) {
        debugPrint('auto-receive: clipboard write failed: $e');
        _setError(e);
        outcome = AutoReceiveOutcome.failed;
      }
    }
    await _notify(fresh, secret ? null : payload, ns?.label ?? '',
        written: outcome == AutoReceiveOutcome.written);
    return outcome;
  }

  /// S15: «Семья · MacBook Pro» + first line / «Изображение 1920×1200»
  /// (secret clips: «Секретный клип», never the content).
  Future<void> _notify(HistoryItem item, ClipPayload? payload, String ns,
      {required bool written}) async {
    if (!settings().notifications) return;
    try {
      if (await services.window.isVisible()) return;
      final l = l10n();
      final shown = payload == null ? item : item.copyWith(payload: payload);
      // Locked (S12): the sender only, never the content.
      var body = locked()
          ? l.notifLockedBody
          : payload == null && item.kind == ClipKind.CLIP_KIND_IMAGE
              ? l.notifImage
              : clipPreview(l, shown);
      if (written) {
        body = l.desktopNotifInClipboard(
            body, services.isMac ? '⌘V' : 'Ctrl+V');
      }
      await services.notifications.show(
          title: [ns, item.senderName].where((e) => e.isNotEmpty).join(' · '),
          body: body);
    } on Object catch (e) {
      debugPrint('notification failed: $e');
    }
  }
}
