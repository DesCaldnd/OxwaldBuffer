import 'dart:io';

import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../l10n/gen/app_localizations.dart';
import '../theme/theme.dart';
import '../util/file_kinds.dart';
import '../util/format.dart';
import 'app_button.dart';
import 'clip_marks.dart';
import 'hover_builder.dart';
import 'icon_btn.dart';

/// Visual state of a [FileTile] (DESIGN.md §4 FileTile).
enum FileTileState {
  uploading,
  downloading,
  paused,
  available,
  downloaded,
  uploadFailed,
  downloadFailed,
  noKey,
  corrupted,
  expired,
}

/// [savedPath]: the local copy (`savedPathOf`); null = not downloaded here
/// (also after the copy was deleted outside the app).
FileTileState fileTileStateOf(FileItem item, {String? savedPath}) {
  final t = item.transfer;
  switch (item.status) {
    case FileItemStatus.uploading:
      return t?.phase == TransferPhase.waitingForNetwork
          ? FileTileState.paused
          : FileTileState.uploading;
    case FileItemStatus.uploadFailed:
      return FileTileState.uploadFailed;
    case FileItemStatus.noKey:
      return FileTileState.noKey;
    case FileItemStatus.corrupted:
      return FileTileState.corrupted;
    case FileItemStatus.expired:
      return FileTileState.expired;
    case FileItemStatus.available:
  }
  if (t != null && t.direction == TransferDirection.download) {
    switch (t.phase) {
      case TransferPhase.queued || TransferPhase.running:
        return FileTileState.downloading;
      case TransferPhase.waitingForNetwork:
        return FileTileState.paused;
      case TransferPhase.failed:
        return FileTileState.downloadFailed;
      // Without a [savedPath] the saved copy is gone: download again.
      case TransferPhase.completed || TransferPhase.cancelled:
    }
  }
  return savedPath != null ? FileTileState.downloaded : FileTileState.available;
}

/// «удалится через 5 дн.» / «через 3 ч» (warning when < 24 h); null when
/// unknown.
(String, bool)? expiryText(AppLocalizations l, FileItem item, DateTime now,
    {bool short = false}) {
  final e = item.expiresAt;
  if (e == null) return null;
  final left = e.difference(now);
  if (left.inMinutes < 24 * 60) {
    final h = ((left.inMinutes + 59) ~/ 60).clamp(1, 24);
    return (short ? l.filesInHours(h) : l.filesExpiresHours(h), true);
  }
  final d = item.daysLeft(now) ?? 0;
  return (short ? l.filesInDays(d) : l.filesExpiresDays(d), false);
}

/// Type icon 40×40 (radius 10) / 56×56 (radius 14), lock for «Нет ключа»,
/// or a local thumbnail of a downloaded image.
class FileTypeIcon extends StatelessWidget {
  const FileTypeIcon({
    super.key,
    this.name,
    this.mime,
    this.large = false,
    this.locked = false,
    this.danger = false,
    this.thumbnailPath,
    this.size,
  });

  final String? name, mime;
  final bool large, locked, danger;

  /// Downloaded image to show as a thumbnail (if it exists).
  final String? thumbnailPath;
  final double? size;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final dim = size ?? (large ? 56.0 : 40.0);
    final radius = large ? 14.0 : 10.0;
    final kind = fileKindOf(name, mime);
    final thumb = thumbnailPath;
    if (!locked &&
        thumb != null &&
        kind == FileKind.image &&
        File(thumb).existsSync()) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: Image.file(File(thumb),
            width: dim,
            height: dim,
            fit: BoxFit.cover,
            cacheWidth: (dim * 2).round(),
            errorBuilder: (_, _, _) => _box(c, dim, radius, kind)),
      );
    }
    if (locked) {
      return Container(
        width: dim,
        height: dim,
        decoration: BoxDecoration(
            color: c.surface2, borderRadius: BorderRadius.circular(radius)),
        child: Icon(LucideIcons.lock, size: large ? 24 : 16, color: c.text3),
      );
    }
    return _box(c, dim, radius, kind);
  }

  Widget _box(BufferColors c, double dim, double radius, FileKind kind) {
    final color = danger ? c.danger : kind.color(c);
    return Container(
      width: dim,
      height: dim,
      decoration: BoxDecoration(
          color: color.withValues(alpha: .14),
          borderRadius: BorderRadius.circular(radius)),
      child: Icon(kind.icon, size: large ? 24 : 16, color: color),
    );
  }
}

/// Linear 4 px progress + caption (`.fprog`).
class FileProgress extends StatelessWidget {
  const FileProgress(
      {super.key, required this.value, required this.text, this.warning = false});
  final double value;
  final String text;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final color = warning ? c.warning : c.primary;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(spacing: 10, children: [
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: value.clamp(0, 1),
              minHeight: 4,
              color: color,
              backgroundColor: c.surface2,
            ),
          ),
        ),
        Flexible(
          flex: 3,
          child: Text(text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.texts.bodySm.copyWith(
                  fontSize: 11.5, color: warning ? c.warning : c.text2)),
        ),
      ]),
    );
  }
}

/// One row of the files feed (S16).
///
/// Desktop: small text buttons + `…`; compact: a single icon button, tap on
/// the row opens S19. All callbacks are optional (buttons hide without).
///
/// Contract v1.2: [showSignature] adds the sender-signature glyph once a
/// download was verified; with [uploadResume] an interrupted upload reads
/// «Приостановлено · продолжится автоматически» (it resumes by itself on
/// reconnect or after a restart).
class FileTile extends StatelessWidget {
  const FileTile({
    super.key,
    required this.item,
    required this.now,
    required this.selfLabel,
    this.savedPath,
    this.compact = false,
    this.canReveal = true,
    this.onTap,
    this.onDownload,
    this.onOpen,
    this.onReveal,
    this.onCancel,
    this.onRetry,
    this.onMore,
    this.showSignature = false,
    this.uploadResume = false,
  });

  final FileItem item;
  final DateTime now;

  /// «Этот компьютер» / «Этот телефон» for own files.
  final String selfLabel;
  final String? savedPath;
  final bool compact;
  final bool canReveal;
  final VoidCallback? onTap;
  final VoidCallback? onDownload, onOpen, onReveal, onCancel, onRetry;

  /// `…` menu (desktop); gets the tile context as the anchor.
  final void Function(BuildContext anchor)? onMore;

  /// Sender-signature glyph (v1.2 servers).
  final bool showSignature;

  /// The server resumes interrupted uploads (v1.2 `upload_resume`).
  final bool uploadResume;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.texts;
    final l = context.l10n;
    final state = fileTileStateOf(item, savedPath: savedPath);
    final tr = item.transfer;
    final size = formatBytes(l, item.size);
    final from = item.fromSelf ? selfLabel : item.senderName;
    final exp = expiryText(l, item, now);
    final dim = state == FileTileState.expired;

    String name = item.name ?? l.filesNoKeyName;
    Color nameColor = c.text;
    final sub = <InlineSpan>[];
    Widget? progress;
    void meta({bool withExpiry = true}) {
      sub.add(TextSpan(text: '$size · $from · ${clockTime(item.time)}'));
      if (withExpiry && exp != null) {
        sub.add(const TextSpan(text: ' · '));
        sub.add(TextSpan(
            text: exp.$1,
            style: exp.$2
                ? TextStyle(color: c.warning, fontWeight: FontWeight.w600)
                : null));
      }
    }

    String pct() => '${((tr?.progress ?? 0) * 100).round()}';
    String done() => formatBytes(l, tr?.bytesDone ?? 0);
    final total = formatBytes(l, tr?.totalBytes ?? item.size);

    switch (state) {
      case FileTileState.uploading:
        sub.add(TextSpan(text: '$size · $from'));
        progress = FileProgress(
            value: tr?.progress ?? 0,
            text: tr?.phase == TransferPhase.queued
                ? l.filesQueued
                : (compact
                    ? l.filesPercent(pct())
                    : l.filesUploading(pct(), done(), total)));
      case FileTileState.downloading:
        meta();
        progress = FileProgress(
            value: tr?.progress ?? 0,
            text: tr?.phase == TransferPhase.queued
                ? l.filesQueued
                : (compact
                    ? l.filesPercent(pct())
                    : tr?.local ?? false
                        ? l.filesDownloadingLocal(pct(), done(), total)
                        : l.filesDownloading(pct(), done(), total)));
      case FileTileState.paused:
        meta();
        final resumes = uploadResume && item.status == FileItemStatus.uploading;
        progress = FileProgress(
            value: tr?.progress ?? 0,
            warning: true,
            text: resumes
                ? (compact
                    ? l.filesPausedResumeShort
                    : l.filesPausedResume(done(), total))
                : (compact
                    ? l.filesPausedShort
                    : l.filesPaused(done(), total)));
      case FileTileState.available || FileTileState.downloaded:
        meta();
      case FileTileState.uploadFailed || FileTileState.downloadFailed:
        sub.add(TextSpan(
            text: state == FileTileState.uploadFailed
                ? l.filesFailed
                : l.filesDownloadFailed,
            style: TextStyle(color: c.danger, fontWeight: FontWeight.w600)));
        sub.add(TextSpan(text: ' · $size'));
      case FileTileState.noKey:
        name = l.filesNoKeyName;
        nameColor = c.text2;
        sub.add(TextSpan(text: l.filesNoKeyMeta('${item.epoch}', size)));
      case FileTileState.corrupted:
        name = l.filesCorrupted;
        nameColor = c.danger;
        sub.add(TextSpan(text: '$size · $from · ${clockTime(item.time)}'));
      case FileTileState.expired:
        sub.add(TextSpan(text: '$size · $from · ${l.filesExpired}'));
    }

    final icon = Opacity(
      opacity: dim ? .5 : 1,
      child: FileTypeIcon(
        name: item.name,
        mime: item.mime,
        locked: state == FileTileState.noKey,
        danger: state == FileTileState.corrupted,
        thumbnailPath: state == FileTileState.downloaded ? savedPath : null,
      ),
    );

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Opacity(
          opacity: dim ? .5 : 1,
          child: Row(spacing: 6, children: [
            Flexible(
              child: Text(name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.label.copyWith(
                      fontSize: 14, height: 1.3, color: nameColor)),
            ),
            if (showSignature && item.signature != null)
              SignatureBadge(item.signature!, iconOnly: true),
          ]),
        ),
        const SizedBox(height: 2),
        Text.rich(TextSpan(children: sub),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.bodySm.copyWith(fontSize: 12, color: c.text3)),
        ?progress,
      ],
    );

    return Semantics(
      button: onTap != null,
      child: HoverBuilder(
        onTap: onTap,
        builder: (context, hover, _) => Container(
          color: hover && !compact ? c.surface2.withValues(alpha: .5) : null,
          padding: compact
              ? const EdgeInsets.symmetric(horizontal: 12, vertical: 10)
              : const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          child: Row(spacing: compact ? 10 : 12, children: [
            icon,
            Expanded(child: body),
            ..._actions(context, state),
          ]),
        ),
      ),
    );
  }

  List<Widget> _actions(BuildContext context, FileTileState state) {
    final c = context.colors;
    final l = context.l10n;
    final more = onMore == null || compact
        ? null
        : Builder(
            builder: (anchor) => IconBtn(
                icon: LucideIcons.ellipsis,
                tooltip: l.more,
                onPressed: () => onMore!(anchor)));
    final cancel = onCancel == null
        ? null
        : IconBtn(
            icon: LucideIcons.x,
            tooltip: l.filesActionCancel,
            onPressed: onCancel);
    Widget small(String label, IconData icon, VoidCallback? f,
            {AppButtonVariant v = AppButtonVariant.outline}) =>
        AppButton(
            label: label,
            icon: icon,
            onPressed: f,
            variant: v,
            size: AppButtonSize.small);
    Widget iconB(IconData icon, String tip, VoidCallback? f, {Color? color}) =>
        IconBtn(
            icon: icon,
            tooltip: tip,
            onPressed: f,
            bordered: true,
            color: color);

    if (compact) {
      return [
        switch (state) {
          FileTileState.uploading || FileTileState.downloading => cancel,
          FileTileState.paused =>
            iconB(LucideIcons.play, l.filesActionResume, onRetry),
          FileTileState.available => onDownload == null
              ? null
              : iconB(LucideIcons.download, l.filesActionDownload, onDownload,
                  color: c.primary),
          FileTileState.downloaded => onOpen == null
              ? null
              : iconB(LucideIcons.externalLink, l.filesActionOpen, onOpen),
          FileTileState.uploadFailed || FileTileState.downloadFailed =>
            iconB(LucideIcons.refreshCw, l.filesActionRetry, onRetry),
          _ => null,
        },
      ].nonNulls.toList();
    }
    return [
      switch (state) {
        FileTileState.uploading || FileTileState.downloading => cancel,
        FileTileState.paused => Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              small(l.filesActionResume, LucideIcons.play, onRetry),
              ?cancel,
            ]),
        FileTileState.available => Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              small(l.filesActionDownload, LucideIcons.download, onDownload,
                  v: AppButtonVariant.tonal),
              ?more,
            ]),
        FileTileState.downloaded => Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              small(l.filesActionOpen, LucideIcons.externalLink, onOpen),
              if (canReveal && onReveal != null)
                IconBtn(
                    icon: LucideIcons.folder,
                    tooltip: l.filesActionReveal,
                    onPressed: onReveal),
              ?more,
            ]),
        FileTileState.uploadFailed || FileTileState.downloadFailed => Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              small(l.filesActionRetry, LucideIcons.refreshCw, onRetry),
              ?more,
            ]),
        _ => more,
      },
    ].nonNulls.toList();
  }
}
