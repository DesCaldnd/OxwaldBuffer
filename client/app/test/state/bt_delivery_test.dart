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

const _title = 'Bluetooth';

/// A radio the UI never touches (the core drives it).
class _NoRadio implements BleRadio {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('AppSettings.bluetoothDelivery', () {
    test('defaults on; persisted; old JSON without the key stays on', () {
      const d = AppSettings();
      expect(d.bluetoothDelivery, isTrue);
      final off = d.copyWith(bluetoothDelivery: false);
      expect(off.bluetoothDelivery, isFalse);
      expect(off.copyWith(sound: true).bluetoothDelivery, isFalse);
      expect(off.localNetworkDelivery, isTrue); // independent settings
      final json = off.toJson();
      expect(json['bluetoothDelivery'], isFalse);
      expect(AppSettings.fromJson(json).bluetoothDelivery, isFalse);
      expect(
        AppSettings.fromJson(const {'localNetworkDelivery': false})
            .bluetoothDelivery,
        isTrue,
      );
      expect(
        AppSettings.fromJson(const {'bluetoothDelivery': 1}).bluetoothDelivery,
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
      client = FakeBufferClient()..bleRadio = _NoRadio();
      locks = [];
    });

    List<String> btCalls() => client.calls
        .where((c) => c.startsWith('setBluetoothDelivery'))
        .toList();

    testWidgets('setting is forwarded at start and on change', (t) async {
      await pump(t);
      expect(btCalls(), ['setBluetoothDelivery:true']);
      await container
          .read(settingsProvider.notifier)
          .setBluetoothDelivery(false);
      await t.pump();
      expect(btCalls(), [
        'setBluetoothDelivery:true',
        'setBluetoothDelivery:false',
      ]);
      expect(client.bluetoothDeliveryEnabled, isFalse);
      // The LAN setting is untouched.
      expect(client.localDeliveryEnabled, isTrue);
    });

    testWidgets('disabled setting is applied before anything starts', (
      t,
    ) async {
      await pump(t, settings: const AppSettings(bluetoothDelivery: false));
      expect(btCalls(), ['setBluetoothDelivery:false']);
    });

    testWidgets('Bluetooth alone does not take the Wi-Fi multicast lock', (
      t,
    ) async {
      await pump(t);
      client.update(
        (s) => s.copyWith(
          lan: const LanStatus(
            active: true,
            peers: 1,
            bluetoothActive: true,
            bluetoothPeers: 1,
            bluetoothState: BleRadioState.ready,
          ),
        ),
      );
      for (var i = 0; i < 3; i++) {
        await t.pump();
      }
      expect(locks, isEmpty);
    });
  });

  group('settings row', () {
    AppSettings settingsOf(WidgetTester t) => ProviderScope.containerOf(
      t.element(find.byType(AppSettingsScreen)),
    ).read(settingsProvider);

    Future<FakeBufferClient> pumpSettings(
      WidgetTester t, {
      bool desktop = false,
      LanStatus lan = const LanStatus(),
      bool supported = true,
    }) async {
      final client = FakeBufferClient(Samples.home().copyWith(lan: lan))
        ..lanOptions = const LanOptions()
        ..bleRadio = supported ? _NoRadio() : null;
      await pumpApp(
        t,
        const AppSettingsScreen(),
        size: (desktop ? GoldenSize.expanded : GoldenSize.compact).size,
        overrides: fakeOverrides(
          client: client,
          platform: PlatformServices.noop(desktop: desktop),
        ),
      );
      return client;
    }

    for (final desktop in [true, false]) {
      testWidgets('${desktop ? 'desktop' : 'mobile'}: next to the LAN row, '
          'toggles the setting', (t) async {
        await pumpSettings(t, desktop: desktop);
        await t.ensureVisible(find.text(_title));
        expect(find.text('Доставка по локальной сети'), findsOneWidget);
        expect(
          find.text(
            'Тексты и небольшие файлы (до 2 МБ) уходят на устройства рядом '
            'по Bluetooth, когда общей сети нет',
          ),
          findsOneWidget,
        );
        expect(settingsOf(t).bluetoothDelivery, isTrue);
        await t.tap(find.text(_title));
        await t.pumpAndSettle();
        expect(settingsOf(t).bluetoothDelivery, isFalse);
        expect(settingsOf(t).localNetworkDelivery, isTrue);
        await t.tap(find.text(_title));
        await t.pumpAndSettle();
        expect(settingsOf(t).bluetoothDelivery, isTrue);
      });
    }

    testWidgets('permission denied: says so (and how to fix it)', (t) async {
      await pumpSettings(
        t,
        lan: const LanStatus(
          active: true,
          bluetoothState: BleRadioState.unauthorized,
        ),
      );
      await t.ensureVisible(find.text(_title));
      expect(
        find.text(
          'Нет разрешения на Bluetooth — разрешите его в настройках системы',
        ),
        findsOneWidget,
      );
    });

    testWidgets('radio off: says so', (t) async {
      await pumpSettings(
        t,
        lan: const LanStatus(bluetoothState: BleRadioState.poweredOff),
      );
      await t.ensureVisible(find.text(_title));
      expect(find.text('Bluetooth выключен'), findsOneWidget);
    });

    testWidgets('hidden where unsupported (no radio)', (t) async {
      await pumpSettings(t, supported: false);
      expect(find.text(_title, skipOffstage: false), findsNothing);
      // The LAN row stays.
      expect(
        find.text('Доставка по локальной сети', skipOffstage: false),
        findsOneWidget,
      );
    });
  });

  group('devices screen indicator', () {
    Future<void> pump(WidgetTester t, LanStatus lan) => pumpApp(
      t,
      const DevicesScreen(),
      size: GoldenSize.expanded.size,
      overrides: fakeOverrides(state: Samples.home().copyWith(lan: lan)),
    );

    testWidgets('nearby via Bluetooth, next to the LAN line', (t) async {
      await pump(
        t,
        const LanStatus(
          active: true,
          peers: 3,
          lanPeers: 1,
          bluetoothActive: true,
          bluetoothPeers: 2,
          bluetoothState: BleRadioState.ready,
        ),
      );
      expect(find.text('Рядом по Bluetooth: 2'), findsOneWidget);
      expect(find.text('Рядом по локальной сети: 1'), findsOneWidget);
    });

    testWidgets('Bluetooth only', (t) async {
      await pump(
        t,
        const LanStatus(
          active: true,
          peers: 1,
          bluetoothActive: true,
          bluetoothPeers: 1,
        ),
      );
      expect(find.text('Рядом по Bluetooth: 1'), findsOneWidget);
      expect(find.textContaining('Рядом по локальной сети'), findsNothing);
    });

    testWidgets('nothing when Bluetooth is idle or alone', (t) async {
      await pump(t, const LanStatus(active: true, bluetoothActive: true));
      expect(find.textContaining('Рядом по Bluetooth'), findsNothing);
      await pump(
        t,
        const LanStatus(
          active: true,
          bluetoothPeers: 2,
          bluetoothState: BleRadioState.unauthorized,
        ),
      );
      expect(find.textContaining('Рядом по Bluetooth'), findsNothing);
    });
  });

  test('providers mirror the client', () {
    final client = FakeBufferClient();
    final c = ProviderContainer(overrides: fakeOverrides(client: client));
    addTearDown(c.dispose);
    expect(c.read(bluetoothSupportedProvider), isFalse);
    expect(c.read(bluetoothPayloadCapProvider), 2 << 20);
    final c2 = ProviderContainer(
      overrides: fakeOverrides(client: FakeBufferClient()..bleRadio = _NoRadio()),
    );
    addTearDown(c2.dispose);
    expect(c2.read(bluetoothSupportedProvider), isTrue);
  });
}
