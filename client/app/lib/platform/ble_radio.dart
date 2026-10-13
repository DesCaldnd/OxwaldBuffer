import 'dart:async';
import 'dart:io' as io;

import 'package:bluetooth_low_energy/bluetooth_low_energy.dart' as ble;
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/foundation.dart';

/// Bluetooth LE is offered on this platform (spec/bt.md): Android, iOS,
/// macOS and Windows in both roles; Linux (BlueZ) as central only — it can
/// send and download, not receive.
bool get bluetoothPlatformSupported =>
    !kIsWeb &&
    (io.Platform.isAndroid ||
        io.Platform.isIOS ||
        io.Platform.isMacOS ||
        io.Platform.isWindows ||
        io.Platform.isLinux);

/// [BleRadio] on top of the `bluetooth_low_energy` plugin: the GATT
/// service of spec/bt.md §4 (RX write-with-response, TX notify), the tag
/// advertisement, scanning and connecting. The plugin managers are created
/// lazily — on Apple platforms creating them shows the Bluetooth
/// permission prompt, so nothing happens until the transport starts.
class PluginBleRadio implements BleRadio {
  PluginBleRadio({bool? canAdvertise})
      : canAdvertise = canAdvertise ?? !io.Platform.isLinux;

  @override
  final bool canAdvertise;

  ble.CentralManager? _centralMgr;
  ble.PeripheralManager? _peripheralMgr;
  final _subs = <StreamSubscription<Object?>>[];
  final _stateCtl = StreamController<BleRadioState>.broadcast();
  final _incomingCtl = StreamController<BleLink>.broadcast();
  final _sightingsCtl = StreamController<BleSighting>.broadcast();

  /// Peripherals seen while scanning (address → plugin object), bounded.
  final _seen = <String, ble.Peripheral>{};

  /// Open links as peripheral, by central address.
  final _incomingLinks = <String, _PeripheralSideLink>{};

  /// Open links as central, by peripheral address.
  final _outgoingLinks = <String, _CentralSideLink>{};

  ble.GATTCharacteristic? _tx;
  ble.GATTService? _service;
  bool _advertising = false;
  BleRadioState _last = BleRadioState.unknown;

  static final _serviceUuid = ble.UUID.fromString(btServiceUuid);
  static final _rxUuid = ble.UUID.fromString(btRxCharacteristicUuid);
  static final _txUuid = ble.UUID.fromString(btTxCharacteristicUuid);

  ble.CentralManager get _central {
    final c = _centralMgr;
    if (c != null) return c;
    final m = _centralMgr = ble.CentralManager();
    _subs
      ..add(m.stateChanged.listen((_) => _emitState()))
      ..add(m.discovered.listen(_onDiscovered))
      ..add(m.characteristicNotified.listen(_onNotified))
      ..add(m.connectionStateChanged.listen(_onPeripheralConnection));
    return m;
  }

  ble.PeripheralManager? get _peripheral {
    if (!canAdvertise) return null;
    final p = _peripheralMgr;
    if (p != null) return p;
    final m = _peripheralMgr = ble.PeripheralManager();
    _subs
      ..add(m.stateChanged.listen((_) => _emitState()))
      ..add(m.characteristicWriteRequested.listen(_onWrite))
      ..add(m.characteristicNotifyStateChanged.listen(_onSubscription));
    try {
      // Not available on Apple platforms (no central connection events).
      _subs.add(m.connectionStateChanged.listen(_onCentralConnection));
    } on Object {
      // Unsubscribe events end the link there.
    }
    try {
      _subs.add(m.mtuChanged.listen((e) {
        _incomingLinks[e.central.uuid.toString()]?.mtuChanged(e.mtu);
      }));
    } on Object {
      // Fixed per link on Apple platforms (maximumUpdateValueLength).
    }
    return m;
  }

  static BleRadioState _map(ble.BluetoothLowEnergyState s) => switch (s) {
        ble.BluetoothLowEnergyState.unknown => BleRadioState.unknown,
        ble.BluetoothLowEnergyState.unsupported => BleRadioState.unsupported,
        ble.BluetoothLowEnergyState.unauthorized => BleRadioState.unauthorized,
        ble.BluetoothLowEnergyState.poweredOff => BleRadioState.poweredOff,
        ble.BluetoothLowEnergyState.poweredOn => BleRadioState.ready,
      };

  @override
  BleRadioState get state {
    final c = _map(_central.state);
    final p = _peripheral;
    if (p == null || c != BleRadioState.ready) return c;
    final ps = _map(p.state);
    // Peripheral role not permitted / unknown yet while the central is
    // fine (e.g. ADVERTISE denied on Android): report it, so the
    // permission is asked for.
    return ps == BleRadioState.unauthorized ? ps : c;
  }

  void _emitState() {
    final s = state;
    if (s == _last) return;
    _last = s;
    if (s != BleRadioState.ready) _dropAll();
    if (!_stateCtl.isClosed) _stateCtl.add(s);
  }

  @override
  Stream<BleRadioState> get stateChanges {
    _central; // starts the managers (and the state reports)
    _peripheral;
    return _stateCtl.stream;
  }

  bool _askedPermission = false;

  @override
  Future<bool> authorize() async {
    if (_askedPermission) return state != BleRadioState.unauthorized;
    _askedPermission = true;
    var ok = true;
    if (io.Platform.isAndroid) {
      try {
        // Android 12+: BLUETOOTH_SCAN + CONNECT (central), ADVERTISE +
        // CONNECT (peripheral) — one "Nearby devices" dialog; ≤ 11:
        // location (scanning).
        ok = await _central.authorize();
        final p = _peripheral;
        if (ok && p != null) ok = await p.authorize();
      } on Object catch (e) {
        debugPrint('bluetooth authorize: $e');
        ok = false;
      }
    }
    // Elsewhere the system asks by itself (Apple: on first use) or no
    // permission is needed.
    _emitState();
    return ok && state != BleRadioState.unauthorized;
  }

  // ------------------------------------------------------------ peripheral

  Future<void> _ensureService(ble.PeripheralManager p) async {
    if (_service != null) return;
    final rx = ble.GATTCharacteristic.mutable(
      uuid: _rxUuid,
      properties: [ble.GATTCharacteristicProperty.write],
      permissions: [ble.GATTCharacteristicPermission.write],
      descriptors: [],
    );
    final tx = ble.GATTCharacteristic.mutable(
      uuid: _txUuid,
      properties: [ble.GATTCharacteristicProperty.notify],
      permissions: [ble.GATTCharacteristicPermission.read],
      descriptors: [],
    );
    final service = ble.GATTService(
      uuid: _serviceUuid,
      isPrimary: true,
      includedServices: [],
      characteristics: [rx, tx],
    );
    await p.addService(service);
    _tx = tx;
    _service = service;
  }

  @override
  Future<void> startAdvertising(Uint8List tagUuid) async {
    final p = _peripheral;
    if (p == null) throw UnsupportedError('no peripheral role');
    await _ensureService(p);
    if (_advertising) {
      try {
        await p.stopAdvertising();
      } on Object {
        // Not running.
      }
    }
    await p.startAdvertising(
      ble.Advertisement(serviceUUIDs: [ble.UUID(tagUuid)]),
    );
    _advertising = true;
  }

  @override
  Future<void> stopAdvertising() async {
    final p = _peripheralMgr;
    if (p == null) return;
    if (_advertising) {
      _advertising = false;
      try {
        await p.stopAdvertising();
      } on Object {
        // Already stopped.
      }
    }
    for (final l in _incomingLinks.values.toList()) {
      await l.close();
    }
    final s = _service;
    if (s != null) {
      _service = null;
      _tx = null;
      try {
        await p.removeService(s);
      } on Object {
        // Gone with the radio.
      }
    }
  }

  @override
  Stream<BleLink> get incoming => _incomingCtl.stream;

  void _onSubscription(ble.GATTCharacteristicNotifyStateChangedEventArgs e) {
    if (e.characteristic.uuid != _txUuid) return;
    final key = e.central.uuid.toString();
    final old = _incomingLinks.remove(key);
    if (old != null) unawaited(old.closeLocal());
    if (!e.state) return;
    final p = _peripheralMgr;
    final tx = _tx;
    if (p == null || tx == null) return;
    final link = _PeripheralSideLink(this, p, e.central, tx);
    _incomingLinks[key] = link;
    unawaited(() async {
      try {
        link.mtuChanged((await p.getMaximumNotifyLength(e.central)) + 3);
      } on Object {
        // Default (20 bytes).
      }
      if (!_incomingCtl.isClosed) _incomingCtl.add(link);
    }());
  }

  void _onWrite(ble.GATTCharacteristicWriteRequestedEventArgs e) {
    final p = _peripheralMgr;
    if (p == null) return;
    if (e.characteristic.uuid != _rxUuid) {
      unawaited(p
          .respondWriteRequestWithError(e.request,
              error: ble.GATTError.writeNotPermitted)
          .catchError((Object _) {}));
      return;
    }
    unawaited(p.respondWriteRequest(e.request).catchError((Object _) {}));
    final link = _incomingLinks[e.central.uuid.toString()];
    if (link == null || e.request.offset != 0) return;
    link.receive(e.request.value);
  }

  void _onCentralConnection(ble.CentralConnectionStateChangedEventArgs e) {
    if (e.state == ble.ConnectionState.disconnected) {
      final l = _incomingLinks.remove(e.central.uuid.toString());
      if (l != null) unawaited(l.closeLocal());
    }
  }

  // ------------------------------------------------------------ central

  @override
  Future<void> startScan() => _central.startDiscovery();

  @override
  Future<void> stopScan() async {
    final c = _centralMgr;
    if (c != null) await c.stopDiscovery();
  }

  @override
  Stream<BleSighting> get sightings => _sightingsCtl.stream;

  void _onDiscovered(ble.DiscoveredEventArgs e) {
    final uuids = [
      for (final u in e.advertisement.serviceUUIDs)
        if (isBtTag(u.value)) Uint8List.fromList(u.value),
    ];
    if (uuids.isEmpty) return;
    final address = e.peripheral.uuid.toString();
    _seen.remove(address);
    _seen[address] = e.peripheral;
    while (_seen.length > 64) {
      _seen.remove(_seen.keys.first);
    }
    if (!_sightingsCtl.isClosed) {
      _sightingsCtl.add(BleSighting(
          address: address, serviceUuids: uuids, at: DateTime.now()));
    }
  }

  @override
  Future<BleLink> connect(String address, {required Duration timeout}) async {
    final p = _seen[address];
    if (p == null) throw StateError('peripheral not seen');
    final c = _central;
    final old = _outgoingLinks.remove(address);
    if (old != null) await old.close();
    try {
      return await _connect(c, p, address).timeout(timeout);
    } on Object {
      try {
        await c.disconnect(p);
      } on Object {
        // Not connected.
      }
      rethrow;
    }
  }

  Future<BleLink> _connect(
      ble.CentralManager c, ble.Peripheral p, String address) async {
    await c.connect(p);
    if (io.Platform.isAndroid) {
      try {
        await c.requestMTU(p, mtu: 517);
      } on Object {
        // 23 bytes then.
      }
    }
    final services = await c.discoverGATT(p);
    final service = services.where((s) => s.uuid == _serviceUuid).firstOrNull;
    if (service == null) throw StateError('no Buffer service');
    final rx = service.characteristics.where((x) => x.uuid == _rxUuid).firstOrNull;
    final tx = service.characteristics.where((x) => x.uuid == _txUuid).firstOrNull;
    if (rx == null || tx == null) throw StateError('characteristics missing');
    final link = _CentralSideLink(this, c, p, rx);
    _outgoingLinks[address] = link;
    final w = await c.getMaximumWriteLength(p,
        type: ble.GATTCharacteristicWriteType.withResponse);
    link.maxPacket = w.clamp(20, 512);
    await c.setCharacteristicNotifyState(p, tx, state: true);
    return link;
  }

  void _onNotified(ble.GATTCharacteristicNotifiedEventArgs e) {
    if (e.characteristic.uuid != _txUuid) return;
    _outgoingLinks[e.peripheral.uuid.toString()]?.receive(e.value);
  }

  void _onPeripheralConnection(
      ble.PeripheralConnectionStateChangedEventArgs e) {
    if (e.state == ble.ConnectionState.disconnected) {
      final l = _outgoingLinks.remove(e.peripheral.uuid.toString());
      if (l != null) unawaited(l.closeLocal());
    }
  }

  void _dropAll() {
    for (final l in _incomingLinks.values.toList()) {
      unawaited(l.closeLocal());
    }
    _incomingLinks.clear();
    for (final l in _outgoingLinks.values.toList()) {
      unawaited(l.closeLocal());
    }
    _outgoingLinks.clear();
  }
}

abstract class _LinkBase implements BleLink {
  final _packets = StreamController<Uint8List>();
  final _done = Completer<void>();
  bool _closed = false;

  @override
  Stream<Uint8List> get packets => _packets.stream;

  @override
  Future<void> get done => _done.future;

  void receive(Uint8List value) {
    if (!_closed) _packets.add(Uint8List.fromList(value));
  }

  /// The radio reported the link gone.
  Future<void> closeLocal() async {
    if (_closed) return;
    _closed = true;
    if (!_done.isCompleted) _done.complete();
    await _packets.close();
  }

  void _checkOpen() {
    if (_closed) throw StateError('link closed');
  }
}

/// We are the peripheral; a central subscribed to TX.
class _PeripheralSideLink extends _LinkBase {
  _PeripheralSideLink(this._radio, this._mgr, this._central, this._tx);
  final PluginBleRadio _radio;
  final ble.PeripheralManager _mgr;
  final ble.Central _central;
  final ble.GATTCharacteristic _tx;
  int _maxPacket = 20;

  void mtuChanged(int mtu) => _maxPacket = (mtu - 3).clamp(20, 512);

  @override
  int get maxPacket => _maxPacket;

  @override
  Future<void> send(Uint8List packet) async {
    _checkOpen();
    await _mgr.notifyCharacteristic(_central, _tx, value: packet);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _radio._incomingLinks.remove(_central.uuid.toString());
    try {
      await _mgr.disconnect(_central);
    } on Object {
      // Apple platforms: a peripheral cannot disconnect a central (the
      // central closes; CLOSE was sent by the carrier).
    }
    await closeLocal();
  }
}

/// We are the central, connected to a peripheral's service.
class _CentralSideLink extends _LinkBase {
  _CentralSideLink(this._radio, this._mgr, this._peripheral, this._rx);
  final PluginBleRadio _radio;
  final ble.CentralManager _mgr;
  final ble.Peripheral _peripheral;
  final ble.GATTCharacteristic _rx;

  @override
  int maxPacket = 20;

  @override
  Future<void> send(Uint8List packet) async {
    _checkOpen();
    await _mgr.writeCharacteristic(_peripheral, _rx,
        value: packet, type: ble.GATTCharacteristicWriteType.withResponse);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _radio._outgoingLinks.remove(_peripheral.uuid.toString());
    try {
      await _mgr.disconnect(_peripheral);
    } on Object {
      // Already gone.
    }
    await closeLocal();
  }
}
