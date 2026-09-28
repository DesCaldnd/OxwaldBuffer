import 'package:buffer_app/ui/routes.dart';
import 'package:buffer_app/ui/screens/clip_view/clip_view_screen.dart';
import 'package:buffer_app/ui/screens/history/history_panel.dart';
import 'package:buffer_app/ui/screens/history/history_screen.dart';
import 'package:buffer_app/ui/screens/home/home_screen.dart';
import 'package:buffer_app/ui/widgets/widgets.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../support/fakes.dart';
import '../../support/golden.dart';
import '../home/helpers.dart';

const _compact = Size(390, 844);
const _expanded = Size(1280, 800);

Future<FakeBufferClient> _pump(WidgetTester t,
    {ClientState? state, Size size = _compact}) async {
  final client = FakeBufferClient(state ?? Samples.text());
  await pumpApp(t, inShell(Routes.history, const HistoryScreen()),
      size: size, scaffold: false, overrides: fakeOverrides(client: client));
  return client;
}

Finder _tile(String text) => find.ancestor(
    of: find.text(text), matching: find.byType(HistoryTile));

Future<void> _hover(WidgetTester t, Finder f) async {
  final g = await t.createGesture(kind: PointerDeviceKind.mouse);
  await g.addPointer(location: Offset.zero);
  addTearDown(g.removePointer);
  await g.moveTo(t.getCenter(f));
  await t.pump();
}

void main() {
  group('S08 compact', () {
    testWidgets('title, counter, search and day groups', (t) async {
      await _pump(t);
      expect(find.text('История'), findsWidgets);
      expect(find.text('7 последних'), findsOneWidget);
      expect(find.text('Поиск'), findsOneWidget);
      expect(find.text('СЕГОДНЯ'), findsOneWidget);
      expect(find.text('ВЧЕРА'), findsOneWidget);
      expect(find.byType(HistoryTile), findsNWidgets(7));
      final first = t.widget<HistoryTile>(find.byType(HistoryTile).first);
      expect(first.current, isTrue);
      expect(find.text('Сейчас в общем'), findsOneWidget);
      // Copy button always visible on mobile.
      expect(find.byTooltip('Скопировать в буфер'), findsNWidgets(7));
    });

    testWidgets('search filters locally, no matches state', (t) async {
      await _pump(t);
      await t.enterText(find.byType(TextField), 'docker');
      await t.pump();
      expect(find.byType(HistoryTile), findsOneWidget);
      expect(find.text('docker compose -f deploy/prod.yml up -d'),
          findsOneWidget);
      expect(find.text('СЕГОДНЯ'), findsNothing);
      await t.enterText(find.byType(TextField), 'zzzz');
      await t.pump();
      expect(find.text('Ничего не найдено'), findsOneWidget);
      await t.enterText(find.byType(TextField), '');
      await t.pump();
      expect(find.byType(HistoryTile), findsNWidgets(7));
    });

    testWidgets('copy button pulls that clip', (t) async {
      final client = await _pump(t);
      await t.tap(find.descendant(
          of: _tile('Код подтверждения: 482 913'),
          matching: find.byTooltip('Скопировать в буфер')));
      await t.pump();
      await t.pump();
      expect(client.calls, contains('pull:c5'));
      expect(find.text('Скопировано в буфер обмена'), findsOneWidget);
      await drainTimers(t);
    });

    testWidgets('long press opens the item sheet; make current', (t) async {
      final client = await _pump(t);
      await t.longPress(_tile('Код подтверждения: 482 913'));
      await t.pumpAndSettle();
      expect(find.byType(SheetAction), findsNWidgets(5));
      expect(find.text('Скопировать код 482913'), findsOneWidget);
      expect(find.text('Удалить у всех'), findsOneWidget);
      expect(find.textContaining('Pixel 8 · вчера, 18:47'), findsOneWidget);
      await t.tap(find.text('Сделать текущим'));
      await t.pumpAndSettle();
      expect(client.calls, contains('makeCurrent:c5'));
      await drainTimers(t);
    });

    testWidgets('image sheet has «Сохранить картинку»', (t) async {
      final client = await _pump(t);
      await t.longPress(find.byType(HistoryTile).at(1));
      await t.pumpAndSettle();
      expect(find.byType(SheetAction), findsNWidgets(5));
      await t.tap(find.text('Сохранить картинку'));
      await t.pumpAndSettle();
      expect(client.calls, contains('pull:c2'));
      await drainTimers(t);
    });

    testWidgets('delete asks for confirmation', (t) async {
      final client = await _pump(t);
      await t.longPress(_tile('Код подтверждения: 482 913'));
      await t.pumpAndSettle();
      await t.tap(find.text('Удалить у всех'));
      await t.pumpAndSettle();
      expect(find.text('Удалить у всех?'), findsOneWidget);
      await t.tap(find.text('Отмена'));
      await t.pumpAndSettle();
      expect(client.calls, isNot(contains('deleteClip:c5')));

      await t.longPress(_tile('Код подтверждения: 482 913'));
      await t.pumpAndSettle();
      await t.tap(find.text('Удалить у всех'));
      await t.pumpAndSettle();
      await t.tap(find.text('Удалить'));
      await t.pumpAndSettle();
      expect(client.calls, contains('deleteClip:c5'));
      expect(find.text('Код подтверждения: 482 913'), findsNothing);
      await drainTimers(t);
    });

    testWidgets('empty state', (t) async {
      await _pump(t, state: Samples.empty());
      expect(find.text('История пуста'), findsOneWidget);
      expect(find.textContaining('«Работа»'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
    });

    testWidgets('failed upload offers retry', (t) async {
      final h = sampleHistory();
      final failed = clipItem(
          id: 'f1',
          sender: 'MacBook Pro Ивана',
          time: sampleNow,
          text: 'draft',
          status: ClipItemStatus.uploadFailed,
          fromSelf: true);
      final client = await _pump(t, state: Samples.home(history: [failed, ...h]));
      await t.tap(find.byTooltip('Повторить'));
      await t.pump();
      await t.pump();
      expect(client.calls, contains('retryUpload:f1'));
      await drainTimers(t);
    });
  });

  group('S08 desktop', () {
    testWidgets('hover shows actions; «…» menu makes current', (t) async {
      final client = await _pump(t, size: _expanded);
      expect(find.text('Поиск по истории'), findsOneWidget);
      expect(find.byTooltip('Ещё'), findsNothing);
      await _hover(t, _tile('Код подтверждения: 482 913'));
      expect(find.byTooltip('Ещё'), findsOneWidget);
      await t.tap(find.byTooltip('Ещё'));
      await t.pumpAndSettle();
      expect(find.text('Открыть'), findsOneWidget);
      expect(find.text('Удалить у всех'), findsOneWidget);
      await t.tap(find.text('Сделать текущим'));
      await t.pumpAndSettle();
      expect(client.calls, contains('makeCurrent:c5'));
      await drainTimers(t);
    });

    testWidgets('right panel on the expanded home', (t) async {
      final client = FakeBufferClient(Samples.text());
      await pumpApp(t, inShell(Routes.home, const HomeScreen()),
          size: _expanded,
          scaffold: false,
          overrides: fakeOverrides(client: client));
      expect(find.byType(HistoryPanel), findsOneWidget);
      expect(find.descendant(
              of: find.byType(HistoryPanel), matching: find.byType(HistoryTile)),
          findsNWidgets(7));
      await _hover(t, _tile('Код подтверждения: 482 913'));
      await t.tap(find.byTooltip('Скопировать в буфер'));
      await t.pump();
      await t.pump();
      expect(client.calls, contains('pull:c5'));
      await drainTimers(t);
    });
  });

  testWidgets('full app: tapping an item opens S09', (t) async {
    await pumpFull(t, FakeBufferClient(Samples.text()),
        location: Routes.history);
    await t.tap(find.text('Код подтверждения: 482 913'));
    await t.pumpAndSettle();
    expect(find.byType(ClipViewScreen), findsOneWidget);
    expect(find.byIcon(LucideIcons.arrowLeft), findsOneWidget);
  });

  group('goldens', () {
    Widget history() => inShell(Routes.history, const HistoryScreen());

    goldenMatrix('s08_history', history,
        scaffold: false,
        overrides: () => fakeOverrides(state: Samples.text()),
        setup: decodeImages);
    goldenMatrix('s08_history_empty', history,
        scaffold: false, overrides: () => fakeOverrides(state: Samples.empty()));
    goldenMatrix('s08_history_menu', history,
        scaffold: false,
        overrides: () => fakeOverrides(state: Samples.text()), setup: (t) async {
      await decodeImages(t);
      final tile = find.byType(HistoryTile).at(1);
      if (t.view.physicalSize.width < 600) {
        await t.longPress(tile);
      } else {
        await _hover(t, tile);
        await t.tap(find.byTooltip('Ещё'));
      }
      await t.pumpAndSettle();
      await decodeImages(t);
    });
    goldenMatrix('s08_history_panel', () => inShell(Routes.home, const HomeScreen()),
        sizes: const [GoldenSize.expanded],
        scaffold: false,
        overrides: () => fakeOverrides(state: Samples.text()), setup: (t) async {
      await decodeImages(t);
      await _hover(t, find.byType(HistoryTile).at(2));
    });
  });
}
