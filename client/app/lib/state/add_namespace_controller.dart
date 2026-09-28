import 'package:buffer_core/buffer_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'add_namespace_state.dart';
import 'core_providers.dart';

export 'add_namespace_state.dart';

/// Add-namespace flow S02 → (S03 TOFU) → S04 (README §7.3).
class AddNamespaceController extends AutoDisposeNotifier<AddNamespaceState> {
  @override
  AddNamespaceState build() => AddNamespaceState(
      deviceName: ref.read(bufferClientProvider).device.displayName);

  BufferClient get _c => ref.read(bufferClientProvider);

  /// Server field. A `buffer://host:port/name#fp=…` link fills the name and
  /// pins the certificate (S03 skipped).
  void setServerInput(String v) {
    if (ConnectLink.looksLikeLink(v)) {
      final link = ConnectLink.tryParse(v);
      state = state.copyWith(
          serverInput: v,
          link: link,
          clearLink: link == null,
          namespace: link?.namespace,
          clearError: true);
    } else {
      state = state.copyWith(serverInput: v, clearLink: true, clearError: true);
    }
  }

  /// A connect link opened from outside (deep link, [raw] may be invalid):
  /// restarts at S02 with it in the server field, keeping label, color and
  /// device name. Ignored (false) while a check or login is running.
  bool openLink(String raw) {
    if (state.busy) return false;
    final link = ConnectLink.tryParse(raw);
    state = AddNamespaceState(
        serverInput: raw,
        namespace: link?.namespace ?? state.namespace,
        link: link,
        label: state.label,
        color: state.color,
        deviceName: state.deviceName);
    return true;
  }

  void setNamespace(String v) =>
      state = state.copyWith(namespace: v.trim(), clearError: true);
  void setLabel(String v) => state = state.copyWith(label: v);
  void setColor(NamespaceColor c) => state = state.copyWith(color: c);
  void setDeviceName(String v) => state = state.copyWith(deviceName: v);

  /// S02 «Далее».
  Future<void> submitServer() async {
    if (state.busy) return;
    final link = state.link;
    ServerAddress? address = link?.address;
    if (link == null) {
      if (ConnectLink.looksLikeLink(state.serverInput)) {
        state = state.copyWith(error: AddError.invalidAddress);
        return;
      }
      address = ServerAddress.tryParse(state.serverInput);
      if (address == null) {
        state = state.copyWith(error: AddError.invalidAddress);
        return;
      }
    }
    final ns = state.namespace.trim();
    if (!namespaceNameRe.hasMatch(ns)) {
      state = state.copyWith(error: AddError.invalidNamespace);
      return;
    }
    state = state.copyWith(checking: true, clearError: true);
    try {
      final check = link != null && link.certSha256Hex != null
          ? await _c.checkLink(link)
          : await _c.checkServer(address!, ns);
      state = state.copyWith(
          checking: false,
          check: check,
          step: check.needsTrust ? AddStep.tofu : AddStep.password);
    } on Object catch (e) {
      _fail(e);
    }
  }

  /// S03 «Доверять этому серверу».
  Future<void> trust() async {
    final check = state.check;
    if (check == null || state.busy) return;
    state = state.copyWith(checking: true, clearError: true);
    try {
      final c = await _c.trustServer(check);
      state = state.copyWith(checking: false, check: c, step: AddStep.password);
    } on Object catch (e) {
      _fail(e);
      state = state.copyWith(step: AddStep.server);
    }
  }

  /// S03 «Отмена» / S04 «Назад».
  void back() => state = state.copyWith(
      step: AddStep.server, clearError: true, checking: false, loggingIn: false);

  /// S04 «Войти». Returns true on success ([AddNamespaceState.result]).
  Future<bool> submitPassword(String password) async {
    final check = state.check;
    if (check == null || state.busy) return false;
    if (password.isEmpty) {
      state = state.copyWith(error: AddError.passwordEmpty);
      return false;
    }
    state = state.copyWith(
        loggingIn: true, phase: LoginPhase.derivingKey, clearError: true);
    try {
      final cfg = await _c.addNamespace(
        check: check,
        password: password,
        label: state.label.trim().isEmpty ? null : state.label.trim(),
        color: state.effectiveColor,
        deviceName:
            state.deviceName.trim().isEmpty ? null : state.deviceName.trim(),
        onPhase: (p) => state = state.copyWith(phase: p),
      );
      state = state.copyWith(
          loggingIn: false, clearPhase: true, step: AddStep.done, result: cfg);
      return true;
    } on Object catch (e) {
      _fail(e);
      return false;
    }
  }

  void _fail(Object e) {
    var err = AddError.generic;
    int? retry;
    String? detail;
    if (e is ServerUnavailableException) {
      err = AddError.unavailable;
      detail = _short(e.cause);
    } else if (e is UnsupportedProtocolException) {
      err = AddError.protocol;
    } else if (e is CertificateMismatchException) {
      err = AddError.certChanged;
    } else if (e is WeakParamsException) {
      err = AddError.weakParams;
    } else if (e is DuplicateNamespaceException) {
      err = AddError.duplicate;
    } else if (e is BufferApiException) {
      switch (e.reason) {
        case ErrorReason.ERROR_REASON_INVALID_CREDENTIALS:
          err = AddError.auth;
        case ErrorReason.ERROR_REASON_RATE_LIMITED:
          err = AddError.rateLimited;
          retry = e.retryAfterSeconds;
        case ErrorReason.ERROR_REASON_TOO_MANY_DEVICES:
          err = AddError.tooManyDevices;
        case ErrorReason.ERROR_REASON_UNSUPPORTED_PROTOCOL_VERSION:
          err = AddError.protocol;
        case ErrorReason.ERROR_REASON_INVALID_NAMESPACE_NAME:
          err = AddError.invalidNamespace;
        default:
          detail = e.message;
      }
    } else {
      detail = _short(e);
    }
    state = state.copyWith(
        checking: false,
        loggingIn: false,
        clearPhase: true,
        error: err,
        errorDetail: detail,
        retryAfter: retry);
  }

  static String _short(Object e) {
    final s = e.toString();
    return s.length > 120 ? '${s.substring(0, 117)}…' : s;
  }
}

/// Connect link opened from outside, waiting for the add-namespace screen
/// to take it (see [AddNamespaceController.openLink]).
final pendingConnectLinkProvider = StateProvider<String?>((ref) => null);

final addNamespaceProvider =
    NotifierProvider.autoDispose<AddNamespaceController, AddNamespaceState>(
        AddNamespaceController.new);
