import '../auth/session.dart';
import '../gen/buffer/v1/keys.pb.dart';
import '../keys/key_state.dart';
import '../lan/lan_peers.dart';
import '../namespaces/namespace_config.dart';
import '../namespaces/namespace_repository.dart';
import '../sync/models.dart';

/// Contract v1.2 capabilities of the active session (what the UI may
/// offer). All false/0 on pre-v1.2 servers.
class SessionFeatures {
  const SessionFeatures({
    this.contractRevision = 0,
    this.maxPinned = 0,
    this.richContent = false,
    this.hideMetadata = false,
    this.signing = false,
    this.uploadResume = false,
    this.keyRotationDays = 0,
    this.signatureDowngrade = false,
  });

  /// Server `contract_revision` (2 = v1.2).
  final int contractRevision;

  /// `ServerLimits.max_pinned` (0 = pinning disabled).
  final int maxPinned;

  /// HTML/Markdown and sensitive clips are sent as such (every device
  /// ≥ 1.4.0, CONTRACT.md §13.5); otherwise they are downgraded.
  final bool richContent;

  /// Namespace option `hide_metadata`: clips are sent as opaque.
  final bool hideMetadata;

  /// Content from this device is signed (registered signing key).
  final bool signing;

  /// Interrupted uploads resume (`upload_resume_seconds > 0`).
  final bool uploadResume;

  /// Namespace option `key_rotation_days` (0 = off).
  final int keyRotationDays;

  /// The server reports a pre-v1.2 revision although it reported v1.2
  /// before (sticky per namespace): signature trailers may be stripped.
  /// Show a security warning (spec §15.4).
  final bool signatureDowngrade;

  bool get v12 => contractRevision >= 2;

  /// Signature states are shown (also after a suspicious downgrade).
  bool get showSignatures => v12 || signatureDowngrade;

  /// "Pin" may be offered.
  bool get pinning => v12 && maxPinned > 0;

  @override
  bool operator ==(Object other) =>
      other is SessionFeatures &&
      other.contractRevision == contractRevision &&
      other.maxPinned == maxPinned &&
      other.richContent == richContent &&
      other.hideMetadata == hideMetadata &&
      other.signing == signing &&
      other.uploadResume == uploadResume &&
      other.keyRotationDays == keyRotationDays &&
      other.signatureDowngrade == signatureDowngrade;

  @override
  int get hashCode => Object.hash(contractRevision, maxPinned, richContent,
      hideMetadata, signing, uploadResume, keyRotationDays, signatureDowngrade);

  @override
  String toString() => 'SessionFeatures(rev $contractRevision, '
      'pinned $maxPinned, rich $richContent, opaque $hideMetadata, '
      'signing $signing, resume $uploadResume, rotation $keyRotationDays, '
      'downgrade $signatureDowngrade)';
}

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
    this.features = const SessionFeatures(),
    this.lan = const LanStatus(),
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

  /// Contract v1.2 capabilities of the active session.
  final SessionFeatures features;

  /// Local network delivery (spec/lan.md): running, nearby devices.
  final LanStatus lan;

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
    SessionFeatures? features,
    LanStatus? lan,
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
        features: features ?? this.features,
        lan: lan ?? this.lan,
      );
}
