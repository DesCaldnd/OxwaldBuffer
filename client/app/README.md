# buffer_app

A new Flutter project.

## Getting Started

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Learn Flutter](https://docs.flutter.dev/get-started/learn-flutter)
- [Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Flutter learning resources](https://docs.flutter.dev/reference/learning-resources)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.

## macOS: signing and the Keychain

The app keeps refresh tokens, the device keys and `proof_key` in the Keychain
through `flutter_secure_storage` (`lib/platform/stores.dart`, legacy keychain:
`MacOsOptions(useDataProtectionKeyChain: false)`). The macOS target is
sandboxed, so **it must be signed with a development team**, otherwise the app
has no `application-identifier`, every `SecItem*` call fails with
`errSecParam (-50)` and the UI shows
`PlatformException ... unexpected security result code -50`:

* login ends with that exception instead of a result (nothing can be stored);
* «Удалить неймспейс с устройства» does nothing — `NamespaceRepository.remove`
  wipes the secrets first, and the namespace stays in the list.

Open `macos/Runner.xcworkspace`, select the Runner target → Signing &
Capabilities → set **Team**; the `keychain-access-groups` entitlement is
already in `Runner/{DebugProfile,Release}.entitlements` and resolves to
`<prefix>.app.buffer.bufferApp` once a team is set. `flutter run -d macos`
and `flutter build macos` then use it.

For a quick local build without any Apple account, drop
`com.apple.security.app-sandbox` from the entitlements file you build with
instead: an unsandboxed app uses the login keychain with no entitlement
constraints. Do not ship that way if the app should ever go to the App Store.

