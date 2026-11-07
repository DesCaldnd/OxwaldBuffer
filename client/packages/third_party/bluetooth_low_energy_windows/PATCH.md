# Vendored package:bluetooth_low_energy_windows 6.2.1 — advertisement reset

Upstream: https://pub.dev/packages/bluetooth_low_energy_windows 6.2.1 (MIT,
see LICENSE), copied verbatim except for the hunks marked `PATCH(buffer)` and
the pubspec (no `resolution: workspace`, no dev dependencies). Used by
`client/app` through `dependency_overrides`.

Two deviations: the advertisement reset below, and dropping `/await` in
`windows/CMakeLists.txt` (§ Coroutines).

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

## Coroutines: `/await` dropped

`windows/CMakeLists.txt` compiled the plugin with `/await` next to
`cxx_std_20`. `/await` is MSVC's pre-C++20 experimental coroutine mode: it
defines `_RESUMABLE_FUNCTIONS_SUPPORTED`, so `winrt/base.h` includes
`<experimental/coroutine>`. Since MSVC 14.51 (Visual Studio 18, now the
`windows-latest` runner image) that header fails the build:

```
error C2338: static assertion failed: 'error STL1011: The /await compiler
option, <experimental/coroutine>, ... are deprecated by Microsoft and will be
REMOVED SOON.'
```

Without `/await`, `cxx_std_20` still gives coroutines and C++/WinRT uses the
standard `<coroutine>`; the plugin's own `co_await` code is unchanged.

A pub-hosted plugin that still passes `/await` is silenced per target in
`client/app/windows/CMakeLists.txt` instead (see `local_auth_windows` there);
this copy is ours, so it drops the flag.

Drop this hunk once upstream stops passing `/await`.
