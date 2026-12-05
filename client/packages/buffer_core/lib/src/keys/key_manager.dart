import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import '../api/errors.dart';
import '../auth/auth_manager.dart';
import '../crypto/bytes.dart';
import '../crypto/device_proof.dart';
import '../crypto/envelope.dart';
import '../crypto/fingerprint.dart';
import '../crypto/primitives.dart';
import '../crypto/signing.dart';
import '../gen/buffer/v1/auth.pb.dart';
import '../gen/buffer/v1/common.pb.dart';
import '../gen/buffer/v1/errors.pbenum.dart';
import '../gen/buffer/v1/events.pb.dart';
import '../gen/buffer/v1/keys.pbgrpc.dart';
import '../storage/namespace_secrets.dart';
import 'key_state.dart';

export 'key_state.dart';

typedef Delay = Future<void> Function(Duration);

Future<void> _realDelay(Duration d) => Future<void>.delayed(d);

/// Key epochs, envelopes and key-holder duties (CONTRACT.md §5–§6).
class KeyManager {
  KeyManager({
    required this.auth,
    required KeyServiceClient client,
    required this.secrets,
    Random? random,
    Delay? delay,
  })  : _client = client,
        _rng = random ?? Random(),
        _delay = delay ?? _realDelay;

  final AuthManager auth;
  final NamespaceSecrets secrets;
  final KeyServiceClient _client;
  final Random _rng;
  final Delay _delay;

  final _keys = <int, Uint8List>{};
  final _states = StreamController<KeyState>.broadcast();
  final _devicesCtl = StreamController<List<DeviceView>>.broadcast();
  final _keyAddedCtl = StreamController<int>.broadcast();

  /// Epochs referenced by live files/clips (contract v1.1 §5). When set,
  /// [serve] sends the current epoch plus these older ones (if held);
  /// when null every held epoch ≤ current is sent.
  Set<int> Function()? liveEpochs;
  KeyState _state = const KeyState(KeyStatus.unknown);
  int _currentEpoch = 0;
  bool _rotationRequired = false;
  EpochInfo? epochInfo;
  List<DeviceView> _devices = const [];
  bool _rotating = false;

  /// Every `DeviceInfo` seen, including revoked devices (signature checks
  /// use the sender's current info, spec §15.4).
  final _known = <String, DeviceInfo>{};

  /// Devices of the list restored from the local cache whose proof
  /// verifies ([seedDevices]); see [offlineDeviceInfo].
  final _cachedProven = <String, DeviceInfo>{};
  int _minLiveEpoch = 0;
  bool _signingRegisterDone = false;
  Future<void>? _registering;
  Future<void>? _scheduledCheck;

  /// Upper bound of the random delay before a scheduled rotation
  /// (CONTRACT.md §13.6: 0–60 s).
  Duration scheduledRotationJitter = const Duration(seconds: 60);

  /// Oldest epoch still referenced by live content (contract v1.2); keys of
  /// older epochs are deleted and never served.
  int get minLiveEpoch => _minLiveEpoch;

  String get _ns => auth.namespace;
  KeyState get state => _state;
  Stream<KeyState> get states => _states.stream;
  List<DeviceView> get devices => _devices;
  Stream<List<DeviceView>> get deviceChanges => _devicesCtl.stream;
  int get currentEpoch => _currentEpoch;
  bool get rotationRequired => _rotationRequired;
  Uint8List? keyFor(int epoch) => _keys[epoch];

  /// Epoch of every newly stored key (envelope accepted, rotation), also
  /// for old epochs that do not change [state].
  Stream<int> get keyAdded => _keyAddedCtl.stream;
  Uint8List? get currentKey => _keys[_currentEpoch];
  bool get hasUnverifiedDevices => _devices.any((d) => d.unverified);

  void _emit() {
    final s = KeyState(
      _currentEpoch == 0
          ? (_state.status == KeyStatus.unknown
              ? KeyStatus.unknown
              : KeyStatus.noEpoch)
          : (currentKey != null ? KeyStatus.ready : KeyStatus.waiting),
      currentEpoch: _currentEpoch,
      rotationRequired: _rotationRequired,
    );
    if (s != _state) {
      _state = s;
      _states.add(s);
    }
  }

  void _forceStatus(KeyStatus st) {
    _state = KeyState(st,
        currentEpoch: _currentEpoch, rotationRequired: _rotationRequired);
    _states.add(_state);
  }

  /// Loads stored epoch keys.
  Future<void> load() async {
    _keys
      ..clear()
      ..addAll(await secrets.readEpochKeys());
    _currentEpoch = _highestHeld;
    // A value stored before it was bounded (a bogus server value) must not
    // block future envelopes.
    _minLiveEpoch = min(await secrets.readMinLiveEpoch(), _currentEpoch);
    _emit();
  }

  /// Applies a server-reported `min_live_epoch` (Login, ListDevices,
  /// Welcome, ListEpochs, `MinLiveEpochChanged`; CONTRACT.md §13.6). It
  /// never decreases; keys of epochs below it (never the current one) are
  /// deleted from secure storage.
  ///
  /// The value is bounded by the current epoch (callers apply the current
  /// epoch of the same response first): a bogus value above it would be
  /// persisted and make every future envelope be rejected.
  Future<void> onMinLiveEpoch(int serverValue) async {
    final epoch = min(serverValue, max(_currentEpoch, _highestHeld));
    if (epoch <= _minLiveEpoch) return;
    _minLiveEpoch = epoch;
    await secrets.writeMinLiveEpoch(epoch);
    final drop = [
      for (final e in _keys.keys)
        if (e < epoch && e < _currentEpoch) e
    ];
    if (drop.isEmpty) return;
    for (final e in drop) {
      _keys.remove(e);
    }
    await secrets.writeEpochKeys(_keys);
  }

  /// `KeyService.ListEpochs` (contract v1.2): every epoch ascending, the
  /// current one and `min_live_epoch` (applied here).
  Future<ListEpochsResponse> listEpochs() async {
    final r = await auth.call(() => _client.listEpochs(ListEpochsRequest()));
    _raiseEpoch(r.currentEpoch);
    for (final e in r.epochs) {
      if (e.epoch == _currentEpoch) epochInfo = e;
    }
    await onMinLiveEpoch(r.minLiveEpoch);
    _emit();
    return r;
  }

  int get _highestHeld => _keys.isEmpty ? 0 : _keys.keys.reduce(max);

  /// Applies a server-reported current epoch. Never goes back: the epoch
  /// only rises (a server must not make us encrypt with an older key, e.g.
  /// one a revoked device knows).
  void _raiseEpoch(int serverEpoch) {
    _currentEpoch = max(max(_currentEpoch, _highestHeld), serverEpoch);
  }

  /// Stores a key; an epoch never gets a different key once held.
  Future<void> _storeKey(int epoch, Uint8List key) async {
    final held = _keys[epoch];
    if (held != null) {
      if (constantTimeEquals(held, key)) return;
      throw StateError('refusing to replace the key of epoch $epoch');
    }
    _keys[epoch] = key;
    await secrets.writeEpochKeys(_keys);
    if (!_keyAddedCtl.isClosed) _keyAddedCtl.add(epoch);
  }

  /// After a password login (README §3.4).
  Future<void> onLogin(LoginResponse r) async {
    await load();
    _raiseEpoch(r.currentEpoch);
    _rotationRequired = r.rotationRequired;
    _signingRegisterDone = false;
    await onMinLiveEpoch(r.minLiveEpoch);
    await _setDevices(r.devices);
    if (_currentEpoch == 0) {
      _forceStatus(KeyStatus.noEpoch);
      await rotate(EpochReason.EPOCH_REASON_INITIAL);
      return;
    }
    await syncEnvelopes();
    if (currentKey == null) await requestKey();
    _emit();
  }

  /// Fetches my envelopes (startup / resync) and accepts the valid ones.
  Future<void> syncEnvelopes() async {
    final r = await auth.call(() => _client.getEnvelopes(GetEnvelopesRequest()));
    for (final e in r.envelopes) {
      if (_keys.containsKey(e.epoch)) continue;
      await acceptEnvelope(e);
    }
    _emit();
  }

  /// Verifies the sender proof, unwraps and stores. Returns true if a new
  /// key was stored.
  Future<bool> acceptEnvelope(KeyEnvelope e) async {
    final me = auth.identity;
    final pk = auth.proofKey;
    final account = auth.account;
    if (me == null || (account == null && pk == null)) return false;
    if (e.recipientDeviceId != me.deviceId ||
        _keys.containsKey(e.epoch) ||
        (e.epoch < _minLiveEpoch && e.epoch < _currentEpoch)) {
      // Below min_live_epoch nothing references the key any more (§13.6);
      // the current and newer epochs are always accepted.
      return false;
    }
    final ok = account != null
        ? await account.verifyDevice(_ns, e.senderDeviceId, e.senderPublicKey)
        : await verifyDeviceProof(
        proofKey: pk!,
        namespace: _ns,
        deviceId: e.senderDeviceId,
        publicKey: e.senderPublicKey,
        proof: e.senderDeviceProof);
    if (!ok) return false;
    try {
      final k = await unwrapEnvelope(
        namespace: _ns,
        epoch: e.epoch,
        senderDeviceId: e.senderDeviceId,
        senderPublicKey: e.senderPublicKey,
        recipientDeviceId: me.deviceId,
        recipientPrivateKey: me.privateKey,
        sealed: SealedEnvelope(
            hkdfSalt: Uint8List.fromList(e.hkdfSalt),
            nonce: Uint8List.fromList(e.nonce),
            ciphertext: Uint8List.fromList(e.ciphertext)),
      );
      await _storeKey(e.epoch, k);
      if (e.epoch > _currentEpoch) _currentEpoch = e.epoch;
      _emit();
      return true;
    } on Exception {
      return false;
    }
  }

  /// Asks online members for the key of [epoch] (0 = current; an older
  /// epoch for a live file/clip, spec §13.7); returns how many were online.
  Future<int> requestKey({int epoch = 0}) async {
    final r = await auth
        .call(() => _client.requestKey(RequestKeyRequest(epoch: epoch)));
    return r.onlineDevices;
  }

  Future<DeviceView> _view(DeviceInfo d) async {
    final self = d.deviceId == auth.deviceId;
    final pk = auth.proofKey;
    final account = auth.account;
    final valid = self ||
        (account != null
            ? await account.verifyDevice(_ns, d.deviceId, d.publicKey)
            : pk != null &&
            await verifyDeviceProof(
                proofKey: pk,
                namespace: _ns,
                deviceId: d.deviceId,
                publicKey: d.publicKey,
                proof: d.deviceProof));
    return DeviceView(
      info: d,
      isSelf: self,
      proofValid: valid,
      fingerprint: d.publicKey.length == 32
          ? await deviceFingerprint(d.publicKey)
          : '',
      signing: await _signingStatus(d, self),
    );
  }

  Future<DeviceSigningStatus> _signingStatus(DeviceInfo d, bool self) async {
    if (d.signingPublicKey.isEmpty) return DeviceSigningStatus.none;
    if (self) {
      final mine = auth.signingPublicKey;
      return mine != null && constantTimeEquals(mine, d.signingPublicKey)
          ? DeviceSigningStatus.verified
          : DeviceSigningStatus.invalid;
    }
    final account = auth.account;
    if (account != null) {
      return await account.verifyDevice(_ns, d.deviceId, d.publicKey,
              signingKey: d.signingPublicKey)
          ? DeviceSigningStatus.verified
          : DeviceSigningStatus.invalid;
    }
    final pk = auth.proofKey;
    if (pk == null || d.needsRelogin) return DeviceSigningStatus.unverifiable;
    return await verifySigningKeyProof(
            proofKey: pk,
            namespace: _ns,
            deviceId: d.deviceId,
            signingPublicKey: d.signingPublicKey,
            proof: d.signingKeyProof)
        ? DeviceSigningStatus.verified
        : DeviceSigningStatus.invalid;
  }

  void _remember(DeviceInfo d) {
    _known[d.deviceId] = d;
    if (d.deviceId == auth.deviceId) {
      final mine = auth.signingPublicKey;
      if (auth.supportsV12 &&
          mine != null &&
          constantTimeEquals(mine, d.signingPublicKey)) {
        auth.signingKeyRegistered = true;
      }
    }
  }

  /// The `DeviceInfo` of [deviceId] as last reported by the server in this
  /// session (also revoked devices); null when not seen from the server
  /// yet — e.g. only shown from the local cache ([seedDevices]), which is
  /// never trusted for authorization.
  DeviceInfo? serverDeviceInfo(String deviceId) => _known[deviceId];

  /// Whether the server's device list was received in this session.
  bool get hasServerDevices => _known.isNotEmpty;

  /// The cached `DeviceInfo` of [deviceId] — only while the server's list
  /// has not been received in this session (offline since start): a
  /// non-revoked device of the restored list whose device proof verifies
  /// with our `proof_key`. It may be days old (a device revoked meanwhile
  /// is still in it), so it is a fallback for nearby delivery without any
  /// network only; once the server answers its list is authoritative.
  DeviceInfo? offlineDeviceInfo(String deviceId) =>
      hasServerDevices ? null : _cachedProven[deviceId];

  /// The current `DeviceInfo` of [deviceId] (also revoked devices). Unknown
  /// or [refresh] → `ListDevices(include_revoked)`. Null if the server does
  /// not know it.
  Future<DeviceInfo?> deviceInfo(String deviceId, {bool refresh = false}) async {
    final have = _known[deviceId];
    if (have != null && !refresh) return have;
    try {
      final r = await auth.call(() =>
          _client.listDevices(ListDevicesRequest(includeRevoked: true)));
      for (final d in r.devices) {
        _remember(d);
      }
    } on BufferApiException {
      return have;
    }
    return _known[deviceId];
  }

  /// Devices seen with a verified signing key → time first seen (server
  /// time estimate; persisted, [NamespaceSecrets.readSigners]).
  Map<String, DateTime>? _signers;

  Future<Map<String, DateTime>> _loadSigners() async => _signers ??= {
        for (final e in (await secrets.readSigners()).entries)
          e.key: DateTime.fromMillisecondsSinceEpoch(e.value, isUtc: true)
      };

  /// Remembers [d] as a signer if its signing key proof verifies.
  Future<void> _noteSigner(DeviceInfo? d) async {
    if (d == null) return;
    final signers = await _loadSigners();
    if (signers.containsKey(d.deviceId)) return;
    if (await _signingStatus(d, d.deviceId == auth.deviceId) !=
        DeviceSigningStatus.verified) {
      return;
    }
    signers[d.deviceId] = auth.serverNow();
    await secrets.writeSigners({
      for (final e in signers.entries) e.key: e.value.millisecondsSinceEpoch
    });
  }

  /// Tolerated sender clock skew when deciding whether unsigned content
  /// predates a signer's key (see [verifyContent]).
  static const signerSkew = Duration(minutes: 5);

  /// Receiver-side signature status (spec §15.4) of content signed by
  /// [senderDeviceId] over [message]. A failing check is retried once with
  /// a fresh device list (the cached key/proof may be stale).
  ///
  /// Unsigned content ([signature] null) is [SignatureStatus.missing] (not
  /// trusted automatically) when the sender is a known signer — seen with a
  /// verified signing key now or earlier (remembered per namespace, so a
  /// server hiding the key does not help) — and the content's authenticated
  /// [createdAt] is not older than when the key was first seen (content
  /// sent before a device upgraded to 1.4 stays neutral `unverified`).
  /// Senders without a signing key (≤ 1.3) stay `unverified`.
  Future<SignatureStatus> verifyContent({
    required List<int>? signature,
    required List<int> message,
    required String senderDeviceId,
    DateTime? createdAt,
  }) async {
    if (signature == null) {
      final d = await deviceInfo(senderDeviceId);
      await _noteSigner(d);
      final since = (await _loadSigners())[senderDeviceId];
      final known = since != null &&
          (createdAt == null ||
              !createdAt.toUtc().isBefore(since.subtract(signerSkew)));
      return evaluateSignature(
          signature: null,
          message: message,
          sender: d,
          proofKey: auth.proofKey,
          namespace: _ns,
          knownSigner: known);
    }
    Future<SignatureStatus> eval(DeviceInfo? d) async {
      if (auth.account == null) {
        return evaluateSignature(signature: signature, message: message,
            sender: d, proofKey: auth.proofKey, namespace: _ns);
      }
      if (signature.length != signatureBytes) return SignatureStatus.invalid;
      if (d == null) return SignatureStatus.unverified;
      if (await _signingStatus(d, d.deviceId == auth.deviceId) !=
              DeviceSigningStatus.verified ||
          !await ed25519Verify(d.signingPublicKey, message, signature)) {
        return SignatureStatus.invalid;
      }
      return d.revoked ? SignatureStatus.revokedSender : SignatureStatus.verified;
    }
    final d = await deviceInfo(senderDeviceId);
    await _noteSigner(d);
    final first = await eval(d);
    if (first == SignatureStatus.verified ||
        signature.length != signatureBytes) {
      return first;
    }
    final fresh = await deviceInfo(senderDeviceId, refresh: true);
    await _noteSigner(fresh);
    return eval(fresh);
  }

  /// Registers this device's signing key with `RegisterSigningKey` when the
  /// server (v1.2) lists our device without it — a session restored from
  /// a pre-v1.2 client never sent it at login (CONTRACT.md §13.3). At most
  /// once per session; the device list must be known.
  Future<void> ensureSigningKeyRegistered() {
    final running = _registering;
    if (running != null) return running;
    return _registering = _register().whenComplete(() => _registering = null);
  }

  Future<void> _register() async {
    if (!auth.supportsV12 || _signingRegisterDone) return;
    final me = auth.deviceId;
    final self = me == null ? null : _known[me];
    if (self == null) return;
    final mine = auth.signingPublicKey;
    if (mine != null && constantTimeEquals(mine, self.signingPublicKey)) {
      auth.signingKeyRegistered = true;
      _signingRegisterDone = true;
      return;
    }
    final m = await auth.signingKeyMaterial();
    if (m == null) return;
    try {
      final r = await auth.call(() => _client.registerSigningKey(
          RegisterSigningKeyRequest(
              signingPublicKey: m.$1, signingKeyProof: m.$2)));
      _signingRegisterDone = true;
      auth.signingKeyRegistered = true;
      onDeviceUpdated(r.device);
    } on BufferApiException catch (e) {
      // Transient: retried after the next Welcome; otherwise give up for
      // this session (content stays unsigned = "unverified").
      if (!e.isTransient && !e.isTokenRetryable) _signingRegisterDone = true;
    }
  }

  static int _order(DeviceView v) => v.isSelf ? 0 : (v.info.online ? 1 : 2);

  void _publishDevices(List<DeviceView> list) {
    list.sort((x, y) {
      final o = _order(x).compareTo(_order(y));
      return o != 0
          ? o
          : x.info.displayName.toLowerCase().compareTo(y.info.displayName.toLowerCase());
    });
    _devices = List.unmodifiable(list);
    _devicesCtl.add(_devices);
  }

  /// Shows the device list (and current epoch info) restored from the local
  /// cache until the server's list arrives. Ignored once devices are known.
  /// Presence is unknown offline: other devices are shown offline. Proofs
  /// are re-verified; nothing is remembered for signature checks (those
  /// use the server's list).
  Future<void> seedDevices(List<DeviceInfo> infos, {EpochInfo? epoch}) async {
    if (epoch != null && epochInfo == null && epoch.epoch == _currentEpoch) {
      epochInfo = epoch;
    }
    if (_devices.isNotEmpty || infos.isEmpty) return;
    final views = <DeviceView>[];
    for (final d in infos) {
      if (d.revoked) continue;
      final i = d.deviceId == auth.deviceId || !d.online
          ? d
          : (d.deepCopy()..online = false);
      final v = await _view(i);
      if (v.proofValid) _cachedProven[d.deviceId] = d;
      views.add(v);
    }
    if (_devices.isNotEmpty || _devicesCtl.isClosed) return;
    _publishDevices(views);
  }

  /// [infos]: the full list of non-revoked devices (Login, ListDevices).
  Future<void> _setDevices(List<DeviceInfo> infos) async {
    final listed = {for (final d in infos) d.deviceId};
    // A known device missing from the list was revoked (e.g. while our
    // event stream was down): its signatures must not show as trusted.
    for (final e in _known.entries.toList()) {
      if (!listed.contains(e.key) && !e.value.revoked) {
        _known[e.key] = e.value.deepCopy()..revoked = true;
      }
    }
    for (final d in infos) {
      _remember(d);
      await _noteSigner(d);
    }
    _publishDevices([
      for (final d in infos)
        if (!d.revoked) await _view(d)
    ]);
  }

  /// `ListDevices`: devices, epoch, rotation flag and (v1.2)
  /// `min_live_epoch`.
  Future<ListDevicesResponse> refreshDevices() async {
    final r = await auth.call(() => _client.listDevices(ListDevicesRequest()));
    _raiseEpoch(r.currentEpoch);
    _rotationRequired = r.rotationRequired;
    epochInfo = r.hasCurrentEpochInfo() ? r.currentEpochInfo : null;
    await onMinLiveEpoch(r.minLiveEpoch);
    await _setDevices(r.devices);
    _emit();
    return r;
  }

  /// Serves [d] with envelopes for the current epoch plus older epochs
  /// still in use ([liveEpochs], contract v1.1 §5) and [extra] epochs, as
  /// far as we hold them. Returns the number of envelopes stored (0 if the
  /// proof fails).
  Future<int> serve(DeviceInfo d, {Set<int> extra = const {}}) async {
    final me = auth.identity;
    if (me == null || d.deviceId == me.deviceId || d.needsRelogin || d.revoked) {
      return 0;
    }
    final live = liveEpochs?.call();
    final wanted = {
      _currentEpoch,
      ...extra,
      if (live != null) ...live else ..._keys.keys,
    };
    final epochs = [
      for (final e in wanted)
        if (e > 0 &&
            e <= _currentEpoch &&
            (e >= _minLiveEpoch || e == _currentEpoch) &&
            _keys.containsKey(e))
          e
    ]..sort();
    if (epochs.isEmpty) return 0;
    final view = await _view(d);
    if (!view.proofValid) return 0;
    final envs = <KeyEnvelope>[
      for (final e in epochs) await _wrapFor(d, e, _keys[e]!),
    ];
    if (envs.isEmpty) return 0;
    final r = await auth.call(
        () => _client.submitEnvelopes(SubmitEnvelopesRequest(envelopes: envs)));
    return r.stored;
  }

  Future<KeyEnvelope> _wrapFor(DeviceInfo d, int epoch, Uint8List key) async {
    final me = auth.identity!;
    final s = await wrapEnvelope(
      namespace: _ns,
      epoch: epoch,
      senderDeviceId: me.deviceId,
      senderPrivateKey: me.privateKey,
      recipientDeviceId: d.deviceId,
      recipientPublicKey: d.publicKey,
      namespaceKey: key,
    );
    return KeyEnvelope(
      epoch: epoch,
      senderDeviceId: me.deviceId,
      recipientDeviceId: d.deviceId,
      hkdfSalt: s.hkdfSalt,
      nonce: s.nonce,
      ciphertext: s.ciphertext,
    );
  }

  Duration _jitter(int minMs, int maxMs) =>
      Duration(milliseconds: minMs + _rng.nextInt(maxMs - minMs + 1));

  /// `KeyRequested` event: jitter 0–2 s, then serve if we hold the key
  /// (the current one, or the older requested epoch, spec §13.7).
  Future<int> onKeyRequested(KeyRequested kr) async {
    final e = kr.epoch;
    final old = e != 0 && e < _currentEpoch;
    if (old ? !_keys.containsKey(e) : (currentKey == null || e > _currentEpoch)) {
      return 0;
    }
    await _delay(_jitter(0, 2000));
    return serve(kr.device, extra: {if (old) e});
  }

  /// After `Welcome`: refresh devices and serve everyone lacking the key.
  Future<void> sweep() async {
    final r = await refreshDevices();
    try {
      await ensureSigningKeyRegistered();
    } on Object {
      // Best effort (retried after the next Welcome).
    }
    if (currentKey == null) return;
    for (final d in r.devices) {
      if (d.keyEpoch < _currentEpoch) {
        try {
          await serve(d);
        } on BufferApiException {
          // Best effort; the next sweep/KeyRequested retries.
        }
      }
    }
  }

  Future<void> onWelcome(Welcome w) async {
    _raiseEpoch(w.currentEpoch);
    _rotationRequired = w.rotationRequired;
    await onMinLiveEpoch(w.minLiveEpoch);
    _emit();
    if (auth.account != null && _currentEpoch == 0) {
      await rotate(EpochReason.EPOCH_REASON_INITIAL);
    }
    if (w.rotationRequired && currentKey != null) {
      await _delayedRotation(EpochReason.EPOCH_REASON_MANUAL);
    }
  }

  Future<void> onEpochRotated(EpochInfo e) async {
    if (e.epoch > _currentEpoch) _currentEpoch = e.epoch;
    epochInfo = e;
    _rotationRequired = false;
    _emit();
  }

  Future<void> onDeviceJoined(DeviceInfo d) async {
    _remember(d);
    _publishDevices([
      ..._devices.where((v) => v.info.deviceId != d.deviceId),
      await _view(d),
    ]);
  }

  void onDeviceUpdated(DeviceInfo d) {
    _remember(d);
    final list = [..._devices];
    final i = list.indexWhere((v) => v.info.deviceId == d.deviceId);
    if (i < 0) {
      unawaited(onDeviceJoined(d));
      return;
    }
    unawaited(_view(d).then((v) {
      final l = [..._devices]..removeWhere((x) => x.info.deviceId == d.deviceId);
      _publishDevices(l..add(v));
    }));
    list[i] = list[i].withInfo(d);
    _publishDevices(list);
  }

  void onPresenceChanged(PresenceChanged p) {
    final list = [
      for (final v in _devices)
        v.info.deviceId == p.deviceId
            ? v.withInfo(v.info.deepCopy()
              ..online = p.online
              ..lastSeenAt = p.hasLastSeenAt() ? p.lastSeenAt : v.info.lastSeenAt)
            : v
    ];
    _publishDevices(list);
  }

  /// `DeviceRevoked`: wipe if it is us; otherwise rotate after 2–10 s if
  /// still required (the revoker rotates immediately in [revokeDevice]).
  Future<void> onDeviceRevoked(DeviceRevoked e) async {
    if (e.deviceId == auth.deviceId) {
      _keys.clear();
      await auth.markRevoked();
      _forceStatus(KeyStatus.unknown);
      return;
    }
    final k = _known[e.deviceId];
    if (k != null) _known[e.deviceId] = k.deepCopy()..revoked = true;
    _publishDevices(
        _devices.where((v) => v.info.deviceId != e.deviceId).toList());
    if (e.rotationRequired) _rotationRequired = true;
    if (e.revokedByDeviceId == auth.deviceId) return;
    if (e.rotationRequired && currentKey != null) {
      await _delayedRotation(EpochReason.EPOCH_REASON_DEVICE_REVOKED);
    }
  }

  Future<void> _delayedRotation(EpochReason reason) async {
    await _delay(_jitter(2000, 10000));
    final r = await refreshDevices();
    if (r.rotationRequired && currentKey != null) await rotate(reason);
  }

  /// The current epoch is older than `key_rotation_days` (spec §16: by the
  /// estimated server time).
  bool get scheduledRotationDue {
    final days = auth.options.keyRotationDays;
    final info = epochInfo;
    if (!auth.supportsV12 ||
        days == 0 ||
        currentKey == null ||
        info == null ||
        info.epoch != _currentEpoch ||
        !info.hasCreatedAt()) {
      return false;
    }
    final due = info.createdAt.toDateTime().add(Duration(days: days));
    return !auth.serverNow().isBefore(due);
  }

  /// Scheduled rotation (CONTRACT.md §13.6): if [scheduledRotationDue],
  /// waits a random 0–60 s, re-checks with a fresh `ListDevices`, then
  /// `CreateEpoch(current+1, SCHEDULED)`. A lost CAS race (another device
  /// rotated first) is not an error. Called after every Welcome, on
  /// `NamespaceSettingsChanged` and hourly while online; concurrent calls
  /// share one check.
  Future<void> checkScheduledRotation() {
    final running = _scheduledCheck;
    if (running != null) return running;
    if (!scheduledRotationDue) return Future.value();
    return _scheduledCheck = _scheduledRotation()
        .whenComplete(() => _scheduledCheck = null);
  }

  Future<void> _scheduledRotation() async {
    await _delay(Duration(
        milliseconds: _rng.nextInt(scheduledRotationJitter.inMilliseconds + 1)));
    final before = _currentEpoch;
    await refreshDevices();
    if (_currentEpoch != before || !scheduledRotationDue) return;
    await rotate(EpochReason.EPOCH_REASON_SCHEDULED);
  }

  /// Revokes another device and rotates immediately.
  Future<void> revokeDevice(String deviceId) async {
    try {
      await auth.call(() => _client.revokeDevice(
          RevokeDeviceRequest(deviceId: deviceId), options: interactiveCallOptions));
    } on BufferApiException catch (e) {
      if (!e.has(ErrorReason.ERROR_REASON_DEVICE_NOT_FOUND)) rethrow;
    }
    final k = _known[deviceId];
    if (k != null) _known[deviceId] = k.deepCopy()..revoked = true;
    _publishDevices(
        _devices.where((v) => v.info.deviceId != deviceId).toList());
    _rotationRequired = true;
    await rotate(EpochReason.EPOCH_REASON_DEVICE_REVOKED);
  }

  Future<void> renameDevice(String deviceId, String name) async {
    final r = await auth.call(() => _client.renameDevice(
        RenameDeviceRequest(deviceId: deviceId, displayName: name)));
    onDeviceUpdated(r.device);
  }

  /// New random K_ns for `current+1` with envelopes for every verifiable
  /// device (CONTRACT.md §6). A lost CAS race is not an error.
  Future<void> rotate(EpochReason reason) async {
    if (_rotating) return;
    _rotating = true;
    try {
      final list = reason == EpochReason.EPOCH_REASON_INITIAL
          ? null
          : await refreshDevices();
      // Never an epoch we already hold a key for, whatever the server says.
      final next = max(
              max(list?.currentEpoch ?? 0, _currentEpoch), _highestHeld) +
          1;
      final key = randomBytes(32);
      final envs = <KeyEnvelope>[];
      for (final d in list?.devices ?? const <DeviceInfo>[]) {
        if (d.deviceId == auth.deviceId || d.needsRelogin || d.revoked) continue;
        if (!(await _view(d)).proofValid) continue;
        envs.add(await _wrapFor(d, next, key));
      }
      try {
        final r = await auth.call(() => _client.createEpoch(
            CreateEpochRequest(epoch: next, reason: reason, envelopes: envs)));
        await _storeKey(next, key);
        _currentEpoch = next;
        epochInfo = r.epoch;
        _rotationRequired = false;
        _emit();
      } on BufferApiException catch (e) {
        if (!e.has(ErrorReason.ERROR_REASON_EPOCH_ALREADY_EXISTS) &&
            !e.has(ErrorReason.ERROR_REASON_EPOCH_NOT_NEXT)) {
          rethrow;
        }
        _currentEpoch = max(_currentEpoch, e.currentEpoch ?? next);
        await syncEnvelopes();
        if (currentKey == null) await requestKey();
        _emit();
      }
    } finally {
      _rotating = false;
    }
  }

  Future<void> dispose() async {
    await _states.close();
    await _devicesCtl.close();
    await _keyAddedCtl.close();
  }
}
