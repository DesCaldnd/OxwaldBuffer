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
import '../../util/sized_image.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/text_action_chips.dart';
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

/// «Закрепить» / «Открепить» (+ toast; «не больше N» on TOO_MANY_PINNED).
Future<void> toggleHistoryItemPin(
    BuildContext context, WidgetRef ref, HistoryItem item) async {
  final r =
      await ref.read(clipActionsProvider.notifier).pin(item.id, !item.pinned);
  if (context.mounted) showResultToast(context, r);
}

/// Pin entry of a menu: icon + label for [item] (null when pinning is off
/// or the clip is not on the server yet).
(IconData, String)? pinEntryOf(
        AppLocalizations l, HistoryItem item, SessionFeatures f) =>
    !f.pinning ||
            item.status == ClipItemStatus.uploading ||
            item.status == ClipItemStatus.uploadFailed
        ? null
        : (item.pinned
            ? (LucideIcons.pinOff, l.unpinAction)
            : (LucideIcons.pin, l.pinAction));

/// Opens S09 for [item].
void openHistoryItem(BuildContext context, HistoryItem item) =>
    context.push(Routes.clipOf(item.id));

enum _MenuAction { copy, makeCurrent, pin, save, open, delete, text }

/// A menu entry; [spec] for text actions (open link, call, copy code…).
typedef _Entry = (_MenuAction, IconData, String, TextActionChipSpec?);

/// Link / phone / code actions of a ready text item.
List<TextActionChipSpec> historyTextActions(
    AppLocalizations l, HistoryItem item, {required bool canCall}) {
  if (!_usable(item) || isImageItem(item)) return const [];
  final text = clipPlainText(item);
  if (text == null) return const [];
  return textActionChipSpecs(l, cachedTextActions(text), canCall: canCall);
}

bool _canCall(WidgetRef ref) {
  final p = ref.read(platformServicesProvider);
  return !p.isDesktop || p.isMac;
}

List<_Entry> _entries(AppLocalizations l, HistoryItem item,
    {required bool withCopy,
    required bool canCall,
    required SessionFeatures features}) {
  final pin = pinEntryOf(l, item, features);
  return [
    if (withCopy && _usable(item))
      (_MenuAction.copy, LucideIcons.download, l.historyCopy, null),
    // Secret clips: no link / code actions from hidden content.
    if (!item.isSensitive)
      for (final s in historyTextActions(l, item, canCall: canCall))
        (_MenuAction.text, s.icon, s.label, s),
    if (pin != null) (_MenuAction.pin, pin.$1, pin.$2, null),
    if (_usable(item))
      (_MenuAction.makeCurrent, LucideIcons.upload, l.historyMakeCurrent, null),
    // Secret clips are never written to disk.
    if (isImageItem(item) && _usable(item) && !item.isSensitive)
      (_MenuAction.save, LucideIcons.save, l.historySaveImage, null),
    (_MenuAction.open, LucideIcons.zoomIn, l.historyOpen, null),
  ];
}

Future<void> _run(BuildContext context, WidgetRef ref, HistoryItem item,
    _Entry? e) async {
  switch (e?.$1) {
    case _MenuAction.copy:
      await copyHistoryItem(context, ref, item);
    case _MenuAction.makeCurrent:
      await makeHistoryItemCurrent(context, ref, item);
    case _MenuAction.pin:
      await toggleHistoryItemPin(context, ref, item);
    case _MenuAction.save:
      await saveHistoryImage(context, ref, item);
    case _MenuAction.open:
      openHistoryItem(context, item);
    case _MenuAction.delete:
      await deleteHistoryItem(context, ref, item);
    case _MenuAction.text:
      await runTextActionChip(context, ref, e!.$4!);
    case null:
  }
}

const _Entry _deleteEntry = (_MenuAction.delete, LucideIcons.trash2, '', null);

/// Mobile item menu (bottom sheet): header with thumbnail and metadata,
/// Скопировать / Сделать текущим / Сохранить / Открыть / Удалить у всех.
Future<void> showHistoryItemSheet(
    BuildContext context, WidgetRef ref, HistoryItem item) async {
  final l = context.l10n;
  final now = ref.read(clockProvider)();
  final canCall = _canCall(ref);
  final features = ref.read(featuresProvider);
  final a = await showAppSheet<_Entry>(context, builder: (ctx) {
    final c = ctx.colors;
    final t = ctx.texts;
    final image =
        isImageItem(item) && item.payload != null && !item.isSensitive;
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
                ? Image(
                    image: sizedMemoryImage(item.payload!.bytes,
                        width: 44,
                        height: 44,
                        devicePixelRatio: MediaQuery.devicePixelRatioOf(ctx),
                        cover: true),
                    fit: BoxFit.cover)
                : Icon(
                    item.isSensitive
                        ? LucideIcons.lockKeyhole
                        : (isImageItem(item)
                            ? LucideIcons.image
                            : LucideIcons.type),
                    size: 18,
                    color: c.text2),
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
      for (final e in _entries(l, item,
          withCopy: true, canCall: canCall, features: features))
        SheetAction(
            icon: e.$2, label: e.$3, onTap: () => Navigator.of(ctx).pop(e)),
      SheetAction(
          icon: LucideIcons.trash2,
          label: l.historyDeleteAll,
          danger: true,
          onTap: () => Navigator.of(ctx).pop(_deleteEntry)),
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
  PopupMenuItem<_Entry> item0(_Entry e, {bool danger = false}) {
    final (_, icon, label, _) = e;
    return PopupMenuItem<_Entry>(
        value: e,
        height: 40,
        child: Row(spacing: 10, children: [
          Icon(icon, size: 16, color: danger ? c.danger : c.text2),
          Flexible(
            child: Text(label,
                overflow: TextOverflow.ellipsis,
                style: style.copyWith(color: danger ? c.danger : c.text)),
          ),
        ]),
      );
  }

  final canCall = _canCall(ref);
  final a = await showMenu<_Entry>(
    context: context,
    position: position,
    color: c.surface,
    shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.md),
        side: BorderSide(color: c.border)),
    items: [
      for (final e in _entries(l, item,
          withCopy: false,
          canCall: canCall,
          features: ref.read(featuresProvider)))
        item0(e),
      const PopupMenuDivider(height: 8),
      item0((_MenuAction.delete, LucideIcons.trash2, l.historyDeleteAll, null),
          danger: true),
    ],
  );
  if (context.mounted) await _run(context, ref, item, a);
}
