import 'package:buffer_core/buffer_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'action_result.dart';
import 'core_providers.dart';

/// Namespace-level actions (S06, S11). Stateless; errors → [ActionResult].
class NamespaceActions {
  NamespaceActions(this._ref);
  final Ref _ref;

  BufferClient get _c => _ref.read(bufferClientProvider);

  Future<ActionResult> _run(ActionMessage ok, Future<void> Function() f) async {
    try {
      await f();
      return ActionResult(ok);
    } on Object catch (e) {
      return failureOf(e);
    }
  }

  /// S06: make [id] active.
  Future<ActionResult> switchTo(String id) =>
      _run(ActionMessage.updated, () => _c.switchTo(id));

  /// S11: label / color / this device name.
  Future<ActionResult> update(String id,
      {String? label, NamespaceColor? color, String? deviceName}) {
    final cfg = _c.state.namespaces.namespaces.where((n) => n.id == id).firstOrNull;
    if (cfg == null) {
      return Future.value(const ActionResult.fail(ActionMessage.failed));
    }
    return _run(
        ActionMessage.updated,
        () => _c.updateNamespace(
            cfg.copyWith(label: label, color: color, deviceName: deviceName)));
  }

  /// S11 «Выйти».
  Future<ActionResult> logout() => _run(ActionMessage.loggedOut, _c.logout);

  /// S11 «Удалить неймспейс с устройства».
  Future<ActionResult> remove(String id) =>
      _run(ActionMessage.removed, () => _c.removeNamespace(id));
}

final namespaceActionsProvider =
    Provider<NamespaceActions>((ref) => NamespaceActions(ref));

/// State of a password login form (S13 relogin).
class LoginFormState {
  const LoginFormState(
      {this.busy = false, this.phase, this.error, this.retryAfter, this.done = false});
  final bool busy;
  final LoginPhase? phase;

  /// [ActionMessage] of the last failure (e.g. auth → «Неверный пароль»).
  final LoginError? error;

  /// Rate limit: seconds to wait before retrying.
  final int? retryAfter;
  final bool done;
}

enum LoginError {
  auth,
  rateLimited,
  unavailable,
  tooManyDevices,
  certChanged,

  /// Server Argon2 params below the client floor (refused).
  weakParams,

  /// Salt/params changed since the last login and the user declined.
  paramsChanged,
  generic,
}

LoginError loginErrorOf(Object e) {
  if (e is BufferApiException) {
    switch (e.reason) {
      case ErrorReason.ERROR_REASON_INVALID_CREDENTIALS:
        return LoginError.auth;
      case ErrorReason.ERROR_REASON_RATE_LIMITED:
        return LoginError.rateLimited;
      case ErrorReason.ERROR_REASON_TOO_MANY_DEVICES:
        return LoginError.tooManyDevices;
      default:
        return LoginError.generic;
    }
  }
  if (e is ServerUnavailableException) return LoginError.unavailable;
  if (e is CertificateMismatchException) return LoginError.certChanged;
  if (e is WeakParamsException) return LoginError.weakParams;
  if (e is NamespaceParamsChangedException) return LoginError.paramsChanged;
  return LoginError.generic;
}

/// S13 «Войти» for the active namespace.
class ReloginNotifier extends AutoDisposeNotifier<LoginFormState> {
  @override
  LoginFormState build() => const LoginFormState();

  /// Logs in again. When the server's password salt/params differ from the
  /// last login ([NamespaceParamsChangedException], thrown before the
  /// password is used), [confirmParamsChange] asks the user; on yes the
  /// login is retried with `acceptParamsChange`, otherwise (or without a
  /// callback) it fails with [LoginError.paramsChanged].
  Future<bool> submit(String password,
      {Future<bool> Function(NamespaceParamsChangedException e)?
          confirmParamsChange}) async {
    if (password.isEmpty || state.busy) return false;
    state = const LoginFormState(busy: true, phase: LoginPhase.derivingKey);
    final client = ref.read(bufferClientProvider);
    void onPhase(LoginPhase p) => state = LoginFormState(busy: true, phase: p);
    try {
      try {
        await client.relogin(password, onPhase: onPhase);
      } on NamespaceParamsChangedException catch (e) {
        if (confirmParamsChange == null || !await confirmParamsChange(e)) {
          rethrow;
        }
        state = const LoginFormState(busy: true, phase: LoginPhase.derivingKey);
        await client.relogin(password,
            onPhase: onPhase, acceptParamsChange: true);
      }
      state = const LoginFormState(done: true);
      return true;
    } on Object catch (e) {
      state = LoginFormState(
          error: loginErrorOf(e),
          retryAfter: e is BufferApiException ? e.retryAfterSeconds : null);
      return false;
    }
  }
}

final reloginProvider =
    NotifierProvider.autoDispose<ReloginNotifier, LoginFormState>(
        ReloginNotifier.new);
