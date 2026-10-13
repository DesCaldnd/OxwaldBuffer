import 'dart:async';
import 'dart:typed_data';

/// Bluetooth LE adapter state as seen by the app.
enum BleRadioState {
  /// Not reported yet.
  unknown,

  /// No BLE hardware / not supported by the platform plugin.
  unsupported,

  /// The user denied the Bluetooth permission (or it was never asked).
  unauthorized,

  /// Bluetooth is switched off.
  poweredOff,

  /// Usable.
  ready,
}

/// A device seen advertising: its opaque platform address (MAC on
/// Android / Linux / Windows, a per-app UUID on Apple platforms) and the
/// 128-bit service UUIDs of its advertisement (16 bytes each, canonical
/// big-endian order).
class BleSighting {
  const BleSighting({
    required this.address,
    required this.serviceUuids,
    required this.at,
  });
  final String address;
  final List<Uint8List> serviceUuids;
  final DateTime at;
}

/// One GATT connection seen as a reliable, ordered packet pipe (spec/bt.md
/// §4): the central writes (with response) to the RX characteristic, the
/// peripheral notifies on the TX characteristic. Packets are at most
/// [maxPacket] bytes (ATT MTU − 3).
abstract interface class BleLink {
  /// Largest packet [send] accepts on this link (negotiated MTU − 3).
  int get maxPacket;

  /// Packets from the other side (write requests / notifications).
  Stream<Uint8List> get packets;

  /// Sends one packet; completes when the radio took it (write response /
  /// notification queued). At most one call in flight.
  Future<void> send(Uint8List packet);

  /// Disconnects (idempotent).
  Future<void> close();

  /// Completes when the link is gone (either side, radio off, out of
  /// range).
  Future<void> get done;
}

/// The platform's Bluetooth LE radio, both roles (implemented by the app
/// with a Flutter plugin; tests use an in-memory fake). Peripheral role:
/// one GATT service with the fixed UUIDs of spec/bt.md §4 plus an
/// advertisement carrying one 128-bit UUID (the rotating discovery tag).
/// Central role: scanning and connecting to that service.
abstract interface class BleRadio {
  /// Peripheral role (advertising + GATT server) available. False: central
  /// only (Linux / BlueZ via the plugin): can send and download, not
  /// receive.
  bool get canAdvertise;

  BleRadioState get state;
  Stream<BleRadioState> get stateChanges;

  /// Asks the user for the Bluetooth permission where the platform needs
  /// a runtime request (Android 12+); true = granted. Never throws.
  Future<bool> authorize();

  /// Publishes the GATT service (if not yet) and advertises [tagUuid]
  /// (16 bytes), replacing a previous advertisement.
  Future<void> startAdvertising(Uint8List tagUuid);

  /// Stops advertising and removes the GATT service (open links close).
  Future<void> stopAdvertising();

  /// Links opened by remote centrals (subscribed to the TX
  /// characteristic).
  Stream<BleLink> get incoming;

  Future<void> startScan();
  Future<void> stopScan();
  Stream<BleSighting> get sightings;

  /// Connects to the peripheral [address] (from a sighting), discovers the
  /// service, negotiates the MTU and subscribes to TX.
  Future<BleLink> connect(String address, {required Duration timeout});
}
