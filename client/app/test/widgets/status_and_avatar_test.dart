import 'package:buffer_app/state/status.dart';
import 'package:buffer_app/ui/widgets/hotkey_chip.dart';
import 'package:buffer_app/ui/widgets/namespace_avatar.dart';
import 'package:buffer_app/ui/widgets/namespace_tile.dart';
import 'package:buffer_app/ui/widgets/status_pill.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';
import '../support/golden.dart';

void main() {
  testWidgets('StatusPill texts for every status', (t) async {
    await pumpApp(
        t,
        Wrap(children: [
          for (final s in UiStatus.values) StatusPill(status: s, pausedUntil: '14:30'),
        ]),
        size: const Size(800, 300));
    for (final s in [
      'Подключено · E2E',
      'Подключение…',
      'Переподключение…',
      'Нет сети',
      'Ожидание ключа',
      'Пауза до 14:30',
      'Требуется вход',
    ]) {
      expect(find.text(s), findsOneWidget, reason: s);
    }
  });

  testWidgets('icon-only pill keeps the label as semantics', (t) async {
    await pumpApp(t, const StatusPill(status: UiStatus.offline, iconOnly: true));
    expect(find.text('Нет сети'), findsNothing);
    expect(find.bySemanticsLabel('Нет сети'), findsOneWidget);
  });

  testWidgets('NamespaceTile needs-login subtitle and tap', (t) async {
    var tapped = false;
    await pumpApp(
        t,
        Column(children: [
          NamespaceTile(namespace: nsFamily, active: true, online: true),
          NamespaceTile(
              namespace: nsPersonal, needsLogin: true, onTap: () => tapped = true),
        ]));
    expect(find.text('family · clip.home.lan'), findsOneWidget);
    expect(find.text('Требуется вход'), findsOneWidget);
    await t.tap(find.text('Личное'));
    expect(tapped, isTrue);
  });

  componentGolden(
      'status_avatar_tile',
      () => Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 12, children: [
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final s in UiStatus.values) StatusPill(status: s, pausedUntil: '14:30'),
              const StatusPill(status: UiStatus.online, iconOnly: true),
              const StatusPill(status: UiStatus.offline, iconOnly: true),
            ]),
            Row(spacing: 16, children: [
              NamespaceAvatar.of(nsFamily, size: AvatarSize.large, badge: AvatarBadge.online),
              NamespaceAvatar.of(nsWork, size: AvatarSize.large, badge: AvatarBadge.offline),
              NamespaceAvatar.of(nsPersonal, size: AvatarSize.large, badge: AvatarBadge.needsLogin),
              NamespaceAvatar.of(nsFamily, active: true),
              NamespaceAvatar.of(nsWork, size: AvatarSize.small),
              const HotkeyChip('⇧⌘C'),
              const HotkeyChip('Ctrl+Shift+V'),
              const HotkeyChip('Нажмите сочетание…', recording: true),
            ]),
            SizedBox(
              width: 248,
              child: Column(children: [
                NamespaceTile(namespace: nsFamily, active: true, online: true),
                NamespaceTile(namespace: nsWork),
                NamespaceTile(namespace: nsPersonal, needsLogin: true),
              ]),
            ),
          ]),
      size: const Size(640, 400));
}
