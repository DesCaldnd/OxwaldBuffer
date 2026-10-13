# Vendored package:bluetooth_low_energy_android 6.2.1 — state after authorize

Upstream: https://pub.dev/packages/bluetooth_low_energy_android 6.2.1 (MIT,
see LICENSE), copied verbatim except for the hunks marked `PATCH(buffer)` and
the pubspec (no `resolution: workspace`, no dev dependencies; the pigeon
input `api.dart` and the tests are not copied). Used by `client/app` through
`dependency_overrides`.

## Why

`CentralManagerImpl` / `PeripheralManagerImpl` cache the adapter state: it is
read once on initialize (`getState`, `UNAUTHORIZED` while the Android 12+
"Nearby devices" permissions are missing) and then only updated by
`ACTION_STATE_CHANGED` (Bluetooth switched on / off). `authorize()` requests
the permissions but does not re-read the state, so after the user grants
them the managers keep reporting `unauthorized` — Buffer's Bluetooth stays
idle until the app is restarted (spec/bt.md §2).

## Diff (`lib/src/central_manager_impl.dart`, `lib/src/peripheral_manager_impl.dart`, `authorize`)

`await _getState();` after `_api.authorize()` (emits `stateChanged` when the
state changed).

Drop this copy once upstream refreshes the state after `authorize()`.
