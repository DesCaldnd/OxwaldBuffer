import 'dart:async';
import 'dart:convert';

import 'package:buffer_app/state/providers.dart';
import 'package:buffer_core/buffer_core.dart' show InMemoryKvStore;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';

void main() {
  late DateTime now;
  late FakeDeviceAuth auth;

  ProviderContainer container(
      {AppSettings settings = const AppSettings()}) {
    final c = ProviderContainer(
        overrides: fakeOverrides(
            settings: settings, deviceAuth: auth, clock: () => now));
    addTearDown(c.dispose);
    c.listen(appLockProvider, (_, _) {});
    return c;
  }

  setUp(() {
    now = sampleNow;
    auth = FakeDeviceAuth();
  });

  AppLockNotifier lock(ProviderContainer c) => c.read(appLockProvider.notifier);

  group('settings', () {
    test('defaults: off, 1 minute', () {
      const s = AppSettings();
      expect(s.biometricLock, isFalse);
      expect(s.lockDelay, LockDelay.oneMinute);
      expect(LockDelay.immediately.duration, Duration.zero);
      expect(LockDelay.fifteenMinutes.duration, const Duration(minutes: 15));
    });

    test('json round trip; unknown delay falls back to the default', () {
      const s = AppSettings(
          biometricLock: true, lockDelay: LockDelay.fiveMinutes);
      final back = AppSettings.fromJson(
          jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>);
      expect(back.biometricLock, isTrue);
      expect(back.lockDelay, LockDelay.fiveMinutes);
      final bad = AppSettings.fromJson({'lockDelay': 'forever'});
      expect(bad.lockDelay, LockDelay.oneMinute);
      expect(bad.biometricLock, isFalse);
    });

    test('load: absent, corrupt, stored', () async {
      final kv = InMemoryKvStore();
      expect(await SettingsNotifier.load(kv), isNull);
      await kv.write(SettingsNotifier.storageKey, '{not json');
      expect(await SettingsNotifier.load(kv), isNull);
      await kv.write(SettingsNotifier.storageKey,
          jsonEncode(const AppSettings(biometricLock: true).toJson()));
      expect((await SettingsNotifier.load(kv))!.biometricLock, isTrue);
    });
  });

  group('AppLockNotifier', () {
    test('disabled: never locks', () {
      final c = container();
      expect(c.read(appLockProvider).locked, isFalse);
      lock(c).backgrounded();
      now = now.add(const Duration(hours: 1));
      lock(c).foregrounded();
      expect(c.read(appLockProvider).locked, isFalse);
    });

    test('enabled: locked on cold start, unlock succeeds', () async {
      final c = container(settings: const AppSettings(biometricLock: true));
      expect(c.read(appLockProvider).locked, isTrue);
      expect(await lock(c).unlock('why'), isTrue);
      expect(auth.reasons, ['why']);
      expect(c.read(appLockProvider), const AppLockState());
      // Already unlocked: no second prompt.
      expect(await lock(c).unlock('why'), isTrue);
      expect(auth.calls, 1);
    });

    test('failed unlock stays locked and reports failure', () async {
      final c = container(settings: const AppSettings(biometricLock: true));
      auth.results.add(false);
      expect(await lock(c).unlock('r'), isFalse);
      expect(c.read(appLockProvider),
          const AppLockState(locked: true, failed: true));
      expect(await lock(c).unlock('r'), isTrue);
      expect(c.read(appLockProvider).locked, isFalse);
    });

    test('concurrent unlock is ignored while the prompt shows', () async {
      final c = container(settings: const AppSettings(biometricLock: true));
      auth.hold = true;
      final first = lock(c).unlock('r');
      expect(c.read(appLockProvider).authenticating, isTrue);
      expect(await lock(c).unlock('r'), isFalse);
      // Lifecycle changes during the prompt are ignored.
      lock(c).backgrounded();
      lock(c).foregrounded();
      auth.release(true);
      expect(await first, isTrue);
      expect(auth.calls, 1);
      expect(c.read(appLockProvider).locked, isFalse);
    });

    Future<ProviderContainer> unlocked(LockDelay delay) async {
      final c = container(
          settings: AppSettings(biometricLock: true, lockDelay: delay));
      await lock(c).unlock('r');
      return c;
    }

    test('background shorter than the delay keeps it unlocked', () async {
      final c = await unlocked(LockDelay.oneMinute);
      lock(c).backgrounded();
      now = now.add(const Duration(seconds: 59));
      lock(c).foregrounded();
      expect(c.read(appLockProvider).locked, isFalse);
    });

    test('background of at least the delay locks', () async {
      final c = await unlocked(LockDelay.fiveMinutes);
      lock(c).backgrounded();
      now = now.add(const Duration(minutes: 2));
      // A second hide (e.g. inactive → hidden) keeps the first time.
      lock(c).backgrounded();
      now = now.add(const Duration(minutes: 3));
      lock(c).foregrounded();
      expect(c.read(appLockProvider).locked, isTrue);
    });

    test('locks when the delay passes in the background (tray, notifications)',
        () async {
      final timers = <(Duration, void Function())>[];
      final c = ProviderContainer(overrides: [
        ...fakeOverrides(
            settings: const AppSettings(
                biometricLock: true, lockDelay: LockDelay.fiveMinutes),
            deviceAuth: auth,
            clock: () => now),
        lockTimerProvider.overrideWithValue((d, f) {
          timers.add((d, f));
          return Timer(const Duration(days: 1), () {});
        }),
      ]);
      addTearDown(c.dispose);
      c.listen(appLockProvider, (_, _) {});
      await lock(c).unlock('r');
      lock(c).backgrounded();
      expect(timers.single.$1, const Duration(minutes: 5));
      expect(c.read(appLockProvider).locked, isFalse);
      timers.single.$2(); // five minutes later, window still hidden
      expect(c.read(appLockProvider).locked, isTrue);
    });

    test('foreground without background does nothing', () async {
      final c = await unlocked(LockDelay.oneMinute);
      now = now.add(const Duration(hours: 1));
      lock(c).foregrounded();
      expect(c.read(appLockProvider).locked, isFalse);
    });

    test('immediately: locks as soon as it is hidden', () async {
      final c = await unlocked(LockDelay.immediately);
      lock(c).backgrounded();
      expect(c.read(appLockProvider).locked, isTrue);
      lock(c).foregrounded();
      expect(c.read(appLockProvider).locked, isTrue);
    });

    test('settings loaded after start lock (cold start)', () async {
      final c = container();
      expect(c.read(appLockProvider).locked, isFalse);
      await c.read(settingsProvider.notifier).setBiometricLock(true);
      expect(c.read(appLockProvider).locked, isTrue);
    });

    test('enable: authenticates first, then persists', () async {
      final c = container();
      expect(await lock(c).enable('turn on'), isTrue);
      expect(auth.reasons, ['turn on']);
      expect(c.read(settingsProvider).biometricLock, isTrue);
      // Just authenticated: turning it on does not lock the app.
      expect(c.read(appLockProvider).locked, isFalse);
    });

    test('enable fails when unavailable or not confirmed', () async {
      final c = container();
      auth.available = false;
      expect(await lock(c).enable('r'), isFalse);
      expect(auth.calls, 0);
      auth
        ..available = true
        ..results.add(false);
      expect(await lock(c).enable('r'), isFalse);
      expect(c.read(settingsProvider).biometricLock, isFalse);
      expect(c.read(appLockProvider), const AppLockState());
    });

    test('disable unlocks and forgets the background time', () async {
      final c = container(settings: const AppSettings(biometricLock: true));
      expect(c.read(appLockProvider).locked, isTrue);
      await lock(c).disable();
      expect(c.read(settingsProvider).biometricLock, isFalse);
      expect(c.read(appLockProvider).locked, isFalse);
    });

    test('availability provider', () async {
      auth.available = false;
      final c = container();
      expect(await c.read(deviceAuthAvailableProvider.future), isFalse);
    });

    test('state equality and toString', () {
      expect(const AppLockState(locked: true),
          const AppLockState(locked: true));
      expect(const AppLockState().hashCode, const AppLockState().hashCode);
      expect(const AppLockState(failed: true).toString(), contains('failed: true'));
    });
  });

  group('LocalAuthDeviceAuth', () {
    test('no plugin: unavailable and never throws', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final a = LocalAuthDeviceAuth();
      expect(await a.isAvailable(), isFalse);
      expect(await a.authenticate('r'), isFalse);
    });
  });
}
