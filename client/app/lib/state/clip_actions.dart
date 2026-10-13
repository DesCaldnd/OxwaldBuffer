import 'dart:async';

import 'package:buffer_core/buffer_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../platform/clipboard_formats.dart';
import '../ui/theme/tokens.dart';
import 'action_result.dart';
import 'clipboard_wiper.dart';
import 'core_providers.dart';
import 'local_clipboard.dart';
import 'settings.dart';

/// Visual phase of a main ActionButton.
enum ActionPhase { idle, busy, success }

class ClipActionsState {
  const ClipActionsState(
      {this.push = ActionPhase.idle, this.pull = ActionPhase.idle});
  final ActionPhase push, pull;
  ClipActionsState copyWith({ActionPhase? push, ActionPhase? pull}) =>
      ClipActionsState(push: push ?? this.push, pull: pull ?? this.pull);
}

/// «Вставить» / «Скопировать» and history actions (README §7.4).
class ClipActionsNotifier extends Notifier<ClipActionsState> {
  final _timers = <Timer>[];

  @override
  ClipActionsState build() {
    ref.onDispose(() {
      for (final t in _timers) {
        t.cancel();
      }
    });
    return const ClipActionsState();
  }

  BufferClient get _client => ref.read(bufferClientProvider);

  void _flashSuccess({required bool push}) {
    state = push
        ? state.copyWith(push: ActionPhase.success)
        : state.copyWith(pull: ActionPhase.success);
    _timers.add(Timer(Motion.success, () {
      state = push
          ? state.copyWith(push: ActionPhase.idle)
          : state.copyWith(pull: ActionPhase.idle);
    }));
  }

  /// «Вставить»: reads the system clipboard and pushes it.
  ///
  /// * Rich text (HTML in the clipboard, «Отправлять форматированный
  ///   текст» on) goes as `text/html`; the core downgrades it to plain text
  ///   when some device is older than 1.4.0 (toast [ActionMessage.pushedPlain]).
  /// * [secret] («Отправить как секрет») or password-manager content with
  ///   «Отправлять как самоуничтожающийся» on: a sensitive clip living
  ///   `sensitiveLifetime` (toast [ActionMessage.pushedNotSecret] when an old
  ///   device forced a normal clip).
  Future<ActionResult> push({bool secret = false}) async {
    if (state.push == ActionPhase.busy) {
      return const ActionResult.fail(ActionMessage.failed);
    }
    state = state.copyWith(push: ActionPhase.busy);
    try {
      final payload =
          await ref.read(localClipboardProvider.notifier).refresh();
      final local = ref.read(localClipboardProvider);
      if (payload == null || payload.bytes.isEmpty) {
        state = state.copyWith(push: ActionPhase.idle);
        // Unreadable ≠ empty (Android without window focus, a format the
        // platform plugin failed on): say so instead of «буфер пуст».
        final err = local.readError;
        return err != null
            ? ActionResult.fail(ActionMessage.clipboardReadFailed, error: err)
            : const ActionResult.fail(ActionMessage.localEmpty);
      }
      final s = ref.read(settingsProvider);
      // Password-manager content goes as a secret only where secrets exist
      // (v1.2 server); an explicit «Отправить как секрет» always asks.
      final ttl = secret ||
              (local.concealed &&
                  s.sendConcealedAsSensitive &&
                  _client.state.features.v12)
          ? s.sensitiveLifetime.duration
          : null;
      final html = local.html;
      final rich = s.sendRichText && html != null && !payload.isImage
          ? ClipPayload.html(html.html, plainText: html.plainText)
          : null;
      final ns = _client.state.active?.label ?? '';
      final PushOutcome r;
      if (rich == null && ttl == null) {
        r = PushOutcome(await _client.push(payload));
      } else {
        r = await pushRich(_client, rich ?? payload,
            fallback: payload, sensitiveTtl: ttl);
      }
      ref.read(localClipboardProvider.notifier).markSent();
      _flashSuccess(push: true);
      return pushResultOf(r, ns: ns, secretTtl: ttl);
    } on Object catch (e) {
      state = state.copyWith(push: ActionPhase.idle);
      return failureOf(e);
    }
  }

  /// «Скопировать»: fetches the current (or [clipId]) clip into the
  /// system clipboard. Secret clips are written with the platform's
  /// sensitive markers and cleared again after [secretClearDelay].
  Future<ActionResult> pull([String? clipId]) async {
    final main = clipId == null;
    if (main) state = state.copyWith(pull: ActionPhase.busy);
    try {
      // Sensitivity and signature come from the clip actually fetched: for
      // "latest" it need not be state.current (cold start, replay).
      final item = await _client.pullItem(clipId);
      final p = item.payload!;
      if (main && (item.signature?.untrusted ?? false)) {
        // Blind «copy latest» (hotkey, tray, tile, widget): the user has not
        // seen the content; never copy one whose signature is invalid or
        // from a revoked device (open the clip to copy it explicitly).
        state = state.copyWith(pull: ActionPhase.idle);
        return const ActionResult.fail(ActionMessage.untrustedNotCopied);
      }
      final secret = item.isSensitive;
      // Remember first: the watcher may fire before write() returns. HTML
      // clips come back from the clipboard as their plain-text fallback.
      final echo = clipboardEchoBytes(p);
      await _client.rememberContent(echo);
      await ref
          .read(platformServicesProvider)
          .clipboard
          .write(p, sensitive: secret);
      if (main) _flashSuccess(push: false);
      if (secret) {
        final delay = secretClearDelay(
            item, ref.read(settingsProvider), ref.read(clockProvider)());
        await ref
            .read(clipboardWiperProvider)
            .track(item.id, echo, delay, image: p.isImage);
        return ActionResult(ActionMessage.pulledSecret,
            args: {'seconds': delay.inSeconds});
      }
      return const ActionResult(ActionMessage.pulled);
    } on Object catch (e) {
      if (main) state = state.copyWith(pull: ActionPhase.idle);
      return failureOf(e);
    }
  }

  /// «Закрепить» / «Открепить» (contract v1.2, for everybody).
  Future<ActionResult> pin(String id, bool pinned) => _run(
      pinned ? ActionMessage.pinned : ActionMessage.unpinned,
      () => _client.pinClip(id, pinned));

  Future<ActionResult> _run(
      ActionMessage ok, Future<void> Function() f) async {
    try {
      await f();
      return ActionResult(ok);
    } on Object catch (e) {
      return failureOf(e);
    }
  }

  /// History «Сделать текущим».
  Future<ActionResult> makeCurrent(String id) =>
      _run(ActionMessage.madeCurrent, () => _client.makeCurrent(id));

  /// History «Удалить у всех» (confirm in UI first).
  Future<ActionResult> deleteClip(String id) =>
      _run(ActionMessage.deleted, () => _client.deleteClip(id));

  /// History «Повторить» for a failed upload.
  Future<ActionResult> retryUpload(String id) =>
      _run(ActionMessage.retried, () => _client.retryUpload(id));

  /// S09 «Сохранить картинку».
  Future<ActionResult> saveImage(String id) async {
    try {
      final p = await _client.pull(id);
      final path =
          await ref.read(platformServicesProvider).files.saveImage(p.bytes, p.mime);
      if (path == null) return const ActionResult.fail(ActionMessage.failed);
      return ActionResult(ActionMessage.saved, args: {'path': path});
    } on Object catch (e) {
      return failureOf(e);
    }
  }
}

/// Pushes [p] with the v1.2 options; an HTML clip too large for the text
/// limit is sent as its plain-text [fallback] instead.
Future<PushOutcome> pushRich(BufferClient client, ClipPayload p,
    {required ClipPayload fallback, Duration? sensitiveTtl}) async {
  try {
    return await client.pushClip(p, sensitiveTtl: sensitiveTtl);
  } on ClipTooLargeException {
    if (!p.isHtml || identical(p, fallback)) rethrow;
    final r = await client.pushClip(fallback, sensitiveTtl: sensitiveTtl);
    return PushOutcome(r.result,
        clipId: r.clipId,
        downgradedToPlainText: true,
        sensitiveDropped: r.sensitiveDropped,
        opaque: r.opaque,
        signed: r.signed);
  }
}

/// Toast for a manual push.
ActionResult pushResultOf(PushOutcome r,
    {required String ns, Duration? secretTtl}) {
  if (r.result == PushResult.queued) {
    return const ActionResult(ActionMessage.queued);
  }
  if (r.result == PushResult.duplicate) {
    return ActionResult(ActionMessage.duplicate, args: {'ns': ns});
  }
  if (secretTtl != null && r.sensitiveDropped) {
    return ActionResult(ActionMessage.pushedNotSecret,
        args: {'ns': ns}, notice: true);
  }
  if (r.downgradedToPlainText) {
    return ActionResult(ActionMessage.pushedPlain,
        args: {'ns': ns}, notice: true);
  }
  if (secretTtl != null) {
    return ActionResult(ActionMessage.pushedSecret,
        args: {'ns': ns, 'seconds': secretTtl.inSeconds});
  }
  return ActionResult(ActionMessage.pushed, args: {'ns': ns});
}

final clipActionsProvider =
    NotifierProvider<ClipActionsNotifier, ClipActionsState>(
        ClipActionsNotifier.new);

/// Keeps [settingsProvider] referenced for auto-send consumers.
final pausedProvider = Provider<bool>((ref) =>
    ref.watch(settingsProvider).isPaused(ref.watch(clockProvider)()));
