import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import '../api/errors.dart';
import '../auth/auth_manager.dart';
import '../crypto/device_proof.dart';
import '../crypto/envelope.dart';
import '../crypto/fingerprint.dart';
import '../crypto/primitives.dart';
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
  KeyState _state = const KeyState(KeyStatus.unknown);
  int _currentEpoch = 0;
  bool _rotationRequired = false;
  EpochInfo? epochInfo;
  List<DeviceView> _devices = const [];
  bool _rotating = false;

  String get _ns => auth.namespace;
  KeyState get state => _state;
  Stream<KeyState> get states => _states.stream;
  List<DeviceView> get devices => _devices;
  Stream<List<DeviceView>> get deviceChanges => _devicesCtl.stream;
  int get currentEpoch => _currentEpoch;
  bool get rotationRequired => _rotationRequired;
  Uint8List? keyFor(int epoch) => _keys[epoch];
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
    _currentEpoch = _keys.isEmpty ? 0 : _keys.keys.reduce(max);
    _emit();
  }

  Future<void> _storeKey(int epoch, Uint8List key) async {
    _keys[epoch] = key;
    await secrets.writeEpochKeys(_keys);
  }

  /// After a password login (README §3.4).
  Future<void> onLogin(LoginResponse r) async {
    await load();
    _currentEpoch = r.currentEpoch;
    _rotationRequired = r.rotationRequired;
    await _setDevices(r.devices);
    if (r.currentEpoch == 0) {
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
    if (me == null || pk == null) return false;
    if (e.recipientDeviceId != me.deviceId || _keys.containsKey(e.epoch)) {
      return false;
    }
    final ok = await verifyDeviceProof(
        proofKey: pk,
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

  /// Asks online members for the key; returns how many were online.
  Future<int> requestKey() async {
    final r = await auth.call(() => _client.requestKey(RequestKeyRequest()));
    return r.onlineDevices;
  }

  Future<DeviceView> _view(DeviceInfo d) async {
    final self = d.deviceId == auth.deviceId;
    final pk = auth.proofKey;
    final valid = self ||
        (pk != null &&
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
    );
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

  Future<void> _setDevices(List<DeviceInfo> infos) async {
    _publishDevices([
      for (final d in infos)
        if (!d.revoked) await _view(d)
    ]);
  }

  /// `ListDevices`: devices, epoch and rotation flag.
  Future<ListDevicesResponse> refreshDevices() async {
    final r = await auth.call(() => _client.listDevices(ListDevicesRequest()));
    _currentEpoch = r.currentEpoch;
    _rotationRequired = r.rotationRequired;
    epochInfo = r.hasCurrentEpochInfo() ? r.currentEpochInfo : null;
    await _setDevices(r.devices);
    _emit();
    return r;
  }

  /// Serves [d] with envelopes for every epoch we hold ≤ current. Returns
  /// the number of envelopes stored (0 if the proof fails).
  Future<int> serve(DeviceInfo d) async {
    final me = auth.identity;
    if (me == null || d.deviceId == me.deviceId || d.needsRelogin || d.revoked) {
      return 0;
    }
    final view = await _view(d);
    if (!view.proofValid || currentKey == null) return 0;
    final envs = <KeyEnvelope>[];
    for (final e in _keys.entries) {
      if (e.key > _currentEpoch || e.key <= 0) continue;
      envs.add(await _wrapFor(d, e.key, e.value));
    }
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

  /// `KeyRequested` event: jitter 0–2 s, then serve if we hold the key.
  Future<int> onKeyRequested(KeyRequested kr) async {
    if (currentKey == null) return 0;
    await _delay(_jitter(0, 2000));
    return serve(kr.device);
  }

  /// After `Welcome`: refresh devices and serve everyone lacking the key.
  Future<void> sweep() async {
    final r = await refreshDevices();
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
    _currentEpoch = max(_currentEpoch, w.currentEpoch);
    _rotationRequired = w.rotationRequired;
    _emit();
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
    _publishDevices([
      ..._devices.where((v) => v.info.deviceId != d.deviceId),
      await _view(d),
    ]);
  }

  void onDeviceUpdated(DeviceInfo d) {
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

  /// Revokes another device and rotates immediately.
  Future<void> revokeDevice(String deviceId) async {
    await auth.call(
        () => _client.revokeDevice(RevokeDeviceRequest(deviceId: deviceId)));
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
      final next = (list?.currentEpoch ?? _currentEpoch) + 1;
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
  }
}
