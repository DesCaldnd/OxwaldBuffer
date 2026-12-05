import 'dart:async';
import 'dart:io' as io;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/gen/app_localizations.dart';
import '../../../platform/platform_interfaces.dart';
import '../../../state/providers.dart';
import '../../theme/theme.dart';
import '../../util/format.dart';
import '../../widgets/widgets.dart';
import 'file_ui.dart';

/// S17: accepts files dragged onto the desktop window (desktop_drop) on any
/// shell screen and uploads them to the **active** namespace.
///
/// desktop_drop reports the files only on release, so while hovering the
/// overlay shows the target (or why nothing can be sent: sign-in / key);
/// size, quota and folder checks run on drop — acceptable files are sent,
/// rejected ones are explained by the overlay for a few seconds.
class FileDropArea extends ConsumerStatefulWidget {
  const FileDropArea({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<FileDropArea> createState() => _FileDropAreaState();
}

class _FileDropAreaState extends ConsumerState<FileDropArea> {
  var _hover = false;
  UploadPlan? _result;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _onDrop(DropDoneDetails d) async {
    setState(() => _hover = false);
    final fs = ref.read(platformServicesProvider).fileSystem;
    final files = <PickedFile>[];
    for (final item in d.files) {
      final bookmark = item.extraAppleBookmark;
      if (io.Platform.isMacOS && bookmark != null && bookmark.isNotEmpty) {
        // Sandbox: keep access to the dropped file for the upload.
        await DesktopDrop.instance.startAccessingSecurityScopedResource(
          bookmark: bookmark,
        );
      }
      if (item is DropItemDirectory) {
        files.add(
          PickedFile(
            path: item.path,
            name: item.name,
            size: 0,
            isDirectory: true,
          ),
        );
        continue;
      }
      final p = await fs.stat(item.path, name: item.name, mime: item.mimeType);
      if (p != null) files.add(p);
    }
    if (files.isEmpty || !mounted) return;
    await handleDroppedFiles(files);
  }

  /// Plans and starts the uploads; shows the rejection overlay if needed.
  Future<void> handleDroppedFiles(List<PickedFile> files) async {
    final plan = planUploads(
      files,
      ref.read(filesStateProvider),
      block: ref.read(uploadBlockProvider),
    );
    final canHandoff = plan.block == null &&
        plan.rejected.any((item) => item.issue == UploadIssue.tooLarge);
    if (plan.allowed || canHandoff) {
      final r = await ref.read(fileActionsProvider).startPlan(plan);
      if (mounted) showFileResult(context, r);
      if (r.message == ActionMessage.fileHandedOff) return;
    }
    if (!mounted || (plan.allowed && plan.rejected.isEmpty)) return;
    _timer?.cancel();
    setState(() => _result = plan);
    _timer = Timer(const Duration(milliseconds: 3500), () {
      if (mounted) setState(() => _result = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = ref.watch(platformServicesProvider);
    if (!p.fileDrop || !ref.watch(filesSupportedProvider)) return widget.child;
    final showing = _hover || _result != null;
    return DropTarget(
      onDragEntered: (_) => setState(() {
        _hover = true;
        _result = null;
      }),
      onDragExited: (_) => setState(() => _hover = false),
      onDragDone: _onDrop,
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          Positioned.fill(
            child: IgnorePointer(
              ignoring: !showing || _hover,
              child: AnimatedOpacity(
                opacity: showing ? 1 : 0,
                duration: Motion.hover,
                child: showing
                    ? GestureDetector(
                        onTap: () => setState(() => _result = null),
                        child: FileDropOverlay(
                          plan: _hover ? null : _result,
                          block: ref.watch(uploadBlockProvider),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The DropZone content for the hover state ([plan] == null) or the result
/// of a drop (allowed / partial / disallowed).
class FileDropOverlay extends ConsumerWidget {
  const FileDropOverlay({super.key, this.plan, this.block});

  final UploadPlan? plan;
  final UploadBlock? block;

  static const maxChips = 5;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final ns = ref.watch(activeNamespaceProvider);
    final quota = ref.watch(filesStateProvider.select((s) => s.quota));
    final label = ns?.label ?? '';
    final avatar = ns == null
        ? null
        : NamespaceAvatar.of(ns, size: AvatarSize.small);
    final p = plan;
    final b = p?.block ?? block;

    if (b != null) {
      return DropZone(
        allowed: false,
        title: l.filesDropNo,
        subtitle: switch (b) {
          UploadBlock.needsLogin => l.filesDropLogin(label),
          UploadBlock.waitingKey => l.filesDropWaitingKey,
          UploadBlock.unsupported => l.filesErrorUnsupported,
        },
        footerLeading: avatar,
        footer: label,
      );
    }
    if (p == null) {
      return DropZone(
        allowed: true,
        title: l.filesDropOk(label),
        subtitle: quota.quotaBytes > 0
            ? l.filesDropFree(formatBytes(l, quota.freeBytes))
            : null,
        footerLeading: avatar,
        footer: l.filesDropNote,
      );
    }

    final chips = _chips(l, p);
    if (!p.allowed) {
      final r = p.rejected.first;
      return DropZone(
        allowed: false,
        title: l.filesDropNo,
        subtitle: _reason(l, r, p, label),
        chips: chips,
        footerLeading: avatar,
        footer: r.issue == UploadIssue.tooLarge
            ? l.filesDropTooLargeNote
            : label,
      );
    }
    return DropZone(
      allowed: true,
      title: p.partial
          ? l.filesDropPartial('${p.accepted.length}', '${p.items.length}')
          : l.filesDropOk(label),
      subtitle: dropSummary(l, p),
      chips: chips,
      footerLeading: avatar,
      footer: l.filesDropNote,
    );
  }

  static String dropSummary(AppLocalizations l, UploadPlan p) {
    final n = p.accepted.length;
    final size = formatBytes(l, p.acceptedBytes);
    if (p.freeBytes < 0) return '${l.filesCount(n)} · $size';
    return l.filesDropSummary(
      l.filesCount(n),
      size,
      formatBytes(l, p.freeBytes - p.acceptedBytes),
    );
  }

  static String _reason(
    AppLocalizations l,
    UploadCandidate r,
    UploadPlan p,
    String ns,
  ) => switch (r.issue!) {
    UploadIssue.tooLarge => l.errorTooLarge(
      formatBytes(l, r.file.size),
      formatBytes(l, p.maxFileBytes),
    ),
    UploadIssue.quota => l.errorQuota(
      ns,
      formatBytes(l, p.freeBytes),
      formatBytes(l, p.quotaBytes),
    ),
    UploadIssue.folder => l.filesDropFolder,
  };

  static List<DropChip> _chips(AppLocalizations l, UploadPlan p) {
    // Rejected files first when partial, so their reasons stay visible.
    final ordered = [...p.rejected, ...p.accepted];
    final shown = ordered.take(maxChips).toList();
    return [
      for (final c in shown)
        DropChip(
          c.file.isDirectory
              ? c.file.name
              : '${c.file.name} · ${formatBytes(l, c.file.size)}',
          name: c.file.name,
          bad: !c.ok,
          folder: c.file.isDirectory,
        ),
      if (ordered.length > maxChips)
        DropChip(l.filesDropMore('${ordered.length - maxChips}')),
    ];
  }
}
