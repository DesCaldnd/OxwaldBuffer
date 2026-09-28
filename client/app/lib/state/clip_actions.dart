import 'dart:async';

import 'package:buffer_core/buffer_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../platform/clipboard_formats.dart';
import '../ui/theme/tokens.dart';
import 'action_result.dart';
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
  Future<ActionResult> push() async {
    if (state.push == ActionPhase.busy) {
      return const ActionResult.fail(ActionMessage.failed);
    }
    state = state.copyWith(push: ActionPhase.busy);
    try {
      final payload =
          await ref.read(localClipboardProvider.notifier).refresh();
      if (payload == null || payload.bytes.isEmpty) {
        state = state.copyWith(push: ActionPhase.idle);
        return const ActionResult.fail(ActionMessage.localEmpty);
      }
      final r = await _client.push(payload);
      ref.read(localClipboardProvider.notifier).markSent();
      _flashSuccess(push: true);
      final ns = _client.state.active?.label ?? '';
      return switch (r) {
        PushResult.sent => ActionResult(ActionMessage.pushed, args: {'ns': ns}),
        PushResult.queued => const ActionResult(ActionMessage.queued),
        PushResult.duplicate =>
          ActionResult(ActionMessage.duplicate, args: {'ns': ns}),
      };
    } on Object catch (e) {
      state = state.copyWith(push: ActionPhase.idle);
      return failureOf(e);
    }
  }

  /// «Скопировать»: fetches the current (or [clipId]) clip into the
  /// system clipboard.
  Future<ActionResult> pull([String? clipId]) async {
    final main = clipId == null;
    if (main) state = state.copyWith(pull: ActionPhase.busy);
    try {
      final p = await _client.pull(clipId);
      // Remember first: the watcher may fire before write() returns. HTML
      // clips come back from the clipboard as their plain-text fallback.
      await _client.rememberContent(clipboardEchoBytes(p));
      await ref.read(platformServicesProvider).clipboard.write(p);
      if (main) _flashSuccess(push: false);
      return const ActionResult(ActionMessage.pulled);
    } on Object catch (e) {
      if (main) state = state.copyWith(pull: ActionPhase.idle);
      return failureOf(e);
    }
  }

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

final clipActionsProvider =
    NotifierProvider<ClipActionsNotifier, ClipActionsState>(
        ClipActionsNotifier.new);

/// Keeps [settingsProvider] referenced for auto-send consumers.
final pausedProvider = Provider<bool>((ref) =>
    ref.watch(settingsProvider).isPaused(ref.watch(clockProvider)()));
