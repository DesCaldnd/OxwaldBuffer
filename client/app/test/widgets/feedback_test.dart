import 'package:buffer_app/ui/widgets/app_banner.dart';
import 'package:buffer_app/ui/widgets/app_button.dart';
import 'package:buffer_app/ui/widgets/app_dialog.dart';
import 'package:buffer_app/ui/widgets/app_toast.dart';
import 'package:buffer_app/ui/widgets/checkerboard_frame.dart';
import 'package:buffer_app/ui/widgets/empty_state.dart';
import 'package:buffer_app/ui/widgets/settings_group.dart';
import 'package:buffer_app/ui/widgets/settings_row.dart';
import 'package:buffer_app/ui/widgets/app_switch.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../support/fakes.dart';
import '../support/golden.dart';

Widget _opener(bool Function(bool) record) => Builder(
    builder: (context) => AppButton(
        label: 'open',
        onPressed: () async => record(await confirmAppDialog(context,
            title: 'Удалить у всех?',
            body: 'Клип исчезнет из истории на всех устройствах неймспейса.',
            confirmLabel: 'Удалить',
            cancelLabel: 'Отмена',
            danger: true))));

void main() {
  testWidgets('toast appears and hides after 2.5 s', (t) async {
    await pumpApp(
        t,
        Builder(
            builder: (c) => AppButton(
                label: 'go', onPressed: () => showAppToast(c, 'Скопировано в буфер обмена'))));
    await t.tap(find.text('go'));
    await t.pump();
    expect(find.text('Скопировано в буфер обмена'), findsOneWidget);
    await t.pump(const Duration(seconds: 3));
    expect(find.text('Скопировано в буфер обмена'), findsNothing);
  });

  testWidgets('confirm dialog: desktop dialog resolves true', (t) async {
    bool? result;
    await pumpApp(t, _opener((v) => result = v), size: const Size(1280, 800));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
    await t.tap(find.text('Удалить'));
    await t.pumpAndSettle();
    expect(result, isTrue);
  });

  testWidgets('confirm dialog: compact bottom sheet resolves false', (t) async {
    bool? result;
    await pumpApp(t, _opener((v) => result = v));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(find.byType(BottomSheet), findsOneWidget);
    await t.tap(find.text('Отмена'));
    await t.pumpAndSettle();
    expect(result, isFalse);
  });

  goldenMatrix('component_dialog', () => _opener((_) => true), setup: (t) async {
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
  });

  componentGolden(
      'feedback',
      () => Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 12, children: [
            const AppBanner(
                tone: BannerTone.warning,
                icon: LucideIcons.wifiOff,
                title: 'Нет соединения.',
                text: '«Вставить» отправит клип, когда связь появится.'),
            AppBanner(
                tone: BannerTone.danger,
                icon: LucideIcons.server,
                title: 'Сервер недоступен.',
                text: 'Проверьте адрес и порт.',
                actionLabel: 'Повторить',
                onAction: () {}),
            const AppBanner(tone: BannerTone.info, icon: LucideIcons.info, text: 'Клип в очереди на отправку'),
            const AppToast(text: 'Отправлено в «Семья»'),
            const AppToast(text: 'Получено от MacBook Pro', kind: ToastKind.info),
            AppToast(text: 'Не удалось отправить', kind: ToastKind.error, actionLabel: 'Повторить', onAction: () {}),
            SettingsGroup(title: 'Синхронизация', children: [
              SettingsRow(
                  icon: LucideIcons.upload,
                  title: 'Автоотправка при копировании',
                  subtitle: 'Всё, что вы копируете (⌘C), уходит в общий буфер',
                  trailing: AppSwitch(value: true, onChanged: (_) {})),
              const SettingsRow(title: 'Название', trailing: SettingsValue('Семья')),
              const SettingsRow(title: 'Сервер', subtitle: 'clip.home.lan:7443', monoSubtitle: true),
              const SettingsRow(
                  icon: LucideIcons.trash2,
                  danger: true,
                  title: 'Удалить неймспейс с устройства',
                  subtitle: 'Стирает ключи, токены и кэш истории'),
            ]),
            Row(spacing: 12, children: [
              Expanded(child: CheckerboardFrame.image(tealPng, height: 120)),
              Expanded(child: CheckerboardFrame.image(sunsetPng, height: 120)),
            ]),
            const EmptyState(icon: LucideIcons.history, title: 'История пуста',
                body: 'Здесь появятся клипы, которые отправляют участники «Работа».'),
            const EmptyState(icon: LucideIcons.keyRound, warning: true, title: 'Ждём ключ шифрования'),
          ]),
      size: const Size(560, 1250));
}
