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

## macOS: the Keychain and `errSecParam (-50)`

The app keeps refresh tokens, the device keys and `proof_key` in the Keychain
through `flutter_secure_storage` (`lib/platform/stores.dart`, legacy keychain:
`MacOsOptions(useDataProtectionKeyChain: false)`).

**Do not use `SecureStore.readAll` on macOS.** The plugin implements it as one
`SecItemCopyMatching` with `kSecMatchLimitAll` + `kSecReturnAttributes` +
`kSecReturnData`, and the legacy keychain refuses to return the data of
several items at once with `errSecParam (-50)`. Single-item `read`, `write`
and `delete` are fine. This has nothing to do with the sandbox, entitlements
or signing: a plain unsandboxed, unsigned command-line binary gets the same
`-50`, and dropping the data request from the same query succeeds.

`NamespaceSecrets.wipe` therefore deletes its fields one by one
(`NamespaceSecrets._fields`); enumerating the store is only a best-effort
extra on platforms that can do it. When that was the only path, the `-50`
surfaced as `PlatformException ... unexpected security result code -50` and:

* «Удалить неймспейс с устройства» did nothing — `NamespaceRepository.remove`
  wipes the secrets first, so the namespace stayed in the list;
* login reported that exception instead of the real error —
  `BufferClient.addNamespace` wipes the secrets when login fails, and the
  failing wipe replaced the server's reason for refusing.

A new field in `NamespaceSecrets` must be added to `_fields`;
`namespace_secrets_test.dart` fails otherwise.

Signing is a separate matter. `keychain-access-groups` is in
`Runner/{DebugProfile,Release}.entitlements` and resolves to
`$(AppIdentifierPrefix)app.buffer.bufferApp` — with no development team the
prefix is empty, which an ad-hoc signed local build accepts. Set the team in
`macos/Runner.xcworkspace` → Runner → Signing & Capabilities for a build you
intend to distribute.

