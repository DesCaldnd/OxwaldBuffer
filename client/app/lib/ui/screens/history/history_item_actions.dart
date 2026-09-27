import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../l10n/gen/app_localizations.dart';
import '../../../state/providers.dart';
import '../../routes.dart';
import '../../theme/theme.dart';
import '../../util/action_text.dart';
import '../../util/clip_text.dart';
import '../../util/format.dart';
import '../../widgets/app_dialog.dart';
import '../home/home_actions.dart' show runPull;

/// «Сегодня 14:10» / «вчера 21:03» / «23.09 12:40» for metadata lines.
String clipWhen(AppLocalizations l, DateTime t, DateTime now) {
  final local = t.toLocal();
  return switch (dayGroupOf(t, now)) {
    DayGroup.today => '${l.historyToday}, ${clockTime(t)}',
    DayGroup.yesterday => '${l.historyYesterday}, ${clockTime(t)}',
    DayGroup.earlier =>
      '${local.day.toString().padLeft(2, '0')}.${local.month.toString().padLeft(2, '0')}, ${clockTime(t)}',
  };
}

bool isImageItem(HistoryItem item) => item.kind == ClipKind.CLIP_KIND_IMAGE;

bool _usable(HistoryItem item) =>
    item.status != ClipItemStatus.decryptFailed &&
    item.status != ClipItemStatus.encrypted;

/// Copy a history item into the system clipboard (+ toast).
Future<void> copyHistoryItem(
        BuildContext context, WidgetRef ref, HistoryItem item) =>
    runPull(context, ref, item.id);

/// «Сделать текущим» (+ toast).
Future<void> makeHistoryItemCurrent(
    BuildContext context, WidgetRef ref, HistoryItem item) async {
  final r = await ref.read(clipActionsProvider.notifier).makeCurrent(item.id);
  if (context.mounted) showResultToast(context, r);
}

/// «Сохранить картинку» (+ toast).
Future<void> saveHistoryImage(
    BuildContext context, WidgetRef ref, HistoryItem item) async {
  final r = await ref.read(clipActionsProvider.notifier).saveImage(item.id);
  if (context.mounted) showResultToast(context, r);
}

/// «Удалить у всех» after a confirm dialog; true when deleted.
Future<bool> deleteHistoryItem(
    BuildContext context, WidgetRef ref, HistoryItem item) async {
  final l = context.l10n;
  final ok = await confirmAppDialog(context,
      title: l.deleteConfirmTitle,
      body: l.deleteConfirmBody,
      confirmLabel: l.delete,
      cancelLabel: l.cancel,
      danger: true,
      icon: LucideIcons.trash2);
  if (!ok || !context.mounted) return false;
  final r = await ref.read(clipActionsProvider.notifier).deleteClip(item.id);
  if (context.mounted) showResultToast(context, r);
  return r.ok;
}

/// Opens S09 for [item].
void openHistoryItem(BuildContext context, HistoryItem item) =>
    context.push(Routes.clipOf(item.id));

enum _MenuAction { copy, makeCurrent, save, open, delete }

List<(_MenuAction, IconData, String)> _entries(
        AppLocalizations l, HistoryItem item, {required bool withCopy}) =>
    [
      if (withCopy && _usable(item))
        (_MenuAction.copy, LucideIcons.download, l.historyCopy),
      if (_usable(item))
        (_MenuAction.makeCurrent, LucideIcons.upload, l.historyMakeCurrent),
      if (isImageItem(item) && _usable(item))
        (_MenuAction.save, LucideIcons.save, l.historySaveImage),
      (_MenuAction.open, LucideIcons.zoomIn, l.historyOpen),
    ];

Future<void> _run(BuildContext context, WidgetRef ref, HistoryItem item,
    _MenuAction? a) async {
  switch (a) {
    case _MenuAction.copy:
      await copyHistoryItem(context, ref, item);
    case _MenuAction.makeCurrent:
      await makeHistoryItemCurrent(context, ref, item);
    case _MenuAction.save:
      await saveHistoryImage(context, ref, item);
    case _MenuAction.open:
      openHistoryItem(context, item);
    case _MenuAction.delete:
      await deleteHistoryItem(context, ref, item);
    case null:
  }
}

/// Mobile item menu (bottom sheet): header with thumbnail and metadata,
/// Скопировать / Сделать текущим / Сохранить / Открыть / Удалить у всех.
Future<void> showHistoryItemSheet(
    BuildContext context, WidgetRef ref, HistoryItem item) async {
  final l = context.l10n;
  final now = ref.read(clockProvider)();
  final a = await showAppSheet<_MenuAction>(context, builder: (ctx) {
    final c = ctx.colors;
    final t = ctx.texts;
    final image = isImageItem(item) && item.payload != null;
    return AppSheet(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 12),
        child: Row(spacing: 12, children: [
          Container(
            width: 44,
            height: 44,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
                color: c.surface2, borderRadius: BorderRadius.circular(10)),
            child: image
                ? Image.memory(item.payload!.bytes, fit: BoxFit.cover)
                : Icon(isImageItem(item) ? LucideIcons.image : LucideIcons.type,
                    size: 18, color: c.text2),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                Text(clipPreview(l, item),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.titleSm.copyWith(fontSize: 15)),
                Text(
                    '${item.senderName} · ${clipWhen(l, item.time, now).toLowerCase()} · ${formatBytes(l, item.size)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.bodySm.copyWith(fontSize: 12, color: c.text3)),
              ],
            ),
          ),
        ]),
      ),
      for (final e in _entries(l, item, withCopy: true))
        SheetAction(
            icon: e.$2,
            label: e.$3,
            onTap: () => Navigator.of(ctx).pop(e.$1)),
      SheetAction(
          icon: LucideIcons.trash2,
          label: l.historyDeleteAll,
          danger: true,
          onTap: () => Navigator.of(ctx).pop(_MenuAction.delete)),
    ]);
  });
  if (context.mounted) await _run(context, ref, item, a);
}

/// Desktop «…» popup menu anchored to [anchor] (the tile).
Future<void> showHistoryItemMenu(BuildContext context, WidgetRef ref,
    HistoryItem item, BuildContext anchor) async {
  final l = context.l10n;
  final c = context.colors;
  final box = anchor.findRenderObject() as RenderBox?;
  final overlay =
      Overlay.of(context).context.findRenderObject() as RenderBox?;
  if (box == null || overlay == null) return;
  final topRight =
      box.localToGlobal(Offset(box.size.width - 8, box.size.height - 6),
          ancestor: overlay);
  final position = RelativeRect.fromRect(
      Rect.fromLTWH(topRight.dx - 1, topRight.dy, 1, 1),
      Offset.zero & overlay.size);
  final style = context.texts.body.copyWith(fontSize: 14);
  PopupMenuItem<_MenuAction> item0(
          _MenuAction a, IconData icon, String label, {bool danger = false}) =>
      PopupMenuItem<_MenuAction>(
        value: a,
        height: 40,
        child: Row(spacing: 10, children: [
          Icon(icon, size: 16, color: danger ? c.danger : c.text2),
          Text(label, style: style.copyWith(color: danger ? c.danger : c.text)),
        ]),
      );
  final a = await showMenu<_MenuAction>(
    context: context,
    position: position,
    color: c.surface,
    shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.md),
        side: BorderSide(color: c.border)),
    items: [
      for (final e in _entries(l, item, withCopy: false)) item0(e.$1, e.$2, e.$3),
      const PopupMenuDivider(height: 8),
      item0(_MenuAction.delete, LucideIcons.trash2, l.historyDeleteAll,
          danger: true),
    ],
  );
  if (context.mounted) await _run(context, ref, item, a);
}
