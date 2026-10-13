# Vendored package:bluetooth_low_energy_windows 6.2.1 — advertisement reset

Upstream: https://pub.dev/packages/bluetooth_low_energy_windows 6.2.1 (MIT,
see LICENSE), copied verbatim except for the hunk marked `PATCH(buffer)` and
the pubspec (no `resolution: workspace`, no dev dependencies). Used by
`client/app` through `dependency_overrides`.

## Why

`PeripheralManagerImpl` keeps one `BluetoothLEAdvertisementPublisher` for the
plugin's lifetime, and `StartAdvertising` *appends* the requested service
UUIDs / data sections / manufacturer data to its advertisement without
clearing what an earlier start put there (`StopAdvertising` only stops the
publisher). Buffer rotates its Bluetooth tag every 10 minutes (spec/bt.md §3,
stop + start with a new UUID): the second start would advertise two 128-bit
UUIDs (37 bytes, over the 31-byte legacy limit — `Start()` fails and the
device is no longer discoverable) or, if the stack accepted it, the old and
the new tag side by side (linkable).

## Diff (`windows/peripheral_manager_impl.cpp`, `StartAdvertising`)

Before filling the advertisement: `ServiceUuids().Clear()`,
`DataSections().Clear()`, `ManufacturerData().Clear()`.

Drop this copy once upstream clears the advertisement itself.
