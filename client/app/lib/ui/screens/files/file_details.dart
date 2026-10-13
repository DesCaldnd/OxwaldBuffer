import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../platform/platform_interfaces.dart';
import '../../../state/providers.dart';
import '../../theme/theme.dart';
import '../../util/file_kinds.dart';
import '../../util/format.dart';
import '../../widgets/widgets.dart';
import '../history/history_item_actions.dart' show clipWhen;
import 'file_ui.dart';

/// S19 «Файл: подробности и скачивание»: 500 px dialog (desktop) / bottom
/// sheet (compact). Follows the live item (progress); closes when the file
/// disappears.
class FileDetails extends ConsumerStatefulWidget {
  const FileDetails({super.key, required this.fileId});

  final String fileId;

  static Future<void> show(BuildContext context, String fileId) =>
      showAppDialog<void>(context, builder: (_) => FileDetails(fileId: fileId));

  @override
  ConsumerState<FileDetails> createState() => _FileDetailsState();
}

class _FileDetailsState extends ConsumerState<FileDetails> {
  @override
  void initState() {
    super.initState();
    // No stale «Сохранён в …» for a copy deleted outside the app.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(downloadedFilesProvider.notifier).validate();
    });
  }

  @override
  Widget build(BuildContext context) {
    final fileId = widget.fileId;
    final item = ref.watch(filesStateProvider.select((s) => s.byId(fileId)));
    if (item == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) Navigator.of(context).maybePop();
      });
      return const SizedBox.shrink();
    }
    return AppDialog.inSheet(context)
        ? _SheetBody(item: item)
        : _DialogBody(item: item);
  }
}

/// Data shared by both layouts.
class _Info {
  _Info(BuildContext context, WidgetRef ref, this.item)
    : state = fileTileStateOf(
        item,
        savedPath: savedPathOf(item, ref.watch(downloadedFilesProvider)),
      ),
      saved = savedPathOf(item, ref.watch(downloadedFilesProvider)),
      ns = ref.watch(activeNamespaceProvider)?.label ?? '',
      now = ref.watch(clockProvider)(),
      from = item.fromSelf ? selfLabel(context, ref) : item.senderName,
      ask = ref.watch(settingsProvider.select((s) => s.askWhereToSave)),
      dir = ref.watch(downloadDirectoryProvider).valueOrNull,
      fs = ref.watch(platformServicesProvider).fileSystem,
      features = ref.watch(featuresProvider);

  final FileItem item;
  final FileTileState state;
  final String? saved;
  final String ns, from;
  final DateTime now;
  final bool ask;
  final String? dir;
  final FileSystemService fs;

  /// Contract v1.2 capabilities (signature row, upload resume text).
  final SessionFeatures features;

  bool get locked =>
      state == FileTileState.noKey || state == FileTileState.corrupted;
  bool get active =>
      state == FileTileState.downloading ||
      state == FileTileState.uploading ||
      state == FileTileState.paused;
  bool get downloaded => state == FileTileState.downloaded;
}

String _title(BuildContext context, FileItem item) => switch (item.status) {
  FileItemStatus.noKey => context.l10n.filesNoKeyName,
  FileItemStatus.corrupted => context.l10n.filesCorrupted,
  _ => item.name ?? context.l10n.filesNoKeyName,
};

String _expires(BuildContext context, FileItem item, DateTime now) {
  final l = context.l10n;
  final e = item.expiresAt;
  if (e == null) return '—';
  if (item.status == FileItemStatus.expired || !e.isAfter(now)) {
    return l.filesExpired;
  }
  final date = DateFormat('d MMM', l.localeName).format(e.toLocal());
  final rel = expiryText(l, item, now, short: true);
  return '$date, ${clockTime(e)} · ${rel?.$1 ?? ''}';
}

Widget? _progress(BuildContext context, FileItem item, FileTileState state,
    {bool uploadResume = false}) {
  final l = context.l10n;
  final t = item.transfer;
  if (t == null || !t.isActive) return null;
  final pct = '${(t.progress * 100).round()}';
  final done = formatBytes(l, t.bytesDone);
  final total = formatBytes(l, t.totalBytes);
  return FileProgress(
    value: t.progress,
    warning: state == FileTileState.paused,
    text: switch (state) {
      FileTileState.paused
          when uploadResume && item.status == FileItemStatus.uploading =>
        l.filesPausedResume(done, total),
      FileTileState.paused => l.filesPaused(done, total),
      FileTileState.uploading => l.filesUploading(pct, done, total),
      _ when t.local => l.filesDownloadingLocal(pct, done, total),
      _ => l.filesDownloading(pct, done, total),
    },
  );
}

Widget? _banner(BuildContext context, FileItem item) {
  final l = context.l10n;
  return switch (item.status) {
    FileItemStatus.noKey => AppBanner(
      tone: BannerTone.warning,
      icon: LucideIcons.keyRound,
      title: '${l.filesNoKey}.',
      text: l.filesNoKeyBody('${item.epoch}'),
    ),
    FileItemStatus.corrupted => AppBanner(
      tone: BannerTone.danger,
      icon: LucideIcons.triangleAlert,
      title: '${l.filesCorrupted}.',
      text: l.filesCorruptedBody,
    ),
    // Contract v1.2: the saved file's sender signature does not verify, or
    // it comes from a revoked device.
    _ => signatureBanner(l, item.signature, file: true),
  };
}

class _DialogBody extends ConsumerWidget {
  const _DialogBody({required this.item});
  final FileItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.texts;
    final l = context.l10n;
    final i = _Info(context, ref, item);
    final actions = ref.read(fileActionsProvider);
    final kind = fileKindOf(item.name, item.mime);
    final type = kind.label(item.name);

    Widget row(String k, Widget v) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 130,
            child: Text(
              k,
              style: t.bodySm.copyWith(fontSize: 13, color: c.text3),
            ),
          ),
          Expanded(child: v),
        ],
      ),
    );
    Widget text(String s, {bool mono = false}) => Text(
      s,
      style: mono
          ? t.mono.copyWith(fontSize: 12.5, color: c.text)
          : t.body.copyWith(fontSize: 13.5, height: 1.35),
    );

    final meta = Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: c.surface2,
        borderRadius: BorderRadius.circular(Radii.md),
      ),
      child: Column(
        children: [
          row(
            l.filesMetaSize,
            text([formatBytes(l, item.size), ?type].join(' · ')),
          ),
          row(l.filesMetaSender, text(i.from)),
          row(l.filesMetaUploaded, text(clipWhen(l, item.time, i.now))),
          row(l.filesMetaExpires, text(_expires(context, item, i.now))),
          row(
            l.filesMetaEncryption,
            text(l.filesEncryptionValue('${item.epoch}')),
          ),
          if (i.features.showSignatures && item.signature != null)
            row(
              l.filesMetaSignature,
              Align(
                alignment: Alignment.centerLeft,
                child: SignatureBadge(item.signature!),
              ),
            ),
          if (!i.locked)
            i.downloaded
                ? row(
                    l.filesMetaSavedTo,
                    text(displayPath(i.saved!), mono: true),
                  )
                : row(
                    l.filesMetaSavesTo,
                    i.ask
                        ? text(l.filesAskEachTime)
                        : text(
                            i.dir == null ? '—' : displayPath(i.dir!),
                            mono: true,
                          ),
                  ),
        ],
      ),
    );

    void run(Future<ActionResult?> Function() f) => runFileAction(context, f);
    final canReveal = ref.watch(platformServicesProvider).fileSystem.canReveal;
    final deleteBtn = AppButton(
      label: item.status == FileItemStatus.expired
          ? l.filesActionRemove
          : l.filesActionDelete,
      icon: LucideIcons.trash2,
      variant: AppButtonVariant.dangerOutline,
      onPressed: () async {
        if (item.status == FileItemStatus.expired) {
          await actions.delete(item.id);
        } else if (await confirmDeleteFile(context, ref, item) &&
            context.mounted) {
          Navigator.of(context).maybePop();
        }
      },
    );
    final right = <Widget>[
      if (i.active)
        AppButton(
          label: l.filesActionCancel,
          icon: LucideIcons.x,
          variant: AppButtonVariant.outline,
          onPressed: () => actions.cancel(item.id),
        )
      else if (i.downloaded) ...[
        IconBtn(
          icon: LucideIcons.folderInput,
          tooltip: l.filesActionDownloadTo,
          bordered: true,
          size: 40,
          onPressed: () => run(() => actions.download(item, choose: true)),
        ),
        if (canReveal)
          AppButton(
            label: l.filesActionReveal,
            icon: LucideIcons.folderOpen,
            variant: AppButtonVariant.outline,
            onPressed: () => run(() => actions.reveal(item)),
          ),
        AppButton(
          label: l.filesActionOpen,
          icon: LucideIcons.externalLink,
          onPressed: () => openFile(context, actions, item),
        ),
      ] else if (item.status == FileItemStatus.uploadFailed)
        AppButton(
          label: l.filesActionRetry,
          icon: LucideIcons.refreshCw,
          onPressed: () => run(() => actions.retry(item)),
        )
      else if (item.status != FileItemStatus.expired) ...[
        AppButton(
          label: l.filesActionDownloadTo,
          icon: LucideIcons.folder,
          variant: AppButtonVariant.outline,
          onPressed: item.canDownload
              ? () => run(() => actions.download(item, choose: true))
              : null,
        ),
        AppButton(
          label: l.filesActionDownload,
          icon: LucideIcons.download,
          onPressed: item.canDownload
              ? () => run(() => actions.download(item))
              : null,
        ),
      ],
    ];

    return AppDialog(
      title: '',
      width: 540,
      content: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 14,
          children: [
            FileTypeIcon(
              name: item.name,
              mime: item.mime,
              large: true,
              locked: item.status == FileItemStatus.noKey,
              danger: item.status == FileItemStatus.corrupted,
              thumbnailPath: i.downloaded ? i.saved : null,
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    _title(context, item),
                    style: t.title.copyWith(fontSize: 18, height: 1.3),
                  ),
                  Text(
                    l.filesDetailsFrom(i.ns, i.from),
                    style: t.bodySm.copyWith(fontSize: 13, color: c.text3),
                  ),
                ],
              ),
            ),
            IconBtn(
              icon: LucideIcons.x,
              tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
              onPressed: () => Navigator.of(context).maybePop(),
            ),
          ],
        ),
        ?_banner(context, item),
        meta,
        ?_progress(context, item, i.state,
            uploadResume: i.features.uploadResume),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Row(
            spacing: 10,
            children: [
              if (right.length > 2)
                IconBtn(
                  icon: LucideIcons.trash2,
                  tooltip: l.filesActionDelete,
                  bordered: true,
                  size: 40,
                  color: c.danger,
                  onPressed: () async {
                    if (await confirmDeleteFile(context, ref, item) &&
                        context.mounted) {
                      Navigator.of(context).maybePop();
                    }
                  },
                )
              else
                deleteBtn,
              const Spacer(),
              ...right,
            ],
          ),
        ),
      ],
    );
  }
}

class _SheetBody extends ConsumerWidget {
  const _SheetBody({required this.item});
  final FileItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.texts;
    final l = context.l10n;
    final i = _Info(context, ref, item);
    final actions = ref.read(fileActionsProvider);
    final exp = expiryText(l, item, i.now);

    Future<void> close() => Navigator.of(context).maybePop();
    void run(Future<ActionResult?> Function() f) {
      final messenger = Navigator.of(context).context;
      close();
      runFileAction(messenger, f);
    }

    void open() {
      final outer = Navigator.of(context).context;
      close();
      openFile(outer, actions, item);
    }

    final line1 = [
      i.from,
      clipWhen(l, item.time, i.now).toLowerCase(),
      formatBytes(l, item.size),
    ].join(' · ');
    final line2 = [
      if (item.status == FileItemStatus.expired)
        l.filesExpired
      else if (exp != null)
        exp.$1,
      l.filesEpoch('${item.epoch}'),
    ].join(' · ');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 0, 2, 12),
          child: Row(
            spacing: 12,
            children: [
              FileTypeIcon(
                name: item.name,
                mime: item.mime,
                large: true,
                locked: item.status == FileItemStatus.noKey,
                danger: item.status == FileItemStatus.corrupted,
                thumbnailPath: i.downloaded ? i.saved : null,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _title(context, item),
                      style: t.titleSm.copyWith(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      line1,
                      style: t.bodySm.copyWith(fontSize: 12, color: c.text3),
                    ),
                    Text(
                      line2,
                      style: t.bodySm.copyWith(fontSize: 12, color: c.text3),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (_banner(context, item) case final b?)
          Padding(padding: const EdgeInsets.only(bottom: 10), child: b),
        if (i.downloaded)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: AppNote(
              icon: LucideIcons.check,
              success: true,
              text: l.filesSavedNote(displayPath(i.saved!)),
            ),
          ),
        if (_progress(context, item, i.state,
                uploadResume: i.features.uploadResume)
            case final p?)
          Padding(padding: const EdgeInsets.fromLTRB(2, 0, 2, 8), child: p),
        if (i.active)
          SheetAction(
            icon: LucideIcons.x,
            label: l.filesActionCancel,
            onTap: () {
              actions.cancel(item.id);
              close();
            },
          )
        else if (i.downloaded) ...[
          SheetAction(
            icon: LucideIcons.externalLink,
            label: l.filesActionOpen,
            onTap: open,
          ),
          SheetAction(
            icon: LucideIcons.share2,
            label: l.filesActionShare,
            onTap: () => run(() => actions.share(item)),
          ),
          SheetAction(
            icon: LucideIcons.folder,
            label: l.filesActionDownloadTo,
            onTap: () => run(() => actions.download(item, choose: true)),
          ),
        ] else if (item.status == FileItemStatus.uploadFailed)
          SheetAction(
            icon: LucideIcons.refreshCw,
            label: l.filesActionRetry,
            onTap: () => run(() => actions.retry(item)),
          )
        else if (item.status != FileItemStatus.expired) ...[
          Opacity(
            opacity: item.canDownload ? 1 : .4,
            child: SheetAction(
              icon: LucideIcons.download,
              label: l.filesActionDownload,
              onTap: item.canDownload
                  ? () => run(() => actions.download(item))
                  : null,
            ),
          ),
          if (item.canDownload)
            SheetAction(
              icon: LucideIcons.folder,
              label: l.filesActionDownloadTo,
              onTap: () => run(() => actions.download(item, choose: true)),
            ),
        ],
        if (item.status == FileItemStatus.expired)
          SheetAction(
            icon: LucideIcons.x,
            label: l.filesActionRemove,
            onTap: () {
              actions.delete(item.id);
              close();
            },
          )
        else
          SheetAction(
            icon: LucideIcons.trash2,
            label: l.filesActionDelete,
            danger: true,
            onTap: () async {
              final root = Navigator.of(context).context;
              await close();
              if (root.mounted) {
                await confirmDeleteWith(root, actions, i.ns, item);
              }
            },
          ),
      ],
    );
  }
}
