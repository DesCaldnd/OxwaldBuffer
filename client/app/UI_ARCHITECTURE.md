# Buffer app — UI architecture

Spec: `design/DESIGN.md` (normative), `design/mockups.html` (layouts). Core logic: `packages/buffer_core`
(`BufferClient` facade). Strings: `lib/l10n/*.arb` → `context.l10n.xxx` (`lib/ui/util/format.dart`).

## Layout

```
lib/
  main.dart                real BufferClient + platform services → ProviderScope → BufferApp
  state/providers.dart     the ONLY import screens need for state (barrel)
  platform/                clipboard/tray/hotkeys/window interfaces + impls (PlatformServices)
  ui/
    buffer_app.dart        MaterialApp.router (theme/locale from settingsProvider)
    app_router.dart        routerProvider, initialLocationProvider, redirects
    routes.dart            Routes.* paths
    shell/                 AdaptiveShell, Sidebar, NavRail, BottomNav, ShellListeners, DialogPage
    screens/<name>/        one folder per screen (owned by screen agents)
    widgets/widgets.dart   barrel of all components (DESIGN.md §4)
    util/                  format (time/bytes/l10n), clip_text, action_text, image_size, platform_icon
    theme/                 tokens, BufferColors (context.colors), BufferText (context.texts)
```

## Routes (go_router)

| Path | Name | Screen (file) | Presentation |
|---|---|---|---|
| `/welcome` | welcome | S01 `screens/welcome/welcome_screen.dart` | page; forced when no namespaces |
| `/add` | add | S02–S04 `screens/add_namespace/add_namespace_screen.dart` | page (compact) / `DialogPage` (≥600) — build an `AppDialog`-like 480 px card there |
| `/` | home | S05 + S07 `screens/home/home_screen.dart`, `home/waiting_key_view.dart` | shell tab |
| `/history` | history | S08 `screens/history/history_screen.dart` | shell tab; on expanded home the shell also shows `history/history_panel.dart` (320 px) |
| `/devices` | devices | S10 `screens/devices/devices_screen.dart` | shell tab |
| `/settings` | settings | S12 `screens/app_settings/app_settings_screen.dart` | shell tab |
| `/namespaces/:id` | namespaceSettings | S11 `screens/namespace_settings/namespace_settings_screen.dart` | shell (tab «Настройки») |
| `/clip/:id` | clip | S09 `screens/clip_view/clip_view_screen.dart` | page (compact) / `DialogPage` 720 px |

Not routes (static `show(context)`): S03 `TofuDialog` (`screens/tofu/`), S06 `NamespaceSwitcherSheet`
(`screens/namespace_switcher/`; opened from compact app bar and medium rail avatar), S13
`SessionExpiredDialog` (`screens/session_expired/`; opened automatically by `ShellListeners` when
`sessionProblemProvider != null`). S14 tray = `platform/desktop_tray.dart`; S15 toasts = `showAppToast`.
Navigate with `context.go(Routes.home)`, `context.push(Routes.add)`, `context.push(Routes.clipOf(id))`.
Compact screens draw their own app bar / action buttons; the shell only adds navigation.

## Providers (`lib/state/providers.dart`)

Injected (override in main/tests): `bufferClientProvider`, `platformServicesProvider`, `kvStoreProvider`,
`clockProvider` (`DateTime Function()`), `initialSettingsProvider`, `initialLocationProvider` (ui/app_router).

Read-only state: `clientStateProvider` (full `ClientState`), `namespacesProvider`, `activeNamespaceProvider`,
`needsLoginProvider` (Set of ids), `sessionStateProvider`, `connectionStatusProvider`, `keyStateProvider`,
`currentClipProvider` (`HistoryItem?`), `historyProvider`, `devicesProvider` (self → online → offline),
`epochProvider`, `waitingForKeyProvider`, `hasNamespacesProvider`, `syncEventsProvider` (stream),
`uiStatusProvider` (`UiStatus` for StatusPill incl. paused), `sessionProblemProvider` (`SessionEndReason?`),
`actionsEnabledProvider` (push/pull allowed), `pausedProvider`, `selfFingerprintProvider` (Future),
`localClipboardProvider` (`LocalClip`: «Мой буфер сейчас»; `.notifier.refresh()`), `settingsProvider` (`AppSettings`).

Actions (never throw; return `ActionResult` → `showResultToast(context, r)` from `ui/util/action_text.dart`):
* `clipActionsProvider.notifier`: `push()`, `pull([clipId])`, `makeCurrent(id)`, `deleteClip(id)`,
  `retryUpload(id)`, `saveImage(id)`; state `ClipActionsState{push, pull: ActionPhase}` → `ActionButton.phase`.
* `namespaceActionsProvider`: `switchTo(id)`, `update(id, label:, color:, deviceName:)`, `logout()`, `remove(id)`.
* `deviceActionsProvider`: `revoke(id)`, `rename(id, name)`, `rotateKey()`, `requestKey()`.
* `settingsProvider.notifier`: `setAutoSend/AutoReceive/PreferImage/SkipPasswordManagers/Notifications/Sound/
  LaunchAtLogin/MinimizeToTray(bool)`, `setThemeMode`, `setLanguage`, `setHotkey(action, binding)`,
  `pauseFor(Duration)`, `resume()`.
* `addNamespaceProvider` (autoDispose) — `AddNamespaceState{step: server|tofu|password|done, serverInput,
  namespace, label, color, deviceName, link, linkPinned, checking, loggingIn, phase: LoginPhase, error: AddError,
  errorDetail, retryAfter, check: ServerCheck, result}`; methods `setServerInput` (parses `buffer://…#fp=`),
  `setNamespace`, `setLabel`, `setColor`, `setDeviceName`, `submitServer()`, `trust()`, `back()`,
  `submitPassword(pw) → bool`. When `step == tofu` show `TofuDialog`.
* `reloginProvider` (autoDispose, S13) — `LoginFormState{busy, phase, error: LoginError, retryAfter, done}`,
  `submit(password) → bool`.

## Components (`lib/ui/widgets/`, one per file)

ActionButton (`.push/.pull`, `compact`, `phase`, `hotkey`), ClipCard, StatusPill, NamespaceAvatar, NamespaceTile,
HistoryTile, DeviceTile, AppTextField (password eye, error, helper), HotkeyChip, AppBanner, AppToast +
`showAppToast`/`hideAppToast`, AppDialog + `showAppDialog` (dialog ≥600 / sheet compact) + `showAppSheet` +
`AppSheet` + `SheetAction` + `confirmAppDialog`, SettingsGroup/SectionCaption, SettingsRow/SettingsValue,
Segmented, StepIndicator, FingerprintBox, CheckerboardFrame(`.image`), EmptyState, AppButton (6 variants),
AppSwitch, ToggleChip, ColorDots, Pill/ToneIconBox, AppBadge, AppNote, AppCard, AppLogo, IconBtn, AppSpinner.

## Tests

* Fakes: `test/support/fakes.dart` — `FakeBufferClient` (drive with `emit/update`, inspect `calls`,
  inject `failures['push'] = e`, `delay`), `fakeOverrides({client, state, platform, settings, fingerprint, now})`.
  Sample data (`sample_data.dart`): `nsFamily/nsWork/nsPersonal`, `sampleHistory()`, `sampleDevices()`,
  `sampleNow` (25.09.2026 14:34), `Samples.text/image/empty/offline/waitingKey/sessionExpired/welcome`.
* Helpers: `test/support/golden.dart` — `pumpApp(t, widget, size:, overrides:, brightness:)`, `testApp(...)`,
  `goldenMatrix('s05_home_text', () => HomeScreen(), overrides: () => fakeOverrides(state: Samples.text()))`
  → `goldens/s05_home_text_{compact|expanded}_{light|dark}.png`; `componentGolden(name, builder, size:)`.
  Fonts (Inter, JetBrains Mono, Lucide, MaterialIcons) are loaded for every test by `test/flutter_test_config.dart`.
  Animations are disabled in `testApp` (spinners render static). Regenerate: `flutter test --update-goldens`.
* Full-app test: `ProviderScope(overrides: [...fakeOverrides(state: …), initialLocationProvider.overrideWithValue(
  Routes.devices)], child: BufferApp())` — see `test/shell/adaptive_shell_test.dart`.

## File ownership

UI foundation (shared, change via coordinator): `lib/state/**`, `lib/ui/{widgets,shell,theme,util}/**`,
`app_router.dart`, `routes.dart`, `buffer_app.dart`, `main.dart`, `test/support/**`.
Screen agents own only their folder under `lib/ui/screens/` and `test/screens/<name>/`:
welcome (S01) · add_namespace + tofu (S02–S04) · home incl. waiting_key_view + namespace_switcher (S05–S07) ·
history incl. history_panel + clip_view (S08–S09) · devices (S10) · namespace_settings (S11) · app_settings (S12) ·
session_expired (S13). New strings: add to both `.arb` files (coordinate to avoid conflicts).

Desktop integration lives in `lib/desktop/` (README §8, S14/S15): `SyncCoordinator` (auto-send/receive, loop
guard, pause, password-manager skip, notifications), `desktopIntegrationProvider` (hotkeys, tray, close-to-tray,
launch at login), read once in `main.dart` on desktop. Tray icons: `dart run tool/gen_tray_icons.dart`.
