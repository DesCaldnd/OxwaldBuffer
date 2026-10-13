import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../state/providers.dart';
import '../../theme/theme.dart';
import '../../util/format.dart';
import '../../widgets/widgets.dart';
import '../namespace_switcher/namespace_switcher_sheet.dart';
import 'file_details.dart';
import 'file_ui.dart';

/// S16 «Файлы»: the files feed of the active namespace (separate from the
/// clip history). Desktop: header with «Отправить файл», QuotaBar, drop
/// hint, day groups of [FileTile]s. Compact: app bar, compact QuotaBar,
/// list, full-width «Отправить файл» above the bottom navigation.
class FilesScreen extends ConsumerStatefulWidget {
  const FilesScreen({super.key});

  @override
  ConsumerState<FilesScreen> createState() => _FilesScreenState();
}

class _FilesScreenState extends ConsumerState<FilesScreen> {
  void _markSeen() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) ref.read(filesSeenProvider.notifier).markSeen();
  });

  @override
  void initState() {
    super.initState();
    _markSeen();
    // Copies deleted in the file manager show «Скачать» again.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(downloadedFilesProvider.notifier).validate();
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(newFilesCountProvider, (_, n) {
      if (n > 0) _markSeen();
    });
    return context.isCompact ? const _CompactFiles() : const _DesktopFiles();
  }
}

/// The feed body shared by both layouts.
class _FeedContent {
  _FeedContent(BuildContext context, WidgetRef ref)
    : files = ref.watch(filesStateProvider),
      ns = ref.watch(activeNamespaceProvider),
      now = ref.watch(clockProvider)(),
      downloaded = ref.watch(downloadedFilesProvider),
      self = selfLabel(context, ref);

  final FilesState files;
  final NamespaceConfig? ns;
  final DateTime now;
  final Map<String, String> downloaded;
  final String self;

  String get nsLabel => ns?.label ?? '';

  String? quotaCaption(BuildContext context) {
    final l = context.l10n;
    final days = ttlText(l, files.fileTtl);
    if (days == null || files.maxFileBytes <= 0) return null;
    return l.filesQuotaCaption(days, formatBytes(l, files.maxFileBytes));
  }

  List<Widget> groups(
    BuildContext context,
    WidgetRef ref, {
    required bool compact,
  }) {
    final l = context.l10n;
    final actions = ref.read(fileActionsProvider);
    final canReveal = ref.watch(platformServicesProvider).fileSystem.canReveal;
    final features = ref.watch(featuresProvider);
    final out = <Widget>[];
    for (final (day, items) in groupFilesByDay(files.items)) {
      out.add(
        SectionCaption(
          fileDayLabel(l, day, now),
          padding: EdgeInsets.fromLTRB(4, out.isEmpty ? 0 : 10, 4, 8),
        ),
      );
      out.add(
        SettingsGroup(
          children: [
            for (final item in items)
              FileTile(
                key: ValueKey(item.id),
                item: item,
                now: now,
                selfLabel: self,
                compact: compact,
                canReveal: canReveal,
                savedPath: savedPathOf(item, downloaded),
                onTap: () => FileDetails.show(context, item.id),
                onDownload: () =>
                    runFileAction(context, () => actions.download(item)),
                onOpen: () => openFile(context, actions, item),
                onReveal: () =>
                    runFileAction(context, () => actions.reveal(item)),
                onCancel: () => actions.cancel(item.id),
                onRetry: () =>
                    runFileAction(context, () => actions.retry(item)),
                onMore: (anchor) => showFileMenu(context, ref, item, anchor),
                showSignature: features.showSignatures,
                uploadResume: features.uploadResume,
              ),
          ],
        ),
      );
    }
    return out;
  }

  Widget? lowBanner(BuildContext context) {
    if (quotaLevelOf(files.quota) != QuotaLevel.danger) return null;
    final l = context.l10n;
    return AppBanner(
      tone: BannerTone.danger,
      icon: LucideIcons.hardDrive,
      title: l.filesQuotaLow,
      text: l.filesQuotaLowBody,
    );
  }

  Widget empty(BuildContext context, {required bool desktop}) {
    final l = context.l10n;
    final days = ttlText(l, files.fileTtl) ?? l.daysCount(7);
    return Center(
      child: EmptyState(
        icon: LucideIcons.files,
        title: l.filesEmpty,
        body: desktop
            ? l.filesEmptyHintDesktop(nsLabel, days)
            : l.filesEmptyHint(nsLabel, days),
      ),
    );
  }

  bool get loadingEmpty => files.items.isEmpty && files.loading;
}

class _DesktopFiles extends ConsumerWidget {
  const _DesktopFiles();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.texts;
    final l = context.l10n;
    final f = _FeedContent(context, ref);
    final status = ref.watch(uiStatusProvider);
    final canSend = ref.watch(uploadBlockProvider) == null;
    final drop =
        ref.watch(platformServicesProvider).fileDrop ||
        ref.watch(platformServicesProvider).isDesktop;

    final header = Container(
      padding: const EdgeInsets.fromLTRB(28, 18, 28, 18),
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(bottom: BorderSide(color: c.border)),
      ),
      child: Row(
        spacing: 14,
        children: [
          if (f.ns != null) NamespaceAvatar.of(f.ns!, size: AvatarSize.large),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                Text(
                  l.filesTitleNs(f.nsLabel),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.title.copyWith(fontSize: 20, height: 1.2),
                ),
                if (f.ns != null)
                  Text(
                    '${f.ns!.name} @ ${f.ns!.address}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.mono.copyWith(fontSize: 12, color: c.text3),
                  ),
              ],
            ),
          ),
          StatusPill(status: status),
          AppButton(
            label: l.filesSend,
            icon: LucideIcons.upload,
            onPressed: canSend ? () => sendFiles(context, ref) : null,
          ),
        ],
      ),
    );

    final banner = f.lowBanner(context);
    final Widget body;
    if (f.loadingEmpty) {
      body = const Center(child: AppSpinner());
    } else {
      body = ListView(
        padding: const EdgeInsets.fromLTRB(28, 18, 28, 28),
        children: [
          QuotaBar(
            quota: f.files.quota,
            namespace: f.nsLabel,
            caption: f.quotaCaption(context),
          ),
          if (drop)
            Padding(
              padding: const EdgeInsets.fromLTRB(0, 10, 0, 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                spacing: 6,
                children: [
                  Icon(LucideIcons.upload, size: 14, color: c.text3),
                  Text(
                    l.filesDropHint,
                    style: t.bodySm.copyWith(fontSize: 12.5, color: c.text3),
                  ),
                ],
              ),
            )
          else
            const SizedBox(height: 16),
          if (banner != null)
            Padding(padding: const EdgeInsets.only(bottom: 12), child: banner),
          if (f.files.items.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 40),
              child: f.empty(context, desktop: drop),
            )
          else
            ...f.groups(context, ref, compact: false),
        ],
      );
    }
    return ColoredBox(
      color: c.bg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          Expanded(child: body),
        ],
      ),
    );
  }
}

class _CompactFiles extends ConsumerWidget {
  const _CompactFiles();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.texts;
    final l = context.l10n;
    final f = _FeedContent(context, ref);
    final status = ref.watch(uiStatusProvider);
    final canSend = ref.watch(uploadBlockProvider) == null;
    final days = ttlText(l, f.files.fileTtl);

    final appBar = SizedBox(
      height: 60,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 12, 0),
        child: Row(
          spacing: 10,
          children: [
            if (f.ns != null)
              Semantics(
                button: true,
                label: l.namespaces,
                child: HoverBuilder(
                  onTap: () => NamespaceSwitcherSheet.show(context),
                  builder: (_, _, _) => NamespaceAvatar.of(f.ns!),
                ),
              ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    l.filesTitle,
                    style: t.titleSm.copyWith(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    days == null ? f.nsLabel : l.filesKeptSub(f.nsLabel, days),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.mono.copyWith(fontSize: 11, color: c.text3),
                  ),
                ],
              ),
            ),
            StatusPill(status: status, iconOnly: true),
          ],
        ),
      ),
    );

    final banner = f.lowBanner(context);
    final Widget body;
    if (f.loadingEmpty) {
      body = const Center(child: AppSpinner());
    } else if (f.files.items.isEmpty) {
      body = f.empty(context, desktop: false);
    } else {
      body = RefreshIndicator(
        onRefresh: () => ref.read(bufferClientProvider).files.refresh(),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          children: [
            if (banner != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: banner,
              ),
            ...f.groups(context, ref, compact: true),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        appBar,
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: QuotaBar(
            quota: f.files.quota,
            namespace: f.nsLabel,
            compact: true,
          ),
        ),
        Expanded(child: body),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          child: AppButton(
            label: l.filesSend,
            icon: LucideIcons.upload,
            size: AppButtonSize.full,
            onPressed: canSend ? () => sendFiles(context, ref) : null,
          ),
        ),
      ],
    );
  }
}
