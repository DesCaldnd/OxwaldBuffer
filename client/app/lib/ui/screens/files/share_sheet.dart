import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../ecosystem/buffer_account.dart';
import '../../../platform/platform_interfaces.dart';
import '../../../state/providers.dart';
import '../../routes.dart';
import '../../theme/theme.dart';
import '../../util/action_text.dart';
import '../../util/format.dart';
import '../../widgets/widgets.dart';

/// S18 «Поделиться → Buffer»: namespace radio list (active selected, those
/// needing sign-in disabled), the shared files with sizes (`x` removes),
/// size/quota errors, «Отправить» / «Отправить N из M». Text-only shares
/// offer «Отправить как клип».
class ShareSheet extends ConsumerStatefulWidget {
  const ShareSheet({super.key, required this.files, this.text});

  final List<PickedFile> files;
  final String? text;

  static Future<void> show(
    BuildContext context, {
    required List<PickedFile> files,
    String? text,
  }) => showAppSheet<void>(
    context,
    builder: (_) => ShareSheet(files: files, text: text),
  );

  @override
  ConsumerState<ShareSheet> createState() => _ShareSheetState();
}

class _ShareSheetState extends ConsumerState<ShareSheet> {
  late final List<PickedFile> _files = [...widget.files];
  String? _ns;
  var _busy = false;

  UploadPlan _plan() {
    final active = ref.watch(activeNamespaceProvider)?.id;
    final s = ref.watch(filesStateProvider);
    // Quota is only known for the active namespace.
    final state = (_ns ?? active) == active
        ? s
        : FilesState(supported: true, maxFileBytes: s.maxFileBytes);
    return planUploads(_files, state);
  }

  Future<void> _send(NamespaceConfig ns) async {
    setState(() => _busy = true);
    final root = Navigator.of(context).context;
    if (ref.read(activeNamespaceProvider)?.id != ns.id) {
      await ref.read(namespaceActionsProvider).switchTo(ns.id);
    }
    final r = widget.text != null && _files.isEmpty
        ? await _sendText()
        : await ref.read(fileActionsProvider).uploadFiles(_files);
    if (!mounted) return;
    Navigator.of(context).pop();
    if (root.mounted) showResultToast(root, r);
  }

  Future<ActionResult> _sendText() async {
    try {
      await ref.read(bufferClientProvider).push(ClipPayload.text(widget.text!));
      return ActionResult(
        ActionMessage.pushed,
        args: {'ns': ref.read(activeNamespaceProvider)?.label ?? ''},
      );
    } on Object catch (e) {
      return failureOf(e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.texts;
    final l = context.l10n;
    final list = ref.watch(namespacesProvider);
    final needs = ref.watch(needsLoginProvider);
    final active = ref.watch(activeNamespaceProvider);
    final selectedId = _ns ?? active?.id;
    final selected =
        list.where((n) => n.id == selectedId).firstOrNull ?? active;
    final plan = _plan();
    final textOnly = _files.isEmpty && widget.text != null;

    final header = Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 6, 6),
      child: Row(
        spacing: 10,
        children: [
          const AppLogo(size: 30),
          Expanded(
            child: Text(
              l.filesShareTitle,
              style: t.titleSm.copyWith(fontSize: 17),
            ),
          ),
          IconBtn(
            icon: LucideIcons.x,
            tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
    );

    if (list.isEmpty) {
      return AppSheet(
        children: [
          header,
          EmptyState(icon: LucideIcons.layers, title: l.filesShareNoNs),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: AppButton(
              label: l.filesShareOpenApp,
              size: AppButtonSize.full,
              onPressed: () {
                final root = Navigator.of(context).context;
                Navigator.of(context).pop();
                if (root.mounted) root.go(Routes.add);
              },
            ),
          ),
        ],
      );
    }

    // Not enough space for everything → nothing is sent (S18 quota state).
    final quotaIssue = plan.rejected.any((r) => r.issue == UploadIssue.quota);
    final canHandoff = ref.watch(bufferAccountProvider)?.principal != null &&
        plan.rejected.any((r) => r.issue == UploadIssue.tooLarge);
    final disabled =
        _busy ||
        selected == null ||
        needs.contains(selected.id) ||
        (!textOnly && ((!plan.allowed && !canHandoff) || quotaIssue));

    return AppSheet(
      children: [
        header,
        SectionCaption(
          l.filesShareNamespace,
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        ),
        for (final ns in list)
          Opacity(
            opacity: needs.contains(ns.id) ? .5 : 1,
            child: NamespaceTile(
              namespace: ns,
              active: ns.id == selectedId,
              needsLogin: needs.contains(ns.id),
              trailing: Icon(
                ns.id == selectedId
                    ? LucideIcons.circleCheck
                    : LucideIcons.circle,
                size: 20,
                color: ns.id == selectedId ? c.primary : c.text3,
              ),
              onTap: needs.contains(ns.id)
                  ? null
                  : () => setState(() => _ns = ns.id),
            ),
          ),
        if (textOnly) ...[
          SectionCaption(
            l.filesShareAsClip,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              widget.text!,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: t.body.copyWith(fontSize: 14),
            ),
          ),
        ] else ...[
          SectionCaption(
            l.filesShareFilesCaption(
              l.filesCount(_files.length),
              formatBytes(l, plan.totalBytes),
            ),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 2),
          ),
          for (final (i, cand) in plan.items.indexed)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: Row(
                spacing: 10,
                children: [
                  FileTypeIcon(
                    name: cand.file.name,
                    mime: cand.file.mime,
                    size: 36,
                    danger: cand.issue == UploadIssue.tooLarge,
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          cand.file.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.body.copyWith(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        Text(
                          cand.issue == UploadIssue.tooLarge
                              ? l.filesShareTooLarge(
                                  formatBytes(l, cand.file.size),
                                  formatBytes(l, plan.maxFileBytes),
                                )
                              : formatBytes(l, cand.file.size),
                          style: t.bodySm.copyWith(
                            fontSize: 12,
                            color: cand.issue == UploadIssue.tooLarge
                                ? c.danger
                                : c.text3,
                            fontWeight: cand.issue == UploadIssue.tooLarge
                                ? FontWeight.w600
                                : null,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconBtn(
                    icon: LucideIcons.x,
                    tooltip: l.cancel,
                    color: c.text3,
                    onPressed: () => setState(() => _files.removeAt(i)),
                  ),
                ],
              ),
            ),
          if (quotaIssue)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
              child: AppBanner(
                tone: BannerTone.danger,
                icon: LucideIcons.hardDrive,
                title: l.filesShareQuota(selected?.label ?? ''),
                text: l.filesShareQuotaBody(
                  formatBytes(l, plan.freeBytes),
                  formatBytes(l, plan.quotaBytes),
                  formatBytes(
                    l,
                    plan.items
                        .where((c) => c.issue != UploadIssue.tooLarge)
                        .fold(0, (a, c) => a + c.file.size),
                  ),
                ),
              ),
            ),
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
          child: AppButton(
            label: textOnly
                ? l.filesShareAsClip
                : (plan.partial && !quotaIssue
                      ? l.filesShareSendSome(
                          '${plan.accepted.length}',
                          '${plan.items.length}',
                        )
                      : l.filesShareSend),
            icon: quotaIssue ? null : LucideIcons.upload,
            size: AppButtonSize.full,
            loading: _busy,
            onPressed: disabled ? null : () => _send(selected),
          ),
        ),
        if (quotaIssue)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 0),
            child: AppButton(
              label: l.filesShareOpenFiles(selected?.label ?? ''),
              variant: AppButtonVariant.ghost,
              size: AppButtonSize.full,
              onPressed: () {
                final root = Navigator.of(context).context;
                Navigator.of(context).pop();
                if (root.mounted) root.go(Routes.files);
              },
            ),
          ),
      ],
    );
  }
}
