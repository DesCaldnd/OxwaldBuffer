import 'package:buffer_app/ui/widgets/device_tile.dart';
import 'package:buffer_app/ui/widgets/history_tile.dart';
import 'package:buffer_app/ui/widgets/settings_group.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';
import '../support/golden.dart';

void main() {
  final h = sampleHistory();

  testWidgets('HistoryTile: preview, meta, current badge, copy', (t) async {
    var copied = false;
    await pumpApp(
        t,
        HistoryTile(
            item: h[0],
            current: true,
            alwaysShowActions: true,
            onCopy: () => copied = true));
    expect(find.textContaining('Привет! Вот адрес'), findsOneWidget);
    expect(find.text('MacBook Pro · 14:32'), findsOneWidget);
    expect(find.text('Сейчас в общем'), findsOneWidget);
    await t.tap(find.byTooltip('Скопировать в буфер'));
    expect(copied, isTrue);
  });

  testWidgets('HistoryTile: image dims and failed retry', (t) async {
    var retried = false;
    final failed = clipItem(
        id: 'f', sender: 'me', time: sampleNow, text: 'draft', status: ClipItemStatus.uploadFailed);
    await pumpApp(
        t,
        Column(children: [
          HistoryTile(item: h[1]),
          HistoryTile(item: failed, onRetry: () => retried = true),
        ]));
    expect(find.text('Изображение · 160×100'), findsOneWidget);
    expect(find.text('Не отправлено'), findsOneWidget);
    await t.tap(find.byTooltip('Повторить'));
    expect(retried, isTrue);
  });

  testWidgets('DeviceTile: this device, offline, unverified', (t) async {
    final d = sampleDevices(unverified: true);
    await pumpApp(
        t,
        SettingsGroup(children: [
          for (final x in d) DeviceTile(device: x, now: sampleNow, onMore: () {}),
        ]),
        size: const Size(500, 700));
    expect(find.text('Это устройство'), findsOneWidget);
    expect(find.text('был 3 ч назад'), findsOneWidget);
    expect(find.text('Не подтверждено паролем'), findsOneWidget);
    expect(find.text('KQ7M · 4ZTD · 9HXA · B2PN'), findsOneWidget);
    // No menu for this device.
    expect(find.byTooltip('Ещё'), findsNWidgets(4));
  });

  componentGolden(
      'history_tile',
      () => SizedBox(
            width: 320,
            child: Column(children: [
              HistoryTile(item: h[0], current: true),
              HistoryTile(item: h[1], forceHover: true, onCopy: () {}, onMore: () {}),
              HistoryTile(item: h[2].copyWith(status: ClipItemStatus.uploading)),
              HistoryTile(
                  item: h[4].copyWith(status: ClipItemStatus.uploadFailed),
                  onRetry: () {}),
              HistoryTile(item: h[3]),
              HistoryTile(item: h[5], alwaysShowActions: true, onCopy: () {}),
            ]),
          ),
      size: const Size(360, 460));

  componentGolden(
      'device_tile',
      () => SettingsGroup(children: [
            for (final x in sampleDevices(unverified: true))
              DeviceTile(device: x, now: sampleNow, onMore: () {}),
          ]),
      size: const Size(520, 480));
}
