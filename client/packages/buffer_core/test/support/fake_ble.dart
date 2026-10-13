import 'dart:async';
import 'dart:typed_data';

import 'package:buffer_core/src/bt/ble_radio.dart';

/// In-memory BLE "air" connecting [FakeBleRadio]s: advertisements are
/// seen by scanning radios every [advInterval]; connections become pairs
/// of [FakeBleLink]s with the MTU both ends support. Real BLE cannot be
/// exercised in unit tests (no radio, no second device).
class FakeBleNetwork {
  FakeBleNetwork({this.advInterval = const Duration(milliseconds: 30)});

  final Duration advInterval;
  final radios = <String, FakeBleRadio>{};

  /// Every link created (tests inspect / kill them).
  final links = <FakeBleLink>[];

  FakeBleRadio radio(
    String address, {
    bool canAdvertise = true,
    BleRadioState state = BleRadioState.ready,
    int mtu = 185,
  }) => radios[address] = FakeBleRadio._(
    this,
    address,
    canAdvertise: canAdvertise,
    state: state,
    mtu: mtu,
  );

  /// Drops every open link (radio interference, out of range).
  Future<void> dropAll() async {
    for (final l in links.toList()) {
      await l.close();
    }
  }
}

class FakeBleRadio implements BleRadio {
  FakeBleRadio._(
    this.network,
    this.address, {
    required bool canAdvertise,
    required BleRadioState state,
    required this.mtu,
  }) : _canAdvertise = canAdvertise,
       _state = state;

  final FakeBleNetwork network;
  final String address;

  /// ATT MTU this radio supports (packets = min of both ends − 3).
  int mtu;
  final bool _canAdvertise;
  BleRadioState _state;

  /// Answer of [authorize] (the user's choice in the permission dialog).
  bool grantPermission = true;
  int authorizeCalls = 0;

  /// The next n connect attempts fail (flaky radio).
  int failConnects = 0;
  int connectAttempts = 0;

  /// Not visible / not reachable to the others.
  bool outOfRange = false;

  /// Packets after which new links of this radio (as central) drop
  /// (disconnect mid-transfer); null = never.
  int? dropLinksAfterPackets;

  Uint8List? advertising;
  bool scanning = false;
  Timer? _scanTimer;

  final _stateCtl = StreamController<BleRadioState>.broadcast();
  final _incomingCtl = StreamController<BleLink>.broadcast();
  final _sightingsCtl = StreamController<BleSighting>.broadcast();

  void setState(BleRadioState s) {
    _state = s;
    if (s != BleRadioState.ready) {
      advertising = null;
      _stopScanTimer();
      for (final l in network.links.where(
        (l) => l.owner == this || l.other?.owner == this,
      )) {
        unawaited(l.close());
      }
    }
    _stateCtl.add(s);
  }

  @override
  bool get canAdvertise => _canAdvertise;

  @override
  BleRadioState get state => _state;

  @override
  Stream<BleRadioState> get stateChanges => _stateCtl.stream;

  @override
  Future<bool> authorize() async {
    authorizeCalls++;
    if (_state == BleRadioState.unauthorized && grantPermission) {
      setState(BleRadioState.ready);
    }
    return grantPermission;
  }

  void _requireReady() {
    if (_state != BleRadioState.ready) {
      throw StateError('radio not ready: ${_state.name}');
    }
  }

  @override
  Future<void> startAdvertising(Uint8List tagUuid) async {
    _requireReady();
    if (!_canAdvertise) throw UnsupportedError('peripheral role');
    advertising = Uint8List.fromList(tagUuid);
  }

  @override
  Future<void> stopAdvertising() async {
    advertising = null;
  }

  @override
  Stream<BleLink> get incoming => _incomingCtl.stream;

  @override
  Stream<BleSighting> get sightings => _sightingsCtl.stream;

  @override
  Future<void> startScan() async {
    _requireReady();
    scanning = true;
    _stopScanTimer();
    _scanTimer = Timer.periodic(network.advInterval, (_) => _scanOnce());
    _scanOnce();
  }

  void _scanOnce() {
    if (!scanning || _sightingsCtl.isClosed) return;
    for (final r in network.radios.values) {
      final adv = r.advertising;
      if (identical(r, this) || adv == null || r.outOfRange || outOfRange) {
        continue;
      }
      _sightingsCtl.add(
        BleSighting(
          address: r.address,
          serviceUuids: [adv],
          at: DateTime.now(),
        ),
      );
    }
  }

  void _stopScanTimer() {
    _scanTimer?.cancel();
    _scanTimer = null;
  }

  @override
  Future<void> stopScan() async {
    scanning = false;
    _stopScanTimer();
  }

  @override
  Future<BleLink> connect(String address, {required Duration timeout}) async {
    connectAttempts++;
    _requireReady();
    await Future<void>.delayed(const Duration(milliseconds: 2));
    if (failConnects > 0) {
      failConnects--;
      throw StateError('connect failed (flaky)');
    }
    final r = network.radios[address];
    if (r == null ||
        r.advertising == null ||
        r.outOfRange ||
        outOfRange ||
        r._state != BleRadioState.ready) {
      throw TimeoutException('peripheral not reachable', timeout);
    }
    final m = (mtu < r.mtu ? mtu : r.mtu) - 3;
    final central = FakeBleLink._(this, m);
    final peripheral = FakeBleLink._(r, m);
    central.other = peripheral;
    peripheral.other = central;
    central.dropAfter = dropLinksAfterPackets;
    network.links.addAll([central, peripheral]);
    r._incomingCtl.add(peripheral);
    return central;
  }

  Future<void> dispose() async {
    _stopScanTimer();
    await _stateCtl.close();
    await _incomingCtl.close();
    await _sightingsCtl.close();
  }
}

/// One end of a fake GATT link: ordered, reliable, packets ≤ [maxPacket]
/// (larger ones fail like an over-MTU write).
class FakeBleLink implements BleLink {
  FakeBleLink._(this.owner, this.maxPacket);

  final FakeBleRadio owner;
  @override
  final int maxPacket;
  FakeBleLink? other;

  /// Drop the link after this many packets sent from this end.
  int? dropAfter;

  final _packets = StreamController<Uint8List>();
  final _done = Completer<void>();
  bool _closed = false;
  bool _inFlight = false;
  int sent = 0;
  int largestPacket = 0;

  /// Concurrent [send] calls observed (must stay 0: one in flight).
  int overlappingSends = 0;

  bool get isClosed => _closed;

  @override
  Stream<Uint8List> get packets => _packets.stream;

  @override
  Future<void> get done => _done.future;

  @override
  Future<void> send(Uint8List packet) async {
    if (_inFlight) overlappingSends++;
    _inFlight = true;
    try {
      if (_closed) throw StateError('link closed');
      if (packet.length > maxPacket) {
        throw StateError('packet ${packet.length} > MTU payload $maxPacket');
      }
      // A write response / notification-sent callback takes a moment.
      await Future<void>.delayed(Duration.zero);
      if (_closed) throw StateError('link closed');
      sent++;
      if (packet.length > largestPacket) largestPacket = packet.length;
      final o = other!;
      if (!o._closed) o._packets.add(Uint8List.fromList(packet));
      final d = dropAfter;
      if (d != null && sent >= d) {
        await close();
      }
    } finally {
      _inFlight = false;
    }
  }

  /// Injects a raw packet as if the other side sent it (protocol abuse).
  void inject(Uint8List packet) {
    if (!_closed) _packets.add(packet);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    if (!_done.isCompleted) _done.complete();
    unawaited(_packets.close());
    await other?.close();
  }
}
