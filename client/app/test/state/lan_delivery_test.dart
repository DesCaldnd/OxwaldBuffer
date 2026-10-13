import 'package:buffer_app/platform/platform_services.dart';
import 'package:buffer_app/state/connection_lifecycle.dart';
import 'package:buffer_app/state/providers.dart';
import 'package:buffer_app/ui/screens/app_settings/app_settings_screen.dart';
import 'package:buffer_app/ui/screens/devices/devices_screen.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';
import '../support/golden.dart';

const _title = 'Доставка по локальной сети';

void main() {
  group('AppSettings.localNetworkDelivery', () {
    test('defaults on; persisted; old JSON without the key stays on', () {
      const d = AppSettings();
      expect(d.localNetworkDelivery, isTrue);
      final off = d.copyWith(localNetworkDelivery: false);
      expect(off.localNetworkDelivery, isFalse);
      expect(off.copyWith(sound: true).localNetworkDelivery, isFalse);
      final json = off.toJson();
      expect(json['localNetworkDelivery'], isFalse);
      expect(AppSettings.fromJson(json).localNetworkDelivery, isFalse);
      expect(
        AppSettings.fromJson(const {'autoSend': false}).localNetworkDelivery,
        isTrue,
      );
      expect(
        AppSettings.fromJson(const {
          'localNetworkDelivery': 'yes',
        }).localNetworkDelivery,
        isTrue,
      );
    });
  });

  group('ConnectionLifecycle wiring', () {
    late FakeBufferClient client;
    late List<bool> locks;
    late ProviderContainer container;

    Future<void> pump(
      WidgetTester t, {
      AppSettings settings = const AppSettings(),
    }) async {
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            ...fakeOverrides(client: client, settings: settings),
            platformServicesProvider.overrideWithValue(
              PlatformServices.noop(desktop: false),
            ),
            multicastLockProvider.overrideWithValue(
              (on) async => locks.add(on),
            ),
          ],
          child: const ConnectionLifecycle(child: SizedBox()),
        ),
      );
      container = ProviderScope.containerOf(
        t.element(find.byType(ConnectionLifecycle)),
      );
    }

    setUp(() {
      client = FakeBufferClient()..lanOptions = const LanOptions();
      locks = [];
    });

    List<String> lanCalls() =>
        client.calls.where((c) => c.startsWith('setLocalDelivery')).toList();

    testWidgets('setting is forwarded at start and on change', (t) async {
      await pump(t);
      expect(lanCalls(), ['setLocalDelivery:true']);
      await container
          .read(settingsProvider.notifier)
          .setLocalNetworkDelivery(false);
      await t.pump();
      expect(lanCalls(), ['setLocalDelivery:true', 'setLocalDelivery:false']);
      expect(client.localDeliveryEnabled, isFalse);
    });

    testWidgets('disabled setting is applied before anything starts', (
      t,
    ) async {
      await pump(t, settings: const AppSettings(localNetworkDelivery: false));
      expect(lanCalls(), ['setLocalDelivery:false']);
    });

    testWidgets('multicast lock follows the LAN state', (t) async {
      await pump(t);
      Future<void> settle() async {
        for (var i = 0; i < 3; i++) {
          await t.pump();
        }
      }

      expect(locks, isEmpty); // inactive at start: nothing to release
      client.update(
        (s) => s.copyWith(lan: const LanStatus(active: true, peers: 1, lanActive: true)),
      );
      await settle();
      expect(locks, [true]);
      client.update(
        (s) => s.copyWith(lan: const LanStatus(active: true, peers: 2, lanActive: true)),
      );
      await settle();
      expect(locks, [true]); // peer count changes do not touch the lock
      client.update((s) => s.copyWith(lan: const LanStatus()));
      await settle();
      expect(locks, [true, false]);
    });
  });

  group('settings row', () {
    AppSettings settingsOf(WidgetTester t) => ProviderScope.containerOf(
      t.element(find.byType(AppSettingsScreen)),
    ).read(settingsProvider);

    for (final desktop in [true, false]) {
      testWidgets('${desktop ? 'desktop' : 'mobile'}: toggles the setting', (
        t,
      ) async {
        final client = FakeBufferClient(Samples.home())
          ..lanOptions = const LanOptions();
        await pumpApp(
          t,
          const AppSettingsScreen(),
          size: (desktop ? GoldenSize.expanded : GoldenSize.compact).size,
          overrides: fakeOverrides(
            client: client,
            platform: PlatformServices.noop(desktop: desktop),
          ),
        );
        await t.ensureVisible(find.text(_title));
        expect(
          find.text(
            'Клипы и файлы сразу уходят на устройства рядом (та же сеть '
            'Wi‑Fi) — даже без сервера',
          ),
          findsOneWidget,
        );
        expect(settingsOf(t).localNetworkDelivery, isTrue);
        await t.tap(find.text(_title));
        await t.pumpAndSettle();
        expect(settingsOf(t).localNetworkDelivery, isFalse);
        await t.tap(find.text(_title));
        await t.pumpAndSettle();
        expect(settingsOf(t).localNetworkDelivery, isTrue);
      });
    }

    testWidgets('hidden where unsupported (no LanOptions, e.g. iOS)', (
      t,
    ) async {
      await pumpApp(
        t,
        const AppSettingsScreen(),
        size: GoldenSize.compact.size,
        overrides: fakeOverrides(
          state: Samples.home(),
          platform: PlatformServices.noop(desktop: false),
        ),
      );
      expect(find.text(_title, skipOffstage: false), findsNothing);
    });
  });

  group('devices screen indicator', () {
    Future<void> pump(WidgetTester t, LanStatus lan) => pumpApp(
      t,
      const DevicesScreen(),
      size: GoldenSize.expanded.size,
      overrides: fakeOverrides(state: Samples.home().copyWith(lan: lan)),
    );

    testWidgets('shows nearby devices while LAN delivery runs', (t) async {
      await pump(t, const LanStatus(active: true, peers: 2, lanPeers: 2));
      expect(find.text('Рядом по локальной сети: 2'), findsOneWidget);
    });

    testWidgets('nothing when inactive or alone', (t) async {
      await pump(t, const LanStatus(active: true));
      expect(find.textContaining('Рядом по локальной сети'), findsNothing);
      await pump(t, const LanStatus(peers: 3, lanPeers: 3));
      expect(find.textContaining('Рядом по локальной сети'), findsNothing);
    });
  });

  test('lanStatusProvider mirrors the client state', () async {
    final client = FakeBufferClient();
    final c = ProviderContainer(overrides: fakeOverrides(client: client));
    addTearDown(c.dispose);
    expect(c.read(lanStatusProvider), const LanStatus());
    expect(c.read(localDeliverySupportedProvider), isFalse);
    c.listen(lanStatusProvider, (_, _) {});
    client.update(
      (s) => s.copyWith(lan: const LanStatus(active: true, peers: 4)),
    );
    await Future<void>.delayed(Duration.zero);
    expect(c.read(lanStatusProvider).peers, 4);
  });
}
