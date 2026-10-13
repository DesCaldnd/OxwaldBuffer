import 'package:buffer_app/platform/platform_services.dart';
import 'package:buffer_app/state/connection_lifecycle.dart';
import 'package:buffer_app/state/providers.dart';
import 'package:buffer_app/ui/screens/app_settings/app_settings_screen.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';
import '../support/golden.dart';

const _title = 'Отправлять отчёты об ошибках и метрики';
const _hint = 'Сбои, ошибки и метрики скорости уходят на ваш сервер Buffer. '
    'Без содержимого буфера и имён файлов.';

Telemetry _telemetry({bool enabled = true}) => Telemetry(
      kv: InMemoryKvStore(),
      info: const TelemetryClientInfo(
          platform: Platform.PLATFORM_ANDROID, appVersion: '1.6.0'),
      enabled: enabled,
    );

void main() {
  group('AppSettings.sendTelemetry', () {
    test('defaults on; persisted; old JSON without the key stays on', () {
      const d = AppSettings();
      expect(d.sendTelemetry, isTrue);
      final off = d.copyWith(sendTelemetry: false);
      expect(off.sendTelemetry, isFalse);
      expect(off.copyWith(sound: true).sendTelemetry, isFalse);
      final json = off.toJson();
      expect(json['sendTelemetry'], isFalse);
      expect(AppSettings.fromJson(json).sendTelemetry, isFalse);
      expect(AppSettings.fromJson(const {'autoSend': false}).sendTelemetry,
          isTrue);
      expect(AppSettings.fromJson(const {'sendTelemetry': 'no'}).sendTelemetry,
          isTrue);
    });

    test('setter persists to the KV store', () async {
      final kv = InMemoryKvStore();
      final c = ProviderContainer(overrides: [
        kvStoreProvider.overrideWithValue(kv),
      ]);
      addTearDown(c.dispose);
      c.read(settingsProvider);
      await c.read(settingsProvider.notifier).setSendTelemetry(false);
      expect(c.read(settingsProvider).sendTelemetry, isFalse);
      expect((await SettingsNotifier.load(kv))!.sendTelemetry, isFalse);
    });
  });

  group('ConnectionLifecycle → Telemetry.setEnabled', () {
    Future<ProviderContainer> pump(
      WidgetTester t,
      Telemetry telemetry, {
      AppSettings settings = const AppSettings(),
    }) async {
      await t.pumpWidget(ProviderScope(
        overrides: [
          ...fakeOverrides(client: FakeBufferClient(), settings: settings),
          platformServicesProvider
              .overrideWithValue(PlatformServices.noop(desktop: false)),
          multicastLockProvider.overrideWithValue((on) async {}),
          telemetryProvider.overrideWithValue(telemetry),
        ],
        child: const ConnectionLifecycle(child: SizedBox()),
      ));
      return ProviderScope.containerOf(
          t.element(find.byType(ConnectionLifecycle)));
    }

    testWidgets('setting off disables telemetry, on re-enables', (t) async {
      final telemetry = _telemetry();
      final c = await pump(t, telemetry);
      expect(telemetry.enabled, isTrue);
      await c.read(settingsProvider.notifier).setSendTelemetry(false);
      await t.pump();
      expect(telemetry.enabled, isFalse);
      await c.read(settingsProvider.notifier).setSendTelemetry(true);
      await t.pump();
      expect(telemetry.enabled, isTrue);
    });

    testWidgets('disabled setting is applied at start', (t) async {
      final telemetry = _telemetry();
      await pump(t, telemetry,
          settings: const AppSettings(sendTelemetry: false));
      await t.pump();
      expect(telemetry.enabled, isFalse);
    });

    testWidgets('errors recorded while off are dropped', (t) async {
      final telemetry = _telemetry();
      final c = await pump(t, telemetry);
      await t.runAsync(() => telemetry.recordError(StateError('x'), null));
      expect(telemetry.pendingErrors, 1);
      await c.read(settingsProvider.notifier).setSendTelemetry(false);
      await t.pump();
      expect(telemetry.pendingErrors, 0);
      await t.runAsync(() => telemetry.recordError(StateError('y'), null));
      expect(telemetry.pendingErrors, 0);
    });
  });

  group('settings row', () {
    AppSettings settingsOf(WidgetTester t) => ProviderScope.containerOf(
          t.element(find.byType(AppSettingsScreen)),
        ).read(settingsProvider);

    for (final desktop in [true, false]) {
      testWidgets('${desktop ? 'desktop' : 'mobile'}: toggles the setting',
          (t) async {
        await pumpApp(
          t,
          const AppSettingsScreen(),
          size: (desktop ? GoldenSize.expanded : GoldenSize.compact).size,
          overrides: fakeOverrides(
            client: FakeBufferClient(Samples.home()),
            platform: PlatformServices.noop(desktop: desktop),
          ),
        );
        await t.ensureVisible(find.text(_title));
        expect(find.text(_hint), findsOneWidget);
        expect(settingsOf(t).sendTelemetry, isTrue);
        await t.tap(find.text(_title));
        await t.pumpAndSettle();
        expect(settingsOf(t).sendTelemetry, isFalse);
        await t.tap(find.text(_title));
        await t.pumpAndSettle();
        expect(settingsOf(t).sendTelemetry, isTrue);
      });
    }
  });
}
