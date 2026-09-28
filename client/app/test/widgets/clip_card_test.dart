import 'package:buffer_app/ui/widgets/checkerboard_frame.dart';
import 'package:buffer_app/ui/widgets/clip_card.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';
import '../support/golden.dart';

void main() {
  final h = sampleHistory();
  final now = sampleNow;

  testWidgets('text clip shows sender, time, size and epoch', (t) async {
    await pumpApp(t, ClipCard(item: h[0], now: now), size: const Size(700, 500));
    expect(find.text('Общий буфер'), findsOneWidget);
    expect(find.text('MacBook Pro · 2 мин назад'), findsOneWidget);
    expect(find.textContaining('E2E · эпоха 3'), findsOneWidget);
    expect(find.textContaining('симв.'), findsOneWidget);
  });

  testWidgets('image clip uses the checkerboard frame and dimensions', (t) async {
    await pumpApp(t, ClipCard(item: h[1], now: now), size: const Size(700, 500));
    expect(find.byType(CheckerboardFrame), findsOneWidget);
    expect(find.textContaining('PNG · 160×100'), findsOneWidget);
  });

  testWidgets('empty, loading and decrypt error', (t) async {
    await pumpApp(t, ClipCard(item: null, now: now));
    expect(find.text('Общий буфер пуст'), findsOneWidget);
    await pumpApp(t, ClipCard(item: null, now: now, loading: true));
    expect(find.text('Общий буфер пуст'), findsNothing);
    final bad = clipItem(
        id: 'x', sender: 'Pixel 8', time: now, text: 'x', status: ClipItemStatus.decryptFailed);
    await pumpApp(t, ClipCard(item: bad, now: now));
    expect(find.textContaining('Не удалось расшифровать'), findsOneWidget);
  });

  testWidgets('signature of a revoked device: badge and warning', (t) async {
    final item = clipItem(
        id: 'r',
        sender: 'Old laptop',
        time: now,
        text: 'hello',
        signature: SignatureStatus.revokedSender);
    await pumpApp(t, ClipCard(item: item, now: now, showSignature: true),
        size: const Size(700, 500));
    expect(find.text('Отозванное устройство'), findsOneWidget);
    expect(find.textContaining('Отправлено отозванным устройством.',
            findRichText: true),
        findsOneWidget);
    expect(find.text('Подписано'), findsNothing);
  });

  testWidgets('signature missing from a signing device: badge and warning',
      (t) async {
    final item = clipItem(
        id: 'm',
        sender: 'MacBook',
        time: now,
        text: 'hello',
        signature: SignatureStatus.missing);
    await pumpApp(t, ClipCard(item: item, now: now, showSignature: true),
        size: const Size(700, 500));
    expect(find.text('Нет подписи'), findsOneWidget);
    expect(find.textContaining('Подпись отсутствует.', findRichText: true),
        findsOneWidget);
  });

  componentGolden(
      'clip_card',
      () => Column(spacing: 12, children: [
            ClipCard(item: h[0], now: now),
            ClipCard(item: h[1], now: now, compact: true),
            ClipCard(item: h[2], now: now, highlight: true, fromCache: true),
            ClipCard(item: null, now: now, loading: true),
            ClipCard(
                item: clipItem(
                    id: 'x',
                    sender: 'Pixel 8',
                    time: now,
                    text: 'x',
                    status: ClipItemStatus.decryptFailed),
                now: now),
            ClipCard(item: null, now: now),
          ]),
      size: const Size(640, 1500));
}
