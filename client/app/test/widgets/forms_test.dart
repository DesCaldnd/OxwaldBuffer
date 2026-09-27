import 'package:buffer_app/ui/widgets/app_button.dart';
import 'package:buffer_app/ui/widgets/app_note.dart';
import 'package:buffer_app/ui/widgets/app_switch.dart';
import 'package:buffer_app/ui/widgets/app_text_field.dart';
import 'package:buffer_app/ui/widgets/color_dots.dart';
import 'package:buffer_app/ui/widgets/fingerprint_box.dart';
import 'package:buffer_app/ui/widgets/segmented.dart';
import 'package:buffer_app/ui/widgets/step_indicator.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../support/golden.dart';

void main() {
  testWidgets('password field toggles visibility', (t) async {
    await pumpApp(t, const AppTextField(label: 'Пароль', password: true, initialValue: 'secret'));
    EditableText field() => t.widget<EditableText>(find.byType(EditableText));
    expect(field().obscureText, isTrue);
    await t.tap(find.byTooltip('Показать пароль'));
    await t.pump();
    expect(field().obscureText, isFalse);
  });

  testWidgets('text field shows error and forwards changes', (t) async {
    String? v;
    await pumpApp(t, AppTextField(label: 'Адрес', error: 'Сервер недоступен', onChanged: (s) => v = s));
    expect(find.text('Сервер недоступен'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'clip.home.lan');
    expect(v, 'clip.home.lan');
  });

  testWidgets('switch, segmented, color dots report changes', (t) async {
    bool? sw;
    String? seg;
    NamespaceColor? col;
    await pumpApp(
        t,
        Column(children: [
          AppSwitch(value: false, onChanged: (v) => sw = v),
          Segmented<String>(
              options: const [('a', 'Картинка'), ('b', 'Текст')],
              value: 'a',
              onChanged: (v) => seg = v),
          ColorDots(value: NamespaceColor.indigo, onChanged: (c) => col = c),
        ]));
    await t.tap(find.byType(AppSwitch));
    await t.tap(find.text('Текст'));
    await t.tap(find.bySemanticsLabel('teal'));
    expect(sw, isTrue);
    expect(seg, 'b');
    expect(col, NamespaceColor.teal);
  });

  componentGolden(
      'forms',
      () => Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 14, children: [
            const StepIndicator(labels: ['Сервер', 'Пароль'], current: 1),
            const StepIndicator(labels: ['Сервер', 'Пароль'], current: 2),
            const AppTextField(label: 'Адрес сервера', hint: 'clip.example.com:7443', mono: true,
                helper: 'или вставьте ссылку buffer://… из лога сервера'),
            const AppTextField(label: 'Название у меня', optionalLabel: 'необязательно', initialValue: 'Семья'),
            const AppTextField(label: 'Пароль', password: true, initialValue: 'secret',
                error: 'Неверный пароль или имя неймспейса'),
            const AppTextField(label: 'Адрес сервера', mono: true, initialValue: 'buffer://clip.home.lan:7443/family',
                helper: 'Отпечаток сертификата из ссылки закреплён', helperIcon: LucideIcons.shieldCheck, helperSuccess: true),
            const AppTextField(label: 'Отключено', initialValue: 'family', enabled: false),
            ColorDots(value: NamespaceColor.indigo, onChanged: (_) {}),
            Wrap(spacing: 10, runSpacing: 10, children: [
              AppButton(label: 'Войти', onPressed: () {}),
              AppButton(label: 'Скопировать', variant: AppButtonVariant.tonal, onPressed: () {}),
              AppButton(label: 'Отмена', variant: AppButtonVariant.outline, onPressed: () {}),
              AppButton(label: 'Позже', variant: AppButtonVariant.ghost, onPressed: () {}),
              AppButton(label: 'Отозвать', variant: AppButtonVariant.danger, onPressed: () {}),
              AppButton(label: 'Удалить у всех', icon: LucideIcons.trash2,
                  variant: AppButtonVariant.dangerOutline, onPressed: () {}),
              AppButton(label: 'Вход…', loading: true, onPressed: () {}),
              const AppButton(label: 'Войти · 0:42'),
            ]),
            Row(spacing: 12, children: [
              AppSwitch(value: true, onChanged: (_) {}),
              AppSwitch(value: false, onChanged: (_) {}),
              Segmented<int>(options: const [(0, 'Системная'), (1, 'Светлая'), (2, 'Тёмная')], value: 0, onChanged: (_) {}),
            ]),
            const AppNote(icon: LucideIcons.lock,
                text: 'Пароль не отправляется на сервер. Из него на устройстве вычисляются ключ входа и ключ подтверждения устройств.'),
            const FingerprintBox(label: 'SHA-256', lines: [
              'A1F3 9C0E 77B2 D41A 5E60 C3B8 0F2D 91AA',
              '4C7E 2B19 E8D0 36F5 AB02 7C4D 11E9 F0B6',
            ]),
            const FingerprintBox(dense: true, lines: ['KQ7M · 4ZTD · 9HXA · B2PN']),
          ]),
      size: const Size(520, 1100));
}
