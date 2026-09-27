import 'package:buffer_app/state/clip_actions.dart';
import 'package:buffer_app/ui/widgets/action_button.dart';
import 'package:buffer_app/ui/widgets/app_spinner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/golden.dart';

Widget _pair({ActionPhase push = ActionPhase.idle, bool disabled = false, bool compact = false}) =>
    Row(spacing: 14, children: [
      Expanded(
        child: ActionButton.push(
            label: 'Вставить',
            hint: compact ? 'Отправить мой' : 'Отправить мой буфер',
            busyLabel: 'Отправка…',
            hotkey: compact ? null : '⇧⌘C',
            compact: compact,
            phase: push,
            onPressed: disabled ? null : () {}),
      ),
      Expanded(
        child: ActionButton.pull(
            label: 'Скопировать',
            hint: 'Забрать общий',
            hotkey: compact ? null : '⇧⌘V',
            compact: compact,
            onPressed: disabled ? null : () {}),
      ),
    ]);

void main() {
  testWidgets('tap calls onPressed; disabled ignores taps', (t) async {
    var taps = 0;
    await pumpApp(t, ActionButton.push(label: 'Вставить', hint: 'h', onPressed: () => taps++));
    await t.tap(find.text('Вставить'));
    expect(taps, 1);
    await pumpApp(t, const ActionButton.push(label: 'Вставить', hint: 'h'));
    await t.tap(find.text('Вставить'), warnIfMissed: false);
    expect(taps, 1);
  });

  testWidgets('busy shows spinner, busy label and ignores taps', (t) async {
    var taps = 0;
    await pumpApp(
        t,
        ActionButton.push(
            label: 'Вставить',
            hint: 'h',
            busyLabel: 'Отправка…',
            phase: ActionPhase.busy,
            onPressed: () => taps++));
    expect(find.text('Отправка…'), findsOneWidget);
    expect(find.byType(AppSpinner), findsOneWidget);
    await t.tap(find.text('Отправка…'));
    expect(taps, 0);
  });

  testWidgets('hotkey chip and sizes', (t) async {
    await pumpApp(t, _pair(), size: const Size(700, 200));
    expect(find.text('⇧⌘C'), findsOneWidget);
    expect(t.getSize(find.byType(ActionButton).first).height, 72);
    await pumpApp(t, _pair(compact: true), size: const Size(390, 200));
    await t.pumpAndSettle();
    expect(find.text('⇧⌘C'), findsNothing);
    expect(t.getSize(find.byType(ActionButton).first).height, 64);
  });

  componentGolden(
      'action_button',
      () => Column(spacing: 16, children: [
            _pair(),
            _pair(push: ActionPhase.busy),
            _pair(push: ActionPhase.success),
            _pair(disabled: true),
            SizedBox(width: 358, child: _pair(compact: true)),
          ]),
      size: const Size(600, 460));
}
