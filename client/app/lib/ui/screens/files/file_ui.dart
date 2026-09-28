import 'dart:io' as io;

import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../l10n/gen/app_localizations.dart';
import '../../../state/providers.dart';
import '../../theme/theme.dart';
import '../../util/action_text.dart';
import '../../util/format.dart';
import '../../widgets/widgets.dart';
import 'file_details.dart';

/// Shared helpers of the files screens (S16–S19).

/// Toast for a file action result (null = nothing to say).
void showFileResult(BuildContext context, ActionResult? r) {
  if (r == null || !context.mounted) return;
  showResultToast(context, r);
}

/// «Этот компьютер» / «Этот телефон».
String selfLabel(BuildContext context, WidgetRef ref) =>
    ref.watch(platformServicesProvider).isDesktop
    ? context.l10n.thisDevice
    : context.l10n.filesThisPhone;

/// «7 дней» from the server TTL (null when unknown).
String? ttlText(AppLocalizations l, Duration ttl) {
  if (ttl <= Duration.zero) return null;
  final days = ttl.inHours < 24 ? 1 : (ttl.inHours + 23) ~/ 24;
  return l.daysCount(days);
}

/// Day group caption: «Сегодня», «Вчера», «Пн, 21 сентября».
String fileDayLabel(AppLocalizations l, DateTime t, DateTime now) {
  switch (dayGroupOf(t, now)) {
    case DayGroup.today:
      return l.historyToday;
    case DayGroup.yesterday:
      return l.historyYesterday;
    case DayGroup.earlier:
      final s = DateFormat('EE, d MMMM', l.localeName).format(t.toLocal());
      return s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
  }
}

/// `~/Downloads/Buffer` (home abbreviated).
String displayPath(String path) {
  final home =
      io.Platform.environment['HOME'] ?? io.Platform.environment['USERPROFILE'];
  if (home != null && home.length > 1 && path.startsWith(home)) {
    return '~${path.substring(home.length)}';
  }
  return path;
}

/// Groups [items] by local day (feed order kept inside a group).
List<(DateTime, List<FileItem>)> groupFilesByDay(List<FileItem> items) {
  final out = <(DateTime, List<FileItem>)>[];
  for (final i in items) {
    final d = DateUtils.dateOnly(i.time.toLocal());
    if (out.isEmpty || out.last.$1 != d) {
      out.add((d, [i]));
    } else {
      out.last.$2.add(i);
    }
  }
  return out;
}

/// «Удалить у всех» with confirmation (+ toast); true when deleted.
Future<bool> confirmDeleteFile(
  BuildContext context,
  WidgetRef ref,
  FileItem item,
) => confirmDeleteWith(
  context,
  ref.read(fileActionsProvider),
  ref.read(activeNamespaceProvider)?.label ?? '',
  item,
);

/// [confirmDeleteFile] without a live `ref` (callers that close first).
Future<bool> confirmDeleteWith(
  BuildContext context,
  FileActions actions,
  String ns,
  FileItem item,
) async {
  final l = context.l10n;
  final ok = await confirmAppDialog(
    context,
    title: l.filesDeleteTitle(item.name ?? l.filesNoKeyName),
    body: l.filesDeleteBody(ns),
    confirmLabel: l.filesActionDelete,
    cancelLabel: l.cancel,
    danger: true,
    icon: LucideIcons.trash2,
  );
  if (!ok || !context.mounted) return false;
  final r = await actions.delete(item.id);
  if (context.mounted) showResultToast(context, r);
  return r.ok;
}

/// Warning before opening a received file that can run code
/// ([isRiskyToOpen]); true when the user chose to open it anyway.
Future<bool> confirmRiskyOpen(BuildContext context, String name) {
  if (!context.mounted) return Future.value(false);
  final l = context.l10n;
  return confirmAppDialog(
    context,
    title: l.filesRiskyTitle,
    body: l.filesRiskyBody(name),
    confirmLabel: l.filesRiskyOpen,
    cancelLabel: l.cancel,
    danger: true,
    icon: LucideIcons.shieldAlert,
  );
}

/// «Открыть» with the [confirmRiskyOpen] warning (+ toast).
Future<void> openFile(BuildContext context, FileActions actions, FileItem item) =>
    runFileAction(
      context,
      () => actions.open(
        item,
        confirmRisky: (name) => confirmRiskyOpen(context, name),
      ),
    );

/// Runs a file action and shows its toast.
Future<void> runFileAction(
  BuildContext context,
  Future<ActionResult?> Function() action,
) async {
  final r = await action();
  if (context.mounted) showFileResult(context, r);
}

/// «Отправить файл»: picker → uploads (+ toast).
Future<void> sendFiles(BuildContext context, WidgetRef ref) =>
    runFileAction(context, () => ref.read(fileActionsProvider).pickAndUpload());

enum _FileMenu { details, downloadTo, reveal, delete, remove }

/// Desktop `…` menu of a file tile: Подробности, Скачать в…, Показать в
/// папке, Удалить у всех (expired: Убрать из списка).
Future<void> showFileMenu(
  BuildContext context,
  WidgetRef ref,
  FileItem item,
  BuildContext anchor,
) async {
  final l = context.l10n;
  final c = context.colors;
  final box = anchor.findRenderObject() as RenderBox?;
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
  if (box == null || overlay == null) return;
  final at = box.localToGlobal(
    Offset(box.size.width, box.size.height),
    ancestor: overlay,
  );
  final saved = savedPathOf(item, ref.read(downloadedFilesProvider));
  final canReveal = ref.read(platformServicesProvider).fileSystem.canReveal;
  final style = context.texts.body.copyWith(fontSize: 14);
  PopupMenuItem<_FileMenu> entry(
    _FileMenu v,
    IconData icon,
    String label, {
    bool danger = false,
  }) => PopupMenuItem<_FileMenu>(
    value: v,
    height: 40,
    child: Row(
      spacing: 10,
      children: [
        Icon(icon, size: 16, color: danger ? c.danger : c.text2),
        Text(label, style: style.copyWith(color: danger ? c.danger : c.text)),
      ],
    ),
  );
  final expired = item.status == FileItemStatus.expired;
  final a = await showMenu<_FileMenu>(
    context: context,
    position: RelativeRect.fromRect(
      Rect.fromLTWH(at.dx - 1, at.dy, 1, 1),
      Offset.zero & overlay.size,
    ),
    color: c.surface,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(Radii.md),
      side: BorderSide(color: c.border),
    ),
    items: [
      entry(_FileMenu.details, LucideIcons.info, l.filesActionDetails),
      if (item.canDownload)
        entry(
          _FileMenu.downloadTo,
          LucideIcons.folderInput,
          l.filesActionDownloadTo,
        ),
      if (saved != null && canReveal)
        entry(_FileMenu.reveal, LucideIcons.folder, l.filesActionReveal),
      const PopupMenuDivider(height: 8),
      expired
          ? entry(_FileMenu.remove, LucideIcons.x, l.filesActionRemove)
          : entry(
              _FileMenu.delete,
              LucideIcons.trash2,
              l.filesActionDelete,
              danger: true,
            ),
    ],
  );
  if (!context.mounted) return;
  final actions = ref.read(fileActionsProvider);
  switch (a) {
    case _FileMenu.details:
      await FileDetails.show(context, item.id);
    case _FileMenu.downloadTo:
      await runFileAction(context, () => actions.download(item, choose: true));
    case _FileMenu.reveal:
      await runFileAction(context, () => actions.reveal(item));
    case _FileMenu.delete:
      await confirmDeleteFile(context, ref, item);
    case _FileMenu.remove:
      await actions.delete(item.id);
    case null:
  }
}
