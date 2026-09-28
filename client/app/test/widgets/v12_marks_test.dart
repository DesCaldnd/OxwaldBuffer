import 'package:buffer_app/ui/widgets/widgets.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';
import '../support/golden.dart';

/// Contract v1.2 marks: signature badge, secret badge / reveal, pin, and
/// their use in ClipCard / HistoryTile / DeviceTile / FileTile.
void main() {
  final now = sampleNow;

  HistoryItem secret({SignatureStatus? sig}) => clipItem(
      id: 's1',
      sender: 'Pixel 8',
      time: now.subtract(const Duration(seconds: 15)),
      text: 'hunter2-very-secret',
      sensitiveTtl: const Duration(minutes: 1),
      signature: sig);

  group('SignatureBadge', () {
    testWidgets('labels and explanation tooltips', (t) async {
      await pumpApp(
          t,
          const Column(children: [
            SignatureBadge(SignatureStatus.verified),
            SignatureBadge(SignatureStatus.unverified),
            SignatureBadge(SignatureStatus.invalid),
            SignatureBadge(SignatureStatus.invalid, iconOnly: true),
          ]));
      expect(find.text('Подписано'), findsOneWidget);
      expect(find.text('Без подписи'), findsOneWidget);
      expect(find.text('Подпись неверна'), findsOneWidget);
      expect(find.byTooltip(RegExp('содержимое не менялось').pattern),
          findsNothing);
      final tips = t.widgetList<Tooltip>(find.byType(Tooltip)).toList();
      expect(tips, hasLength(4));
      expect(tips[0].message, contains('проверена'));
      expect(tips[2].message, contains('подменено'));
      expect(find.bySemanticsLabel('Подпись неверна'), findsWidgets);
    });
  });

  group('SecretReveal', () {
    testWidgets('blurred until tapped, can be hidden again', (t) async {
      await pumpApp(t, const SecretReveal(child: Text('pa55word')));
      expect(find.byType(ImageFiltered), findsOneWidget);
      expect(find.text('Нажмите, чтобы показать'), findsOneWidget);
      // Hidden text is not exposed to accessibility.
      expect(find.bySemanticsLabel('pa55word'), findsNothing);
      await t.tap(find.text('Нажмите, чтобы показать'));
      await t.pump();
      expect(find.byType(ImageFiltered), findsNothing);
      expect(find.text('pa55word'), findsOneWidget);
      await t.tap(find.text('Скрыть'));
      await t.pump();
      expect(find.byType(ImageFiltered), findsOneWidget);
    });
  });

  testWidgets('SecretBadge shows the time left', (t) async {
    await pumpApp(
        t,
        const Column(children: [
          SecretBadge(left: Duration(seconds: 45)),
          SecretBadge(left: Duration(minutes: 5)),
          SecretBadge(),
        ]));
    expect(find.text('Секрет · 45 с'), findsOneWidget);
    expect(find.text('Секрет · 5 мин'), findsOneWidget);
    expect(find.text('Секрет'), findsOneWidget);
  });

  group('ClipCard', () {
    testWidgets('secret clip: badge with expiry, blurred, no chips',
        (t) async {
      await pumpApp(t, ClipCard(item: secret(), now: now),
          size: const Size(700, 500));
      expect(find.text('Секрет · 45 с'), findsOneWidget);
      expect(find.byType(SecretReveal), findsOneWidget);
      expect(find.byType(TextActionChips), findsNothing);
    });

    testWidgets('pinned mark, signature badge only when asked, «…»',
        (t) async {
      final item = clipItem(
          id: 'p',
          sender: 'Pixel 8',
          time: now,
          text: 'x',
          pinned: true,
          signature: SignatureStatus.verified);
      var more = 0;
      await pumpApp(t, ClipCard(item: item, now: now, onMore: () => more++),
          size: const Size(700, 500));
      expect(find.byType(PinnedMark), findsOneWidget);
      expect(find.text('Подписано'), findsNothing);
      await t.tap(find.byTooltip('Ещё'));
      expect(more, 1);
      await pumpApp(t, ClipCard(item: item, now: now, showSignature: true),
          size: const Size(700, 500));
      expect(find.text('Подписано'), findsOneWidget);
      expect(find.byTooltip('Ещё'), findsNothing);
    });

    testWidgets('invalid signature: warning banner', (t) async {
      final item = clipItem(
          id: 'b',
          sender: 'Pixel 8',
          time: now,
          text: 'x',
          signature: SignatureStatus.invalid);
      await pumpApp(t, ClipCard(item: item, now: now, showSignature: true),
          size: const Size(700, 600));
      expect(find.text('Подпись недействительна.', findRichText: true),
          findsNothing);
      expect(find.textContaining('Подпись недействительна.', findRichText: true),
          findsOneWidget);
    });
  });

  group('HistoryTile', () {
    testWidgets('secret: masked preview, lock, badge', (t) async {
      await pumpApp(t, HistoryTile(item: secret()));
      expect(find.text('Секретный клип · ••••••'), findsOneWidget);
      expect(find.textContaining('hunter2'), findsNothing);
      expect(find.text('Секрет'), findsOneWidget);
    });

    testWidgets('pinned mark and signature glyph', (t) async {
      final item = clipItem(
          id: 'p',
          sender: 'Pixel 8',
          time: now,
          text: 'x',
          pinned: true,
          signature: SignatureStatus.invalid);
      await pumpApp(t, HistoryTile(item: item, showSignature: true));
      expect(find.byType(PinnedMark), findsOneWidget);
      expect(find.byType(SignatureBadge), findsOneWidget);
      await pumpApp(t, HistoryTile(item: item));
      expect(find.byType(SignatureBadge), findsNothing);
    });
  });

  testWidgets('DeviceTile signing line', (t) async {
    DeviceView d(DeviceSigningStatus s) => DeviceView(
        info: DeviceInfo(deviceId: 'x$s', displayName: 'Pixel', online: true),
        isSelf: false,
        proofValid: true,
        fingerprint: 'AAAA',
        signing: s);
    await pumpApp(
        t,
        Column(children: [
          for (final s in DeviceSigningStatus.values)
            DeviceTile(device: d(s), now: now, showSigning: true),
          DeviceTile(device: d(DeviceSigningStatus.verified), now: now),
        ]));
    expect(find.text('Подпись: ключ подтверждён'), findsOneWidget);
    expect(find.text('Подпись: нет (версия до 1.4)'), findsOneWidget);
    expect(find.text('Ключ подписи не подтверждён паролем'), findsOneWidget);
    expect(find.text('Подпись: сейчас не проверить'), findsOneWidget);
  });

  group('FileTile', () {
    FileItem file({SignatureStatus? sig, FileTransfer? transfer,
            FileItemStatus status = FileItemStatus.available}) =>
        FileItem(
          info: FileInfo(
              header: FileHeader(
                  fileId: 'f1', plaintextSize: Int64(4096), epoch: 3),
              receivedAt: Timestamp.fromDateTime(sampleNow.toUtc()),
              senderDisplayName: 'Pixel 8'),
          status: status,
          meta: const FileMeta(name: 'report.pdf', mime: 'application/pdf'),
          transfer: transfer,
          signature: sig,
        );

    testWidgets('signature glyph when asked', (t) async {
      await pumpApp(
          t,
          FileTile(
              item: file(sig: SignatureStatus.verified),
              now: now,
              selfLabel: 'Этот компьютер',
              showSignature: true));
      expect(find.byType(SignatureBadge), findsOneWidget);
    });

    testWidgets('interrupted upload: «продолжится автоматически»',
        (t) async {
      final item = file(
          status: FileItemStatus.uploading,
          transfer: const FileTransfer(
              direction: TransferDirection.upload,
              phase: TransferPhase.waitingForNetwork,
              bytesDone: 1024,
              totalBytes: 4096));
      await pumpApp(
          t,
          FileTile(
              item: item,
              now: now,
              selfLabel: 'Этот компьютер',
              uploadResume: true));
      expect(find.textContaining('продолжится автоматически'), findsOneWidget);
      await pumpApp(t,
          FileTile(item: item, now: now, selfLabel: 'Этот компьютер'));
      expect(find.textContaining('продолжится при подключении'),
          findsOneWidget);
    });
  });

  componentGolden(
      'v12_marks',
      () => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              const Wrap(spacing: 8, runSpacing: 8, children: [
                SignatureBadge(SignatureStatus.verified),
                SignatureBadge(SignatureStatus.unverified),
                SignatureBadge(SignatureStatus.invalid),
                SecretBadge(left: Duration(seconds: 45)),
                PinnedMark(),
              ]),
              ClipCard(item: secret(sig: SignatureStatus.verified), now: now,
                  showSignature: true),
              ClipCard(
                  item: clipItem(
                      id: 'b',
                      sender: 'ThinkPad',
                      time: now,
                      text: 'rm -rf / --no-preserve-root',
                      pinned: true,
                      signature: SignatureStatus.invalid),
                  now: now,
                  showSignature: true,
                  onMore: () {}),
              HistoryTile(item: secret(), showSignature: true),
              HistoryTile(
                  item: clipItem(
                      id: 'p',
                      sender: 'Pixel 8',
                      time: now,
                      text: 'Wi-Fi: guest / 12345678',
                      pinned: true,
                      signature: SignatureStatus.verified),
                  showSignature: true),
            ],
          ),
      size: const Size(640, 900));
}
