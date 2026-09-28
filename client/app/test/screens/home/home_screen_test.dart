import 'package:buffer_app/platform/platform_services.dart';
import 'package:buffer_app/state/providers.dart';
import 'package:buffer_app/ui/routes.dart';
import 'package:buffer_app/ui/screens/clip_view/clip_view_screen.dart';
import 'package:buffer_app/ui/screens/home/home_screen.dart';
import 'package:buffer_app/ui/screens/home/local_clip_card.dart';
import 'package:buffer_app/ui/screens/home/waiting_key_view.dart';
import 'package:buffer_app/ui/theme/theme.dart';
import 'package:buffer_app/ui/screens/namespace_switcher/namespace_switcher_sheet.dart';
import 'package:buffer_app/ui/widgets/widgets.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fakes.dart';
import '../../support/golden.dart';
import 'helpers.dart';

const _compact = Size(390, 844);
const _expanded = Size(1280, 800);

Future<FakeBufferClient> _pump(WidgetTester t,
    {ClientState? state, Size size = _compact, PlatformServices? platform}) async {
  final client = FakeBufferClient(state ?? Samples.text());
  await pumpApp(t, inShell(Routes.home, const HomeScreen()),
      size: size,
      scaffold: false,
      overrides: fakeOverrides(client: client, platform: platform));
  await t.pump();
  return client;
}

ActionButton _button(WidgetTester t, String label) => t.widget<ActionButton>(
    find.byWidgetPredicate((w) => w is ActionButton && w.label == label));

PlatformServices _windows({bool concealed = false}) => PlatformServices(
      clipboard: MemoryClipboard()
        ..content = ClipPayload.text('hello')
        ..concealed = concealed,
      watcher: NoopClipboardWatcher(),
      hotkeys: NoopHotkeys(),
      tray: NoopTray(),
      window: NoopWindow(),
      notifications: NoopNotifications(),
      autostart: NoopAutostart(),
      files: NoopFileSaver(),
      isDesktop: true,
      isMac: false,
    );

void main() {
  group('S05 compact', () {
    testWidgets('app bar, clip card and two actions', (t) async {
      await _pump(t);
      expect(find.text('Семья'), findsOneWidget);
      expect(find.text('family · clip.home.lan:7443'), findsOneWidget);
      expect(find.byType(ClipCard), findsOneWidget);
      expect(find.text('Вставить'), findsOneWidget);
      expect(find.text('Скопировать'), findsOneWidget);
      expect(find.text('Отправить мой'), findsOneWidget);
      expect(find.byType(LocalClipCard), findsNothing);
      expect(find.byType(ToggleChip), findsNothing);
      expect(_button(t, 'Вставить').hotkey, isNull);
    });

    testWidgets('suspicious downgrade: warning banner', (t) async {
      await _pump(t,
          state: Samples.home(
              features: const SessionFeatures(signatureDowngrade: true)));
      expect(
          find.textContaining('Сервер перестал сообщать о поддержке подписей.',
              findRichText: true),
          findsOneWidget);
    });

    testWidgets('namespace trigger opens S06', (t) async {
      await _pump(t);
      await t.tap(find.text('Семья'));
      await t.pumpAndSettle();
      expect(find.byType(NamespaceSwitcherSheet), findsOneWidget);
    });

    testWidgets('«Вставить» pushes and toasts', (t) async {
      final client = await _pump(t);
      await t.tap(find.text('Вставить'));
      await t.pump();
      await t.pump();
      expect(client.calls, contains('push'));
      expect(find.text('Отправлено в «Семья»'), findsOneWidget);
      await drainTimers(t);
    });

    testWidgets('«Скопировать» pulls and toasts', (t) async {
      final client = await _pump(t);
      await t.tap(find.text('Скопировать'));
      await t.pump();
      await t.pump();
      expect(client.calls, contains('pull'));
      expect(find.text('Скопировано в буфер обмена'), findsOneWidget);
      await drainTimers(t);
    });

    testWidgets('push failure shows error toast with retry', (t) async {
      final client = await _pump(t);
      client.failures['push'] = StateError('ended');
      await t.tap(find.text('Вставить'));
      await t.pump();
      await t.pump();
      expect(find.text('Требуется повторный вход'), findsOneWidget);
      await t.tap(find.text('Повторить'));
      await t.pump();
      await t.pump();
      expect(client.calls.where((c) => c == 'push'), hasLength(2));
      expect(find.text('Отправлено в «Семья»'), findsOneWidget);
      await drainTimers(t);
    });

    testWidgets('S05c empty: pull disabled', (t) async {
      final client = await _pump(t, state: Samples.empty());
      expect(find.text('Работа'), findsOneWidget);
      expect(find.text('Общий буфер пуст'), findsOneWidget);
      expect(_button(t, 'Скопировать').onPressed, isNull);
      expect(_button(t, 'Вставить').onPressed, isNotNull);
      await t.tap(find.text('Скопировать'));
      await t.pump();
      expect(client.calls, isNot(contains('pull')));
    });

    testWidgets('S05d offline: banner and cached clip', (t) async {
      await _pump(t, state: Samples.offline());
      expect(find.textContaining('Нет соединения.', findRichText: true), findsOneWidget);
      expect(find.textContaining('из кэша'), findsOneWidget);
      expect(_button(t, 'Вставить').onPressed, isNotNull);
      expect(_button(t, 'Скопировать').onPressed, isNotNull);
    });

    testWidgets('new clip from another device highlights the card', (t) async {
      final client = await _pump(t);
      client.emitEvent(ClipAddedEvent(sampleHistory()[1]));
      await t.pump();
      await t.pump();
      expect(t.widget<ClipCard>(find.byType(ClipCard)).highlight, isTrue);
      await t.pump(const Duration(milliseconds: 1600));
      expect(t.widget<ClipCard>(find.byType(ClipCard)).highlight, isFalse);
      await drainTimers(t);
    });
  });

  group('S05 expanded', () {
    testWidgets('header, toggles, hotkeys and local card', (t) async {
      await _pump(t, size: _expanded);
      expect(find.text('family @ clip.home.lan:7443'), findsOneWidget);
      expect(find.text('Подключено · E2E'), findsOneWidget);
      expect(find.text('Автоотправка по'), findsOneWidget);
      expect(find.text('Автоприём в'), findsOneWidget);
      expect(find.text('⌘C'), findsOneWidget);
      expect(find.text('⌘V'), findsOneWidget);
      expect(_button(t, 'Вставить').hotkey, '⇧⌘C');
      expect(_button(t, 'Скопировать').hotkey, '⇧⌘V');
      await t.pump();
      expect(find.byType(LocalClipCard), findsOneWidget);
      expect(find.text('https://github.com/acme/buffer/pull/42/files'),
          findsWidgets);
    });

    testWidgets('Windows/Linux hotkey labels', (t) async {
      await _pump(t, size: _expanded, platform: _windows());
      expect(find.text('Ctrl+C'), findsOneWidget);
      expect(find.text('Ctrl+V'), findsOneWidget);
      expect(_button(t, 'Вставить').hotkey, 'Ctrl+Shift+C');
    });

    testWidgets('password-manager content is masked in «Мой буфер»',
        (t) async {
      await _pump(t, size: _expanded, platform: _windows(concealed: true));
      await t.pump();
      expect(find.byType(LocalClipCard), findsOneWidget);
      expect(find.text('Скрыто (менеджер паролей)'), findsOneWidget);
      expect(find.text('hello'), findsNothing);
    });

    testWidgets('toggle chips change settings', (t) async {
      await _pump(t, size: _expanded);
      final container =
          ProviderScope.containerOf(t.element(find.byType(HomeScreen)));
      expect(container.read(settingsProvider).autoSend, isTrue);
      await t.tap(find.text('Автоотправка по'));
      await t.pump();
      expect(container.read(settingsProvider).autoSend, isFalse);
      await t.tap(find.text('Автоприём в'));
      await t.pump();
      expect(container.read(settingsProvider).autoReceive, isFalse);
    });

    testWidgets('push marks local clipboard as sent', (t) async {
      final client = await _pump(t, size: _expanded);
      await t.tap(find.text('Вставить'));
      await t.pump();
      await t.pump();
      expect(client.calls, contains('push'));
      expect(find.text('Отправлено'), findsOneWidget);
      await drainTimers(t);
    });
  });

  group('S07 waiting for key', () {
    testWidgets('pulsing key, fingerprint, disabled actions', (t) async {
      final client = await _pump(t, state: Samples.waitingKey());
      expect(find.byType(WaitingKeyView), findsOneWidget);
      expect(find.byType(ClipCard), findsNothing);
      expect(find.text('Ждём ключ шифрования'), findsOneWidget);
      expect(find.textContaining('«Семья»'), findsOneWidget);
      expect(find.text('Отпечаток этого устройства'), findsOneWidget);
      expect(find.textContaining('KQ7M'), findsOneWidget);
      expect(_button(t, 'Вставить').onPressed, isNull);
      expect(_button(t, 'Скопировать').onPressed, isNull);
      await t.tap(find.text('Вставить'));
      await t.pump();
      expect(client.calls, isNot(contains('push')));
    });

    testWidgets('«Почему это нужно?» explains and requests the key', (t) async {
      final client =
          await _pump(t, state: Samples.waitingKey(), size: _expanded);
      await t.tap(find.text('Почему это нужно?'));
      await t.pumpAndSettle();
      expect(find.textContaining('Содержимое буфера шифруется'), findsOneWidget);
      await t.tap(find.text('Запросить ключ снова'));
      await t.pumpAndSettle();
      expect(client.calls, contains('requestKey'));
      await drainTimers(t);
    });
  });

  testWidgets('full app: tapping the clip card opens S09', (t) async {
    await pumpFull(t, FakeBufferClient(Samples.text()));
    await t.tap(find.byType(ClipCard));
    await t.pumpAndSettle();
    expect(find.byType(ClipViewScreen), findsOneWidget);
  });

  group('goldens', () {
    Widget home() => inShell(Routes.home, const HomeScreen());

    goldenMatrix('s05_home_text', home,
        scaffold: false, overrides: () => fakeOverrides(state: Samples.text()),
        setup: decodeImages);
    goldenMatrix(
        's05_home_image',
        () => Stack(children: [
              home(),
              Builder(
                  builder: (context) => Positioned(
                      left: 0,
                      right: 0,
                      bottom: context.isCompact ? 160 : 24,
                      child: const Center(
                          child: AppToast(
                              text: 'Получено от Pixel 8',
                              kind: ToastKind.info)))),
            ]),
        scaffold: false,
        overrides: () => fakeOverrides(state: Samples.image()),
        setup: decodeImages);
    goldenMatrix('s05_home_empty', home,
        scaffold: false, overrides: () => fakeOverrides(state: Samples.empty()),
        setup: decodeImages);
    goldenMatrix('s05_home_offline', home,
        scaffold: false,
        overrides: () => fakeOverrides(state: Samples.offline()),
        setup: decodeImages);
    // S05e: back from background — «Переподключение…», new-files badge.
    goldenMatrix('s05_home_reconnecting', home,
        scaffold: false,
        overrides: () => fakeOverrides(
            client: FakeBufferClient(
                Samples.text().copyWith(connection: ConnectionStatus.reconnecting),
                sampleDevice,
                FakeBufferFiles(clock: () => sampleNow)
                  ..addRemote('report.pdf', [1], receivedAt: sampleNow))),
        setup: decodeImages);
    goldenMatrix('s07_waiting_key', home,
        scaffold: false,
        overrides: () => fakeOverrides(state: Samples.waitingKey()),
        setup: decodeImages);
  });
}
