import 'package:buffer_app/platform/platform_services.dart';
import 'package:buffer_app/state/providers.dart';
import 'package:buffer_app/ui/routes.dart';
import 'package:buffer_app/ui/screens/home/home_screen.dart';
import 'package:buffer_app/ui/widgets/widgets.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../desktop/desktop_fakes.dart';
import '../../support/fakes.dart';
import '../../support/golden.dart';
import '../home/helpers.dart';

/// S15 for files: toasts and system notifications.
void main() {
  componentGolden(
      's15_file_toasts',
      () => const Column(spacing: 12, children: [
            AppToast(
                text: 'Pixel 8 поделился файлом report.pdf',
                kind: ToastKind.info,
                icon: LucideIcons.files,
                actionLabel: 'Скачать'),
            AppToast(
                text: 'Pixel 8 поделился 3 файлами',
                kind: ToastKind.info,
                icon: LucideIcons.files,
                actionLabel: 'Открыть'),
            AppToast(text: 'Файл отправлен в «Семья»'),
            AppToast(text: 'Скачано: report.pdf', actionLabel: 'Открыть'),
            AppToast(
                text: 'Загрузка прервана — продолжится при подключении',
                kind: ToastKind.warning,
                icon: LucideIcons.wifiOff),
            AppToast(
                text: 'Слишком большой файл: 1,4 ГБ (максимум 100 МБ)',
                kind: ToastKind.error),
            AppToast(text: 'Файл удалён у всех'),
          ]),
      size: const Size(520, 480));

  late FakeBufferFiles files;
  late FakeWindow window;
  late RecordingNotifications notes;

  Future<void> pump(WidgetTester t, {AppSettings? settings}) async {
    files = FakeBufferFiles(clock: () => sampleNow);
    window = FakeWindow();
    notes = RecordingNotifications();
    final p = PlatformServices(
      clipboard: MemoryClipboard(),
      watcher: NoopClipboardWatcher(),
      hotkeys: NoopHotkeys(),
      tray: NoopTray(),
      window: window,
      notifications: notes,
      autostart: NoopAutostart(),
      files: NoopFileSaver(),
      isDesktop: true,
      isMac: true,
    );
    await pumpApp(t, inShell(Routes.home, const HomeScreen()),
        size: GoldenSize.expanded.size,
        scaffold: false,
        overrides: fakeOverrides(
            client: FakeBufferClient(Samples.text(), sampleDevice, files),
            platform: p,
            settings: settings ?? const AppSettings()));
  }

  testWidgets('new file → toast with «Скачать»; several merge', (t) async {
    await pump(t);
    files.addRemote('report.pdf', [1], notify: true);
    await t.pump();
    await t.pump();
    expect(find.text('Pixel 8 поделился файлом report.pdf'), findsOneWidget);
    expect(find.text('Скачать'), findsOneWidget);
    files.addRemote('b.jpg', [1], notify: true);
    await t.pump();
    await t.pump();
    expect(find.text('Pixel 8 поделился 2 файлами'), findsOneWidget);
    expect(notes.shown, isEmpty); // window visible
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('hidden window → system notification', (t) async {
    await pump(t);
    window.visible = false;
    files.addRemote('report.pdf', List.filled(10, 0), notify: true);
    await t.pump();
    await t.pump();
    await t.pump();
    expect(notes.shown, [('Семья', 'Pixel 8 поделился файлом report.pdf · 10 Б')]);
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('«Уведомлять о новых файлах» off → silent', (t) async {
    await pump(t, settings: const AppSettings(notifyFiles: false));
    window.visible = false;
    files.addRemote('report.pdf', [1], notify: true);
    await t.pump();
    await t.pump();
    expect(find.textContaining('поделился'), findsNothing);
    expect(notes.shown, isEmpty);
  });

  testWidgets('download finished → «Скачано» + «Открыть»', (t) async {
    await pump(t);
    final item = files.addRemote('r.pdf', [1]);
    await t.pump();
    files.download(item.id).ignore();
    await t.pump();
    await t.pump();
    expect(find.text('Скачано: r.pdf'), findsOneWidget);
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('interrupted transfer → paused toast', (t) async {
    await pump(t);
    final item = files.addRemote('r.pdf', [1]);
    await t.pump();
    files.update((s) => s.copyWith(items: [
          item.copyWith(
              transfer: const FileTransfer(
                  direction: TransferDirection.download,
                  phase: TransferPhase.waitingForNetwork,
                  bytesDone: 0,
                  totalBytes: 1))
        ]));
    await t.pump();
    await t.pump();
    expect(find.text('Загрузка прервана — продолжится при подключении'),
        findsOneWidget);
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('download folder from settings is applied', (t) async {
    await pump(t, settings: const AppSettings(downloadDirectory: '/custom'));
    await t.pump();
    expect(files.defaultDirectory, '/custom');
  });

  testWidgets('server disk full → «На сервере закончилось место»', (t) async {
    await pump(t);
    files.emitEvent(const FileTransferFailedEvent(
        'f1', TransferDirection.upload, FileStorageFullException()));
    await t.pump();
    await t.pump();
    expect(find.text('На сервере закончилось место'), findsOneWidget);
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('4 GiB limit in the too-large toast reads «4 ГБ»', (t) async {
    await pump(t);
    files.emitEvent(const FileTransferFailedEvent('f2',
        TransferDirection.upload, FileTooLargeException(5 << 30, 4 << 30)));
    await t.pump();
    await t.pump();
    expect(find.text('Слишком большой файл: 5 ГБ (максимум 4 ГБ)'),
        findsOneWidget);
    await t.pump(const Duration(seconds: 6));
  });
}
