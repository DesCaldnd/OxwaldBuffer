import 'package:buffer_app/state/providers.dart';
import 'package:buffer_app/ui/screens/app_settings/pause_toast.dart';
import 'package:buffer_app/ui/util/action_text.dart';
import 'package:buffer_app/ui/widgets/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../support/golden.dart';

/// Pumps a button that runs [show] with a context under the app theme.
Future<void> _trigger(WidgetTester t, void Function(BuildContext) show,
    {GoldenSize size = GoldenSize.expanded}) async {
  await pumpApp(
      t,
      Builder(
          builder: (context) => Center(
              child: TextButton(
                  onPressed: () => show(context), child: const Text('go')))),
      size: size.size);
  await t.tap(find.text('go'));
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
}

void main() {
  group('S15 toasts', () {
    testWidgets('success result toast, hides after 2.5 s', (t) async {
      await _trigger(
          t,
          (c) => showResultToast(
              c,
              const ActionResult(ActionMessage.pushed,
                  args: {'ns': 'Семья'})));
      expect(find.text('Отправлено в «Семья»'), findsOneWidget);
      expect(find.text('Повторить'), findsNothing);
      await t.pump(const Duration(seconds: 3));
      expect(find.text('Отправлено в «Семья»'), findsNothing);
    });

    testWidgets('pulled toast', (t) async {
      await _trigger(t,
          (c) => showResultToast(c, const ActionResult(ActionMessage.pulled)));
      expect(find.text('Скопировано в буфер обмена'), findsOneWidget);
      await t.pump(const Duration(seconds: 3));
    });

    testWidgets('error with «Повторить» calls retry', (t) async {
      var retried = 0;
      await _trigger(
          t,
          (c) => showResultToast(
              c, const ActionResult.fail(ActionMessage.failed),
              onRetry: () => retried++));
      expect(find.text('Что-то пошло не так'), findsOneWidget);
      await t.tap(find.text('Повторить'));
      await t.pump();
      expect(retried, 1);
      expect(find.text('Что-то пошло не так'), findsNothing);
    });

    testWidgets('too large error text', (t) async {
      await _trigger(
          t,
          (c) => showResultToast(
              c,
              const ActionResult.fail(ActionMessage.tooLarge,
                  args: {'size': 34 * 1024 * 1024, 'max': 20 * 1024 * 1024})));
      expect(find.text('Слишком большой файл: 34 МБ (максимум 20 МБ)'),
          findsOneWidget);
      await t.pump(const Duration(seconds: 3));
    });

    testWidgets('pause with «Возобновить»', (t) async {
      var resumed = false;
      await _trigger(
          t,
          (c) => showPauseToast(c, DateTime(2026, 9, 25, 14, 48),
              onResume: () => resumed = true),
          size: GoldenSize.compact);
      expect(find.text('Синхронизация на паузе до 14:48'), findsOneWidget);
      await t.tap(find.text('Возобновить'));
      await t.pump();
      expect(resumed, isTrue);
    });

    testWidgets('a new toast replaces the visible one', (t) async {
      await _trigger(t, (c) {
        showAppToast(c, 'first');
        showAppToast(c, 'second');
      });
      expect(find.text('first'), findsNothing);
      expect(find.text('second'), findsOneWidget);
      await t.pump(const Duration(seconds: 3));
    });
  });

  group('S15 goldens', () {
    componentGolden(
        's15_toasts',
        () => const Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              spacing: 14,
              children: [
                AppToast(text: 'Отправлено в «Семья»'),
                AppToast(text: 'Скопировано в буфер обмена'),
                AppToast(
                    text: 'Получено от MacBook Pro', kind: ToastKind.info),
                AppToast(
                    text: 'MacBook Air присоединился, ключ передан',
                    kind: ToastKind.info,
                    icon: LucideIcons.monitorSmartphone),
                AppToast(
                    text: 'Слишком большой файл: 34 МБ (максимум 20 МБ)',
                    kind: ToastKind.error),
                AppToast(
                    text: 'Не удалось отправить',
                    kind: ToastKind.error,
                    icon: LucideIcons.wifiOff,
                    actionLabel: 'Повторить'),
                AppToast(
                    text: 'Синхронизация на паузе до 14:48',
                    kind: ToastKind.warning,
                    actionLabel: 'Возобновить'),
              ],
            ),
        size: const Size(520, 480));
  });
}
