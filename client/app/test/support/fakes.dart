import 'dart:async';
import 'dart:typed_data';

import 'package:buffer_app/platform/platform_services.dart';
import 'package:buffer_app/state/providers.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'sample_data.dart';

export 'sample_data.dart';
export 'sample_images.dart';

/// In-memory [BufferClient] for widget tests and goldens.
///
/// * [emit] / [update] drive [ClientState];
/// * every action is recorded in [calls] (e.g. `push`, `switchTo:ns-work`);
/// * `failures['push'] = SomeException()` makes the next `push` throw;
/// * [delay] slows every action (to observe loading states).
class FakeBufferClient implements BufferClient {
  FakeBufferClient([ClientState? initial, this.device = sampleDevice, FakeBufferFiles? files])
      : _state = initial ?? Samples.text(),
        files = files ?? FakeBufferFiles(clock: () => sampleNow);

  @override
  final DeviceDescriptor device;

  /// Set by `DownloadedFilesNotifier` (LAN serving of downloaded copies).
  @override
  LocalCopyResolver? resolveLocalCopy;

  ClientState _state;
  final _statesCtl = StreamController<ClientState>.broadcast();
  final _eventsCtl = StreamController<SyncEvent>.broadcast();

  final calls = <String>[];
  final failures = <String, Object>{};
  Duration delay = Duration.zero;

  PushResult pushResult = PushResult.sent;
  ClipPayload? pullPayload;

  /// Result of [pushClip] (default: [pushResult], no downgrade).
  PushOutcome? pushOutcome;

  /// Payloads of [pushClip] with their sensitive TTL and auto flag.
  final pushedClips = <(ClipPayload, Duration?, bool)>[];

  /// Result of [checkServer] without a pin: self-signed → S03.
  bool serverNeedsTrust = true;

  /// The server's certificate is CA-valid for its DNS name (e.g. Let's
  /// Encrypt): no TOFU, nothing pinned, and a link `#fp` other than
  /// [sampleCertHex] (a stale pin) migrates to CA mode like the real client.
  bool serverCaValid = false;

  @override
  ClientState get state => _state;
  @override
  Stream<ClientState> get states => _statesCtl.stream;
  @override
  Stream<SyncEvent> get events => _eventsCtl.stream;
  @override
  NamespaceSession? get session => null;

  /// Files feed (drive with `addRemote`, `emit`, `failNext`…).
  @override
  final FakeBufferFiles files;

  void emit(ClientState s) {
    _state = s;
    _statesCtl.add(s);
  }

  void update(ClientState Function(ClientState) f) => emit(f(_state));
  void emitEvent(SyncEvent e) => _eventsCtl.add(e);

  Future<T> _act<T>(String name, FutureOr<T> Function() f) async {
    calls.add(name);
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    final key = name.split(':').first;
    final err = failures.remove(key);
    if (err != null) throw err;
    return f();
  }

  NamespaceListState get _ns => _state.namespaces;

  @override
  Future<void> init() => _act('init', () => update((s) => s.copyWith(initialized: true)));

  @override
  Future<ServerCheck> checkServer(ServerAddress address, String namespace,
          {String? pinSha256Hex, bool fromLink = true}) =>
      _act('checkServer:$address/$namespace', () {
        if (serverCaValid &&
            (pinSha256Hex == null ||
                pinSha256Hex.toLowerCase() != sampleCertHex)) {
          return _caCheck(address, namespace);
        }
        return ServerCheck(
            address: address,
            namespace: namespace,
            certSha256Hex: pinSha256Hex ?? sampleCertHex,
            needsTrust: pinSha256Hex == null && serverNeedsTrust,
            pinnedFromLink: pinSha256Hex != null && fromLink);
      });

  static ServerCheck _caCheck(ServerAddress address, String namespace) =>
      ServerCheck(
          address: address,
          namespace: namespace,
          certSha256Hex: sampleCertHex,
          needsTrust: false,
          pinnedFromLink: false,
          pin: false);

  @override
  Future<ServerCheck> trustServer(ServerCheck c) => _act(
      'trustServer',
      () => ServerCheck(
          address: c.address,
          namespace: c.namespace,
          certSha256Hex: c.certSha256Hex,
          needsTrust: false,
          pinnedFromLink: false));

  @override
  Future<ServerCheck> checkLink(ConnectLink link) => _act(
      'checkLink:${link.namespace}',
      () => serverCaValid &&
              link.certSha256Hex?.toLowerCase() != sampleCertHex
          ? _caCheck(link.address, link.namespace)
          : ServerCheck(
          address: link.address,
          namespace: link.namespace,
          certSha256Hex: link.certSha256Hex ?? sampleCertHex,
          needsTrust: false,
          pinnedFromLink: true));

  @override
  Future<NamespaceConfig> addNamespace({
    required ServerCheck check,
    required String password,
    String? label,
    NamespaceColor? color,
    String? deviceName,
    void Function(LoginPhase)? onPhase,
  }) =>
      _act('addNamespace:${check.namespace}', () {
        for (final p in LoginPhase.values) {
          onPhase?.call(p);
        }
        final cfg = NamespaceConfig(
            id: 'ns-${check.namespace}',
            address: check.address,
            name: check.namespace,
            label: label ?? check.namespace,
            color: color ?? defaultColorFor(check.namespace),
            pinnedCertSha256: check.pinSha256Hex,
            deviceName: deviceName);
        emit(Samples.home(history: const []).copyWith(
            namespaces: NamespaceListState([..._ns.namespaces, cfg], cfg.id)));
        return cfg;
      });

  @override
  Future<void> switchTo(String id) => _act('switchTo:$id',
      () => update((s) => s.copyWith(namespaces: NamespaceListState(_ns.namespaces, id))));

  @override
  Future<void> updateNamespace(NamespaceConfig c) => _act(
      'updateNamespace:${c.id}',
      () => update((s) => s.copyWith(
          namespaces: NamespaceListState(
              [for (final n in _ns.namespaces) n.id == c.id ? c : n], _ns.activeId))));

  @override
  Future<void> relogin(String password,
          {void Function(LoginPhase)? onPhase,
          bool acceptParamsChange = false}) =>
      _act(acceptParamsChange ? 'relogin:accept' : 'relogin', () {
        for (final p in LoginPhase.values) {
          onPhase?.call(p);
        }
        update((s) => s.copyWith(
            session: const SessionState(SessionStatus.active),
            needsLogin: {...s.needsLogin}..remove(_ns.activeId)));
      });

  @override
  Future<void> logout() => _act(
      'logout',
      () => update((s) => s.copyWith(
          session: const SessionState(
              SessionStatus.needsPassword, SessionEndReason.loggedOut),
          needsLogin: {...s.needsLogin, ?_ns.activeId})));

  @override
  Future<void> removeNamespace(String id) => _act('removeNamespace:$id', () {
        final rest = [for (final n in _ns.namespaces) if (n.id != id) n];
        update((s) => s.copyWith(
            namespaces: NamespaceListState(
                rest, rest.isEmpty ? null : rest.first.id)));
      });

  @override
  Future<PushResult> push(ClipPayload p, {bool auto = false}) =>
      _act('push', () => pushResult);

  @override
  Future<PushOutcome> pushClip(ClipPayload p,
          {bool auto = false, Duration? sensitiveTtl}) =>
      _act('pushClip', () {
        pushedClips.add((p, sensitiveTtl, auto));
        return pushOutcome ?? PushOutcome(pushResult);
      });

  /// Pins like the server: updates `ClipInfo.pinned` of the history item.
  @override
  Future<HistoryItem?> pinClip(String id, bool pinned) =>
      _act('pinClip:$id:$pinned', () {
        HistoryItem? out;
        update((s) => s.copyWith(history: [
              for (final h in s.history)
                if (h.id == id)
                  out = h.copyWith(
                      info: h.info.deepCopy()
                        ..pinned = pinned
                        ..pinnedAt = Timestamp.fromDateTime(sampleNow.toUtc()))
                else
                  h
            ]));
        return out;
      });

  @override
  Future<ClipPayload> pull([String? clipId]) => _act('pull${clipId == null ? '' : ':$clipId'}', () {
        if (pullPayload != null) return pullPayload!;
        final item = clipId == null
            ? _state.current
            : _state.history.where((h) => h.id == clipId).firstOrNull;
        return item?.payload ?? ClipPayload.text('');
      });

  /// The clip [pullItem] reports as fetched (null: the current item / the
  /// item [clipId], with [pullPayload] if set).
  HistoryItem? pulledItem;

  @override
  Future<HistoryItem> pullItem([String? clipId]) =>
      _act('pull${clipId == null ? '' : ':$clipId'}', () {
        if (pulledItem != null) return pulledItem!;
        final item = clipId == null
            ? _state.current
            : _state.history.where((h) => h.id == clipId).firstOrNull;
        final base = item ??
            HistoryItem(
                info: ClipInfo(header: ClipHeader(clipId: 'pulled')),
                status: ClipItemStatus.ready);
        return base.copyWith(
            payload: pullPayload ?? item?.payload ?? ClipPayload.text(''));
      });

  /// Local network delivery (null = unsupported: the setting is hidden).
  @override
  LanOptions? lanOptions;
  bool _localDelivery = true;
  @override
  bool get localDeliveryEnabled => _localDelivery;
  @override
  void setLocalDelivery(bool enabled) {
    _localDelivery = enabled;
    calls.add('setLocalDelivery:$enabled');
  }

  /// Bluetooth delivery (null = unsupported: the setting is hidden).
  @override
  BleRadio? bleRadio;
  @override
  BtOptions btOptions = const BtOptions();
  bool _bluetoothDelivery = true;
  @override
  bool get bluetoothDeliveryEnabled => _bluetoothDelivery;
  @override
  void setBluetoothDelivery(bool enabled) {
    _bluetoothDelivery = enabled;
    calls.add('setBluetoothDelivery:$enabled');
  }

  @override
  void onAppPaused() => calls.add('onAppPaused');
  @override
  void onAppResumed() => calls.add('onAppResumed');
  @override
  Future<void> flushCache() async => calls.add('flushCache');
  @override
  void onNetworkChanged(bool available) =>
      calls.add('onNetworkChanged:$available');

  /// Bytes passed to [rememberContent] (loop protection), in order.
  final remembered = <Uint8List>[];

  @override
  Future<void> rememberContent(Uint8List bytes) async => remembered.add(bytes);

  @override
  Future<void> deleteClip(String id) => _act('deleteClip:$id',
      () => update((s) => s.copyWith(history: [for (final h in s.history) if (h.id != id) h])));

  @override
  Future<void> makeCurrent(String id) => _act('makeCurrent:$id', () => update((s) {
        final item = s.history.firstWhere((h) => h.id == id);
        return s.copyWith(history: [item, for (final h in s.history) if (h.id != id) h]);
      }));

  @override
  Future<void> retryUpload(String id) => _act('retryUpload:$id', () {});

  @override
  Future<void> revokeDevice(String id) => _act('revokeDevice:$id',
      () => update((s) => s.copyWith(devices: [for (final d in s.devices) if (d.info.deviceId != id) d])));

  @override
  Future<void> renameDevice(String id, String name) => _act(
      'renameDevice:$id',
      () => update((s) => s.copyWith(devices: [
            for (final d in s.devices)
              d.info.deviceId == id
                  ? d.withInfo(d.info.deepCopy()..displayName = name)
                  : d
          ])));

  @override
  Future<void> rotateKey() => _act('rotateKey', () => update((s) {
        final e = (s.epoch?.epoch ?? 0) + 1;
        return s.copyWith(
            epoch: EpochInfo(epoch: e), keys: KeyState(KeyStatus.ready, currentEpoch: e));
      }));

  @override
  Future<int> requestKey() => _act('requestKey', () => 1);

  @override
  Future<void> dispose() async {
    await _statesCtl.close();
    await _eventsCtl.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Provider overrides wiring a [FakeBufferClient] and deterministic
/// platform / clock / settings for tests and goldens.
List<Override> fakeOverrides({
  FakeBufferClient? client,
  ClientState? state,
  PlatformServices? platform,
  AppSettings settings = const AppSettings(),
  String? fingerprint = sampleFingerprint,
  DateTime? now,
  FileSystemService? fileSystem,
  ShareIntentService? shareIntents,
  bool desktop = true,
  DeviceAuthService? deviceAuth,
  UrlOpener? urlOpener,
  DateTime Function()? clock,
}) {
  final c = client ?? FakeBufferClient(state);
  final clip = MemoryClipboard()
    ..content = ClipPayload.text('https://github.com/acme/buffer/pull/42/files');
  final p = platform ??
      PlatformServices(
        clipboard: clip,
        watcher: NoopClipboardWatcher(),
        hotkeys: NoopHotkeys(),
        tray: NoopTray(),
        window: NoopWindow(),
        notifications: NoopNotifications(),
        autostart: NoopAutostart(),
        files: NoopFileSaver(),
        isDesktop: desktop,
        isMac: desktop,
        fileSystem: fileSystem,
        shareIntents: shareIntents,
      );
  final t = now ?? sampleNow;
  return [
    bufferClientProvider.overrideWithValue(c),
    platformServicesProvider.overrideWithValue(p),
    kvStoreProvider.overrideWithValue(InMemoryKvStore()),
    clockProvider.overrideWithValue(clock ?? () => t),
    initialSettingsProvider.overrideWithValue(settings),
    selfFingerprintProvider.overrideWith((ref) => fingerprint),
    deviceAuthProvider.overrideWithValue(deviceAuth ?? FakeDeviceAuth()),
    urlOpenerProvider.overrideWithValue(urlOpener ?? RecordingUrlOpener()),
  ];
}
