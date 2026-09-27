import 'package:buffer_app/ui/routes.dart';
import 'package:buffer_app/ui/screens/clip_view/clip_view_screen.dart';
import 'package:buffer_app/ui/screens/home/home_screen.dart';
import 'package:buffer_app/ui/theme/theme.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fakes.dart';
import '../../support/golden.dart';
import '../home/helpers.dart';

const _compact = Size(390, 844);
const _expanded = Size(1280, 800);

/// Compact: the page itself. Wide: home in the shell with S09 opened as a
/// dialog by [_openDialog].
Widget _host(String id) => Builder(
    builder: (context) => context.isCompact
        ? ClipViewScreen(clipId: id)
        : inShell(Routes.home, const HomeScreen()));

Future<void> _openDialog(WidgetTester t, String id) async {
  if (t.view.physicalSize.width >= 600) {
    final ctx = t.element(find.byType(HomeScreen));
    showDialog<void>(
        context: ctx,
        barrierColor: Theme.of(ctx).colorScheme.scrim,
        builder: (_) => ClipViewScreen(clipId: id));
  }
  await t.pumpAndSettle();
  await decodeImages(t);
}

Future<FakeBufferClient> _pump(WidgetTester t, String id,
    {Size size = _compact, ClientState? state}) async {
  final client = FakeBufferClient(state ?? Samples.text());
  await pumpApp(t, _host(id),
      size: size, scaffold: false, overrides: fakeOverrides(client: client));
  await _openDialog(t, id);
  return client;
}

void main() {
  group('S09 compact', () {
    testWidgets('text: metadata, selectable text, copy', (t) async {
      final client = await _pump(t, 'c1');
      expect(find.text('Текст'), findsOneWidget);
      expect(find.text('От'), findsOneWidget);
      expect(find.text('MacBook Pro'), findsOneWidget);
      expect(find.text('Сегодня, 14:32'), findsOneWidget);
      expect(find.text('AES-256-GCM · эпоха 3'), findsOneWidget);
      expect(find.byType(SelectableText), findsOneWidget);
      await t.tap(find.text('Скопировать'));
      await t.pump();
      await t.pump();
      expect(client.calls, contains('pull:c1'));
      expect(find.text('Скопировано в буфер обмена'), findsOneWidget);
      await drainTimers(t);
    });

    testWidgets('delete asks for confirmation', (t) async {
      final client = await _pump(t, 'c1');
      await t.tap(find.byTooltip('Удалить у всех'));
      await t.pumpAndSettle();
      expect(find.text('Удалить у всех?'), findsOneWidget);
      await t.tap(find.text('Удалить'));
      await t.pumpAndSettle();
      expect(client.calls, contains('deleteClip:c1'));
      await drainTimers(t);
    });

    testWidgets('«…» makes current', (t) async {
      final client = await _pump(t, 'c5');
      await t.tap(find.byTooltip('Ещё'));
      await t.pumpAndSettle();
      await t.tap(find.text('Сделать текущим'));
      await t.pumpAndSettle();
      expect(client.calls, contains('makeCurrent:c5'));
      await drainTimers(t);
    });

    testWidgets('image: zoomable, save and copy', (t) async {
      final client = await _pump(t, 'c2');
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(find.textContaining('Pixel 8 · 14:10 · PNG'), findsOneWidget);
      await t.tap(find.byTooltip('Сохранить картинку'));
      await t.pump();
      await t.pump();
      expect(client.calls, contains('pull:c2'));
      await drainTimers(t);
    });

    testWidgets('missing clip', (t) async {
      await _pump(t, 'nope');
      expect(find.text('Клип больше недоступен'), findsOneWidget);
    });
  });

  group('S09 dialog', () {
    testWidgets('image dialog: zoom toggle, save, copy, delete', (t) async {
      final client = await _pump(t, 'c2', size: _expanded);
      expect(find.byType(Dialog), findsOneWidget);
      expect(find.text('Pixel 8 · сегодня, 14:10'), findsOneWidget);
      expect(find.textContaining('PNG · 160×100'), findsOneWidget);
      final viewer =
          t.widget<InteractiveViewer>(find.byType(InteractiveViewer));
      await t.tap(find.byTooltip('Масштаб'));
      await t.pump();
      expect(viewer.transformationController!.value.getMaxScaleOnAxis(), 2);

      Finder inDialog(String s) =>
          find.descendant(of: find.byType(Dialog), matching: find.text(s));
      await t.tap(inDialog('Сохранить'));
      await t.pump();
      await t.pump();
      await t.tap(inDialog('Скопировать'));
      await t.pump();
      await t.pump();
      expect(client.calls.where((c) => c == 'pull:c2'), hasLength(2));

      await t.tap(inDialog('Удалить у всех'));
      await t.pumpAndSettle();
      await t.tap(find.text('Удалить'));
      await t.pumpAndSettle();
      expect(client.calls, contains('deleteClip:c2'));
      expect(find.byType(ClipViewScreen), findsNothing);
      await drainTimers(t);
    });

    testWidgets('close button', (t) async {
      await _pump(t, 'c1', size: _expanded);
      expect(find.byType(SelectableText), findsOneWidget);
      await t.tap(find.byTooltip('Закрыть'));
      await t.pumpAndSettle();
      expect(find.byType(ClipViewScreen), findsNothing);
    });

    testWidgets('full app: /clip/:id is a dialog on desktop', (t) async {
      await pumpFull(t, FakeBufferClient(Samples.text()),
          size: _expanded, location: Routes.clipOf('c5'));
      expect(find.byType(Dialog), findsOneWidget);
      expect(find.text('Код подтверждения: 482 913'), findsWidgets);
    });
  });

  group('goldens', () {
    goldenMatrix('s09_clip_text', () => _host('c1'),
        scaffold: false,
        overrides: () => fakeOverrides(state: Samples.text()),
        setup: (t) => _openDialog(t, 'c1'));
    goldenMatrix('s09_clip_image', () => _host('c2'),
        scaffold: false,
        overrides: () => fakeOverrides(state: Samples.text()),
        setup: (t) => _openDialog(t, 'c2'));
  });
}
