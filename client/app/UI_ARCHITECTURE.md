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
| `/files` | files | S16 `screens/files/files_screen.dart` (+ S19 `file_details.dart`) | shell tab; hidden (tab + redirect → `/`) when `FilesState.supported == false` |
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
launch at login), read once in `main.dart` on desktop.

Connection lifecycle: `ConnectionLifecycle` (`lib/state/connection_lifecycle.dart`, installed by `BufferApp.builder`)
forwards `AppLifecycleListener` and `PlatformServices.connectivity` (connectivity_plus) to
`BufferClient.onAppPaused` (mobile only: stream closed, pushes queued) / `onAppResumed` (immediate reconnect on a
fresh connection) / `onNetworkChanged`. `ConnectionStatus.reconnecting` («Переподключение…») is shown while retrying;
`offline` («Нет соединения») only when the network is known down or retries fail for > 20 s. Tray icons: `dart run tool/gen_tray_icons.dart`.

## Files feed (S15–S19, README §7.5)

* State (`lib/state/files.dart`): `filesStateProvider` (mirror of `BufferClient.files`), `filesSupportedProvider`,
  `fileEventsProvider`, `newFilesCountProvider` (+ `filesSeenProvider.notifier.markSeen()`, called by S16; persisted
  per namespace), `downloadedFilesProvider` (id → saved path, persisted), `downloadDirectoryProvider` (settings or
  platform default), `uploadBlockProvider`, `planUploads(files, state)` → `UploadPlan` (size / quota / folder checks
  shared by S17/S18), `fileActionsProvider` (`pickAndUpload`, `uploadFiles`, `startPlan`, `download(item, choose:)`,
  `cancel`, `retry`, `delete`, `open`, `reveal`, `share`; return `ActionResult?`, never throw).
* Settings: `downloadDirectory`, `askWhereToSave`, `notifyFiles` (S12 group `app_settings/files_settings.dart`).
* Platform (`PlatformServices`): `fileSystem` (`FileSystemService`; real `IoFileSystem` = file_selector on desktop,
  file_picker on mobile, path_provider, open_filex, share_plus; tests `MemoryFileSystem`), `shareIntents`
  (`PluginShareIntents` = receive_sharing_intent; tests `MemoryShareIntents`), `fileDrop` (desktop_drop).
* UI: widgets `FileTile` (+ `fileTileStateOf`, `FileTypeIcon`, `FileProgress`), `QuotaBar`, `DropZone`;
  `screens/files/`: `files_screen.dart` (S16), `file_details.dart` (S19 dialog/sheet), `file_drop_area.dart`
  (S17, wraps the shell body; `FileDropOverlay`), `share_sheet.dart` + `share_intent_listener.dart` (S18, installed in
  `BufferApp.builder`), `file_events_listener.dart` (S15 toasts/system notifications; applies the download folder;
  installed by `ShellListeners`), `file_ui.dart` (menu, delete confirm, day groups).
* Navigation: `NavTab.files`, `visibleTabs(files:)`, badge `CountBadge` (bottom nav count, rail dot), sidebar «Файлы»
  with count / «N новых».
* Tests: `FakeBufferClient.files` is a `FakeBufferFiles` (pass one as the 3rd constructor argument);
  `test/support/sample_files.dart` → `sampleFiles()` (all S16 states); `fakeOverrides(fileSystem:, shareIntents:,
  desktop:)`. Goldens: `test/screens/files/goldens/` (S16–S19, S15 file toasts).
* Large files (server: 4 GiB per file, 20 GiB per namespace). Nothing is loaded into memory or duplicated without
  need:
  * Upload: buffer_core paces the request stream with `TransportMeter` (bytes actually written to the socket; ≤ 4 MiB
    queued — grpc-dart itself never pauses request streams). No deadline on Upload/Download; a transfer that makes no
    progress for 60 s (`FilesEngine.idleTimeout`) is retried as a network failure; keepalive 15 s + 10 s. Token
    expiry mid-transfer is harmless (checked at call start only; refresh never touches running calls);
    `ResettableChannel.reset` (resume / network change) shuts the old connection down gracefully, so running
    transfers continue if their socket is alive.
  * Android picking and sharing: `MainActivity.kt` channel `app.buffer/files` (`lib/platform/native_files.dart`) —
    SAF `ACTION_OPEN_DOCUMENT` and shared `EXTRA_STREAM`s give `content://` URIs that `ContentUriSource` streams in
    1 MiB pulls (no cache copy). Shared streams are removed from the intent before receive_sharing_intent sees it
    (the plugin copies them on the main thread); text shares still use the plugin. The URI grant lives as long as
    the process: a retry after the app was killed needs a new share/pick. Unknown size → «Не удалось прочитать…».
  * iOS picking: file_picker imports a copy into tmp (an APFS clone for local files, a download for iCloud ones);
    `releaseSource` deletes it after the upload succeeds or is cancelled (kept after a failure for «Повторить»).
  * «Скачать в…» on mobile: scratch download (app cache), then `NativeFiles.saveAs`: Android SAF
    `ACTION_CREATE_DOCUMENT` + 1 MiB chunked copy (needs free space for both copies briefly; no progress shown during
    the copy), iOS `UIDocumentPickerViewController(forExporting:asCopy: false)` moves the file. The custom folder
    picker is desktop-only; on sandboxed macOS access to a custom folder lasts until restart (no security-scoped
    bookmark yet).
  * Android default folder: public `Download/Buffer` by direct path (Android 11+ lets apps create any file type in
    `Download/` without permissions; Android 10 via `requestLegacyExternalStorage`; ≤ 9 needs the legacy write
    permission). If the probe write fails (e.g. OEM restrictions) it falls back to the app-specific downloads
    folder. Files created before a reinstall belong to the old install and are invisible to the new one.
  * Not yet: warning before large downloads on cellular; foreground-service / background-task progress (Android
    kills or iOS suspends transfers in the background; downloads resume, uploads restart).
* Other platform limits: desktop_drop reports files only on release, so size/quota checks show after the drop. The
  Android share sheet opens inside the app (no translucent activity). iOS Share Extension (App Group target) — TODO.
* Errors: `ERROR_REASON_STORAGE_FULL` (matched by name, `BufferApiException.isStorageFull`) →
  `FileStorageFullException` → «На сервере закончилось место» (toast / S16 / S18); never retried.
