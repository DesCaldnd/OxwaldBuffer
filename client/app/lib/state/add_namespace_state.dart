import 'package:buffer_core/buffer_core.dart';

/// S02 → (S03) → S04 → done.
enum AddStep { server, tofu, password, done }

enum AddError {
  /// Server field: not `host:port`.
  invalidAddress,

  /// Namespace field: bad name.
  invalidNamespace,

  /// Server field / banner: «Сервер недоступен».
  unavailable,

  /// «Неподдерживаемая версия протокола».
  protocol,

  /// Pin from link / TOFU does not match («Сертификат сервера изменился»).
  certChanged,

  /// «Этот неймспейс уже добавлен».
  duplicate,

  /// Password field: «Неверный пароль или имя неймспейса».
  auth,

  /// Banner with countdown ([AddNamespaceState.retryAfter]).
  rateLimited,
  tooManyDevices,

  /// The server demands Argon2 params below the client floor: refused
  /// before the password is used (misconfigured or malicious server).
  weakParams,
  passwordEmpty,
  generic,
}

class AddNamespaceState {
  const AddNamespaceState({
    this.step = AddStep.server,
    this.serverInput = '',
    this.namespace = '',
    this.label = '',
    this.color,
    this.deviceName = '',
    this.link,
    this.checking = false,
    this.loggingIn = false,
    this.phase,
    this.error,
    this.errorDetail,
    this.check,
    this.retryAfter,
    this.result,
  });

  final AddStep step;
  final String serverInput, namespace, label, deviceName;

  /// Picked color; null → [defaultColorFor] of the name.
  final NamespaceColor? color;

  /// Parsed connect link when [serverInput] is `buffer://…`.
  final ConnectLink? link;
  final bool checking, loggingIn;
  final LoginPhase? phase;
  final AddError? error;

  /// Technical detail (e.g. "connection refused").
  final String? errorDetail;
  final ServerCheck? check;
  final int? retryAfter;
  final NamespaceConfig? result;

  /// «Отпечаток сертификата из ссылки закреплён».
  bool get linkPinned => link?.certSha256Hex != null;
  bool get busy => checking || loggingIn;
  NamespaceColor get effectiveColor =>
      color ?? defaultColorFor(namespace.isEmpty ? 'buffer' : namespace);

  /// `family @ clip.example.com:7443` summary for S04.
  String get summary => check == null
      ? namespace
      : '${check!.namespace} @ ${check!.address}';

  /// 1..2 for the StepIndicator.
  int get stepNumber => step == AddStep.password || step == AddStep.done ? 2 : 1;

  AddNamespaceState copyWith({
    AddStep? step,
    String? serverInput,
    String? namespace,
    String? label,
    NamespaceColor? color,
    String? deviceName,
    ConnectLink? link,
    bool clearLink = false,
    bool? checking,
    bool? loggingIn,
    LoginPhase? phase,
    bool clearPhase = false,
    AddError? error,
    String? errorDetail,
    bool clearError = false,
    ServerCheck? check,
    int? retryAfter,
    NamespaceConfig? result,
  }) =>
      AddNamespaceState(
        step: step ?? this.step,
        serverInput: serverInput ?? this.serverInput,
        namespace: namespace ?? this.namespace,
        label: label ?? this.label,
        color: color ?? this.color,
        deviceName: deviceName ?? this.deviceName,
        link: clearLink ? null : (link ?? this.link),
        checking: checking ?? this.checking,
        loggingIn: loggingIn ?? this.loggingIn,
        phase: clearPhase ? null : (phase ?? this.phase),
        error: clearError ? null : (error ?? this.error),
        errorDetail: clearError ? null : (errorDetail ?? this.errorDetail),
        check: check ?? this.check,
        retryAfter: clearError ? null : (retryAfter ?? this.retryAfter),
        result: result ?? this.result,
      );
}
