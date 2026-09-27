import '../auth/session.dart';
import '../gen/buffer/v1/keys.pb.dart';
import '../keys/key_state.dart';
import '../namespaces/namespace_config.dart';
import '../namespaces/namespace_repository.dart';
import '../sync/models.dart';

/// Everything the UI renders, as one immutable snapshot.
class ClientState {
  const ClientState({
    this.namespaces = const NamespaceListState([], null),
    this.needsLogin = const {},
    this.session = const SessionState(SessionStatus.signedOut),
    this.connection = ConnectionStatus.idle,
    this.keys = const KeyState(KeyStatus.unknown),
    this.history = const [],
    this.devices = const [],
    this.epoch,
    this.certificateChanged = false,
    this.queued = false,
    this.initialized = false,
  });

  final NamespaceListState namespaces;

  /// Ids of namespaces without a usable session (S06 "Требуется вход").
  final Set<String> needsLogin;
  final SessionState session;
  final ConnectionStatus connection;
  final KeyState keys;
  final List<HistoryItem> history;
  final List<DeviceView> devices;
  final EpochInfo? epoch;
  final bool certificateChanged;
  final bool queued;
  final bool initialized;

  NamespaceConfig? get active => namespaces.active;
  HistoryItem? get current => history.isEmpty ? null : history.first;
  bool get hasNamespaces => namespaces.namespaces.isNotEmpty;
  bool get waitingForKey =>
      session.status == SessionStatus.active &&
      (keys.status == KeyStatus.waiting || keys.status == KeyStatus.noEpoch);
  bool get hasUnverifiedDevices => devices.any((d) => d.unverified);

  ClientState copyWith({
    NamespaceListState? namespaces,
    Set<String>? needsLogin,
    SessionState? session,
    ConnectionStatus? connection,
    KeyState? keys,
    List<HistoryItem>? history,
    List<DeviceView>? devices,
    EpochInfo? epoch,
    bool clearEpoch = false,
    bool? certificateChanged,
    bool? queued,
    bool? initialized,
  }) =>
      ClientState(
        namespaces: namespaces ?? this.namespaces,
        needsLogin: needsLogin ?? this.needsLogin,
        session: session ?? this.session,
        connection: connection ?? this.connection,
        keys: keys ?? this.keys,
        history: history ?? this.history,
        devices: devices ?? this.devices,
        epoch: clearEpoch ? null : (epoch ?? this.epoch),
        certificateChanged: certificateChanged ?? this.certificateChanged,
        queued: queued ?? this.queued,
        initialized: initialized ?? this.initialized,
      );
}
