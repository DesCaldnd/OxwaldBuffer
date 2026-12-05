import 'dart:async';
import 'dart:convert';

import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ecosystem/buffer_account.dart';
import '../platform/platform_interfaces.dart';
import '../ui/util/file_kinds.dart' show isRiskyToOpen;
import 'action_result.dart';
import 'client_state_provider.dart';
import 'core_providers.dart';
import 'settings.dart';

/// Mirrors [BufferClient.files] (the files feed of the active namespace).
class FilesStateNotifier extends Notifier<FilesState> {
  @override
  FilesState build() {
    final files = ref.watch(bufferClientProvider).files;
    final sub = files.states.listen((s) => state = s);
    ref.onDispose(sub.cancel);
    return files.state;
  }
}

final filesStateProvider =
    NotifierProvider<FilesStateNotifier, FilesState>(FilesStateNotifier.new);

/// False only for pre-v1.1 servers: the whole feature (tab, drop, share)
/// is hidden then.
final filesSupportedProvider = Provider<bool>(
    (ref) => ref.watch(filesStateProvider.select((s) => s.supported)) != false);

/// Toast / notification events of the files feed.
final fileEventsProvider = StreamProvider<FileEvent>(
    (ref) => ref.watch(bufferClientProvider).files.events);

/// Per-namespace time of the newest file the user has seen in S16 (badge
/// «N новых»); persisted.
class FilesSeenNotifier extends Notifier<Map<String, DateTime>> {
  static const storageKey = 'buffer.files_seen';

  @override
  Map<String, DateTime> build() {
    _load();
    return const {};
  }

  Future<void> _load() async {
    final raw = await ref.read(kvStoreProvider).read(storageKey);
    if (raw == null) return;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      state = {
        ...{
          for (final e in j.entries)
            if (e.value is int)
              e.key: DateTime.fromMillisecondsSinceEpoch(e.value as int),
        },
        ...state,
      };
    } on Object {
      // corrupt: everything counts as new
    }
  }

  /// Marks every file of the active namespace as seen.
  Future<void> markSeen() async {
    final ns = ref.read(activeNamespaceProvider)?.id;
    if (ns == null) return;
    final items = ref.read(filesStateProvider).items;
    DateTime? newest;
    for (final i in items) {
      if (i.fromSelf) continue;
      if (newest == null || i.time.isAfter(newest)) newest = i.time;
    }
    if (newest == null) return;
    final cur = state[ns];
    if (cur != null && !newest.isAfter(cur)) return;
    state = {...state, ns: newest};
    await ref.read(kvStoreProvider).write(storageKey,
        jsonEncode({for (final e in state.entries) e.key: e.value.millisecondsSinceEpoch}));
  }
}

final filesSeenProvider =
    NotifierProvider<FilesSeenNotifier, Map<String, DateTime>>(
        FilesSeenNotifier.new);

bool isNewFile(FileItem i, DateTime? seen) =>
    !i.fromSelf &&
    i.status != FileItemStatus.expired &&
    i.status != FileItemStatus.uploading &&
    i.status != FileItemStatus.uploadFailed &&
    (seen == null || i.time.isAfter(seen));

/// Files of others not yet seen in S16 (tab badge, sidebar pill).
final newFilesCountProvider = Provider<int>((ref) {
  final ns = ref.watch(activeNamespaceProvider)?.id;
  final seen = ns == null ? null : ref.watch(filesSeenProvider)[ns];
  return ref
      .watch(filesStateProvider.select((s) => s.items))
      .where((i) => isNewFile(i, seen))
      .length;
});

/// Where downloads of this device went (file id → path), so «Открыть»
/// survives restarts; persisted, fed by [FileDownloadedEvent]s.
class DownloadedFilesNotifier extends Notifier<Map<String, String>> {
  static const storageKey = 'buffer.files_downloaded';

  @override
  Map<String, String> build() {
    final sub = ref
        .watch(bufferClientProvider)
        .files
        .events
        .listen((e) {
      if (e is FileDownloadedEvent) {
        // A scratch copy for «Скачать в…» (mobile) is deleted once exported.
        if (ref.read(fileActionsProvider).exporting.contains(e.item.id)) {
          return;
        }
        // Mark of the Web (Windows) before anything can open the file.
        ref
            .read(platformServicesProvider)
            .fileSystem
            .markDownloaded(e.path)
            .ignore();
        remember(e.item.id, e.path);
      }
      if (e is FileDeletedEvent) forget(e.fileId);
    });
    ref.onDispose(sub.cancel);
    // Nearby devices may download these copies from us (LAN delivery):
    // the core re-encrypts and verifies a copy before sending any of it.
    final client = ref.watch(bufferClientProvider);
    var alive = true;
    client.resolveLocalCopy = (id) async => alive ? state[id] : null;
    ref.onDispose(() {
      alive = false;
      client.resolveLocalCopy = null;
    });
    _load();
    return const {};
  }

  Future<void> _load() async {
    final raw = await ref.read(kvStoreProvider).read(storageKey);
    if (raw != null) {
      try {
        final j = jsonDecode(raw) as Map<String, dynamic>;
        state = {
          for (final e in j.entries)
            if (e.value is String) e.key: e.value as String,
          ...state,
        };
      } on Object {
        // ignore
      }
    }
    await validate();
  }

  Future<void> _save() => ref
      .read(kvStoreProvider)
      .write(storageKey, jsonEncode(state));

  Future<void> remember(String id, String path) async {
    state = {...state, id: path};
    await _save();
  }

  /// Keeps the path (the local copy stays) but drops very old entries of
  /// deleted files to bound the map.
  Future<void> forget(String id) async {
    if (!state.containsKey(id) || state.length < 200) return;
    state = {...state}..remove(id);
    await _save();
  }

  /// The saved copy of [id] is gone (deleted or moved outside the app):
  /// forgets it here and in the feed, so the file offers «Скачать» again.
  Future<void> drop(String id) async {
    ref.read(bufferClientProvider).files.forgetDownload(id);
    if (!state.containsKey(id)) return;
    state = {...state}..remove(id);
    await _save();
  }

  /// [drop]s every download whose saved copy no longer exists. Runs after
  /// loading, when S16 / S19 open and when the app returns to the
  /// foreground.
  Future<void> validate() async {
    final fs = ref.read(platformServicesProvider).fileSystem;
    final files = ref.read(bufferClientProvider).files;
    for (final i in files.state.items) {
      final t = i.transfer;
      if (t != null &&
          t.direction == TransferDirection.download &&
          t.phase == TransferPhase.completed &&
          t.savedPath != null &&
          !fs.exists(t.savedPath!)) {
        files.forgetDownload(i.id);
      }
    }
    final gone = {
      for (final e in state.entries)
        if (!fs.exists(e.value)) e.key,
    };
    if (gone.isEmpty) return;
    state = {...state}..removeWhere((id, _) => gone.contains(id));
    await _save();
  }
}

final downloadedFilesProvider =
    NotifierProvider<DownloadedFilesNotifier, Map<String, String>>(
        DownloadedFilesNotifier.new);

/// Local path of a downloaded file (null when not downloaded here).
String? savedPathOf(FileItem item, Map<String, String> downloaded) {
  final t = item.transfer;
  if (t != null &&
      t.direction == TransferDirection.download &&
      t.phase == TransferPhase.completed &&
      t.savedPath != null) {
    return t.savedPath;
  }
  return downloaded[item.id];
}

/// Download folder: the one chosen in S12 or the platform default
/// (`~/Downloads/Buffer`, Android `Download/Buffer`, iOS Documents).
final downloadDirectoryProvider = FutureProvider<String?>((ref) async {
  final custom =
      ref.watch(settingsProvider.select((s) => s.downloadDirectory));
  if (custom != null) return custom;
  return ref
      .watch(platformServicesProvider)
      .fileSystem
      .defaultDownloadDirectory();
});

// ------------------------------------------------------------ upload plan

/// Why a file cannot be sent (S17 / S18).
enum UploadIssue { tooLarge, quota, folder }

/// Why nothing can be sent to the active namespace right now (S17).
enum UploadBlock { needsLogin, waitingKey, unsupported }

class UploadCandidate {
  const UploadCandidate(this.file, [this.issue]);
  final PickedFile file;
  final UploadIssue? issue;
  bool get ok => issue == null;
}

/// Pre-flight check of files to upload against the server limits and the
/// free quota (README §7.5: size / quota errors before sending).
class UploadPlan {
  const UploadPlan({
    required this.items,
    required this.maxFileBytes,
    required this.freeBytes,
    required this.quotaBytes,
    this.block,
  });

  final List<UploadCandidate> items;
  final int maxFileBytes;

  /// -1 = unknown quota.
  final int freeBytes;
  final int quotaBytes;
  final UploadBlock? block;

  List<UploadCandidate> get accepted =>
      block != null ? const [] : [for (final i in items) if (i.ok) i];
  List<UploadCandidate> get rejected => [for (final i in items) if (!i.ok) i];
  int get totalBytes => items.fold(0, (a, i) => a + i.file.size);
  int get acceptedBytes => accepted.fold(0, (a, i) => a + i.file.size);
  bool get allowed => block == null && accepted.isNotEmpty;
  bool get partial => allowed && rejected.isNotEmpty;

  /// The issue to headline when nothing can be sent.
  UploadIssue? get mainIssue => rejected.isEmpty ? null : rejected.first.issue;
}

UploadPlan planUploads(List<PickedFile> files, FilesState s,
    {UploadBlock? block}) {
  final q = s.quota;
  var free = q.quotaBytes == 0 ? -1 : q.freeBytes;
  final items = <UploadCandidate>[];
  for (final f in files) {
    if (f.isDirectory) {
      items.add(UploadCandidate(f, UploadIssue.folder));
    } else if (s.maxFileBytes > 0 && f.size > s.maxFileBytes) {
      items.add(UploadCandidate(f, UploadIssue.tooLarge));
    } else if (free >= 0 && f.size > free) {
      items.add(UploadCandidate(f, UploadIssue.quota));
    } else {
      if (free >= 0) free -= f.size;
      items.add(UploadCandidate(f));
    }
  }
  return UploadPlan(
    items: items,
    maxFileBytes: s.maxFileBytes,
    freeBytes: q.quotaBytes == 0 ? -1 : q.freeBytes,
    quotaBytes: q.quotaBytes,
    block: block ?? (s.supported == false ? UploadBlock.unsupported : null),
  );
}

/// Whether the active namespace can take uploads right now.
final uploadBlockProvider = Provider<UploadBlock?>((ref) {
  final s = ref.watch(clientStateProvider);
  if (ref.watch(filesStateProvider.select((f) => f.supported)) == false) {
    return UploadBlock.unsupported;
  }
  if (s.active == null || s.session.status != SessionStatus.active) {
    return UploadBlock.needsLogin;
  }
  if (s.waitingForKey) return UploadBlock.waitingKey;
  return null;
});

// ---------------------------------------------------------------- actions

ActionResult _issueResult(UploadIssue issue, PickedFile f, UploadPlan p,
        String ns) =>
    switch (issue) {
      UploadIssue.tooLarge => ActionResult.fail(ActionMessage.fileTooLarge,
          args: {'size': f.size, 'max': p.maxFileBytes}),
      UploadIssue.quota => ActionResult.fail(ActionMessage.filesQuota,
          args: {'ns': ns, 'free': p.freeBytes, 'total': p.quotaBytes}),
      UploadIssue.folder => const ActionResult.fail(ActionMessage.fileFolder),
    };

/// Files feed actions (S16–S19). Never throw; `null` = nothing to report
/// (cancelled picker, success reported by an event toast).
class FileActions {
  FileActions(this.ref);
  final Ref ref;

  /// Ids downloaded to a scratch folder for a mobile «Скачать в…» export
  /// (no «Скачано» toast for them).
  final exporting = <String>{};

  BufferFiles get _files => ref.read(bufferClientProvider).files;
  FileSystemService get _fs => ref.read(platformServicesProvider).fileSystem;
  String get _ns => ref.read(activeNamespaceProvider)?.label ?? '';

  /// «Отправить файл»: system picker → [uploadFiles].
  Future<ActionResult?> pickAndUpload() async {
    final List<PickedFile> picked;
    try {
      picked = await _fs.pickFiles();
    } on Object catch (e) {
      debugPrint('pickFiles: $e');
      return const ActionResult.fail(ActionMessage.fileIo);
    }
    if (picked.isEmpty) return null;
    return uploadFiles(picked);
  }

  /// Starts uploads of the acceptable [files] (each independent; progress
  /// and failures show in the feed). Returns «Отправка N файлов» or the
  /// reason nothing was sent.
  Future<ActionResult> uploadFiles(List<PickedFile> files) async {
    final plan = planUploads(files, ref.read(filesStateProvider),
        block: ref.read(uploadBlockProvider));
    return startPlan(plan);
  }

  Future<ActionResult> startPlan(UploadPlan plan) async {
    final ns = _ns;
    if (plan.block != null) {
      return switch (plan.block!) {
        UploadBlock.needsLogin =>
          const ActionResult.fail(ActionMessage.sessionEnded),
        UploadBlock.waitingKey =>
          const ActionResult.fail(ActionMessage.missingKey),
        UploadBlock.unsupported =>
          const ActionResult.fail(ActionMessage.filesUnsupported),
      };
    }
    final account = ref.read(bufferAccountProvider);
    final scope = ref.read(activeNamespaceProvider);
    var delegated = 0;
    if (account?.principal != null && scope != null) {
      for (final candidate in plan.rejected) {
        if (candidate.issue != UploadIssue.tooLarge) continue;
        final file = candidate.file;
        if (await account!.intents.handoffLargeFile(file.path, file.name, file.mime,
            namespace: scope.name)) {
          delegated++;
        }
      }
    }
    if (plan.accepted.isEmpty) {
      if (delegated > 0) return const ActionResult(ActionMessage.fileHandedOff);
      final r = plan.rejected.first;
      return _issueResult(r.issue!, r.file, plan, ns);
    }
    var started = 0;
    Object? firstError;
    for (final c in plan.accepted) {
      try {
        final src = await _fs.openSource(c.file);
        started++;
        // Temporary picker copies (iOS) are deleted once sent or cancelled;
        // kept after a failure so «Повторить» can re-read them.
        unawaited(_files.upload(src).then<void>((_) => _fs.releaseSource(c.file),
            onError: (Object e) {
          if (e is FileTransferCancelledException) {
            return _fs.releaseSource(c.file);
          }
          debugPrint('upload ${c.file.name}: $e');
        }));
      } on Object catch (e) {
        firstError ??= e;
      }
    }
    if (started == 0) {
      return firstError is FileFailure
          ? fileFailureOf(firstError)
          : const ActionResult.fail(ActionMessage.fileIo);
    }
    return ActionResult(ActionMessage.filesSending,
        args: {'n': started, 'ns': ns});
  }

  /// «Скачать» ([choose] = «Скачать в…», also when «Всегда спрашивать»).
  Future<ActionResult?> download(FileItem item, {bool choose = false}) async {
    final ask = choose || ref.read(settingsProvider).askWhereToSave;
    try {
      if (ask && _fs.canChooseSaveLocation) {
        final name = _files.suggestedName(item.id) ?? item.name ?? 'file';
        final path = await _fs.chooseSaveLocation(name);
        if (path == null) return null;
        await _files.download(item.id, exactPath: path);
        return null;
      }
      if (ask) {
        // Mobile: scratch download → system save dialog (SAF / documents).
        final tmp = await _fs.temporaryDirectory();
        if (tmp == null) return const ActionResult.fail(ActionMessage.fileIo);
        exporting.add(item.id);
        try {
          final p = await _files.download(item.id, directory: tmp);
          final name = _files.suggestedName(item.id) ?? item.name ?? 'file';
          final bool saved;
          try {
            saved = await _fs.exportFile(p, name);
          } finally {
            // Never leave the decrypted scratch copy behind.
            await _fs.delete(p);
            _files.forgetDownload(item.id);
          }
          return saved
              ? ActionResult(ActionMessage.fileSaved, args: {'name': name})
              : null;
        } finally {
          exporting.remove(item.id);
        }
      }
      final dir = await ref.read(downloadDirectoryProvider.future);
      if (dir == null) return const ActionResult.fail(ActionMessage.fileIo);
      await _fs.ensureDirectory(dir);
      await _files.download(item.id, directory: dir);
      return null;
    } on FileTransferCancelledException {
      return null;
    } on FileFailure catch (e) {
      return fileFailureOf(e);
    } on Object catch (e) {
      debugPrint('download: $e');
      return const ActionResult.fail(ActionMessage.fileIo);
    }
  }

  /// `x` on an upload/download in progress.
  Future<void> cancel(String id) async {
    try {
      await _files.cancel(id);
    } on Object catch (e) {
      debugPrint('cancel: $e');
    }
  }

  /// «Повторить» (failed upload or download) / «Продолжить» (paused).
  Future<ActionResult?> retry(FileItem item) async {
    if (item.status == FileItemStatus.uploadFailed) {
      try {
        unawaited(_files.retryUpload(item.id).then<void>((_) {},
            onError: (Object e) => debugPrint('retry: $e')));
        return null;
      } on Object catch (e) {
        return failureOf(e);
      }
    }
    return download(item);
  }

  /// «Удалить у всех» / «Убрать из списка».
  Future<ActionResult> delete(String id) async {
    try {
      await _files.delete(id);
      return const ActionResult(ActionMessage.fileDeleted);
    } on Object catch (e) {
      return failureOf(e);
    }
  }

  String? _path(FileItem item) =>
      savedPathOf(item, ref.read(downloadedFilesProvider));

  /// The saved copy of [item] was deleted or moved outside the app: forgets
  /// it and downloads the file again (into the download folder).
  Future<ActionResult?> _redownload(FileItem item) async {
    await ref.read(downloadedFilesProvider.notifier).drop(item.id);
    return download(item);
  }

  /// «Открыть» a downloaded file (downloads it when there is no local copy).
  /// Files that can run code ([isRiskyToOpen]) are opened only after
  /// [confirmRisky] (a warning dialog) returns true; without it they are
  /// not opened at all.
  Future<ActionResult?> open(FileItem item,
      {Future<bool> Function(String name)? confirmRisky}) async {
    final p = _path(item);
    if (p == null) return download(item);
    if (!_fs.exists(p)) return _redownload(item);
    return openPath(p, confirmRisky: confirmRisky);
  }

  /// [open] for a known local [path] (toast «Открыть» after a download).
  Future<ActionResult?> openPath(String path,
      {Future<bool> Function(String name)? confirmRisky}) async {
    final p = path;
    final name = p.split(RegExp(r'[/\\]')).last;
    if (isRiskyToOpen(name) &&
        (confirmRisky == null || !await confirmRisky(name))) {
      return null;
    }
    try {
      final account = ref.read(bufferAccountProvider);
      if (account?.principal != null && _fs.exists(p) &&
          await account!.intents.openFile(p)) {
        return null;
      }
      if (await _fs.open(p)) return null;
    } on Object catch (e) {
      debugPrint('open: $e');
    }
    return const ActionResult.fail(ActionMessage.fileOpenFailed);
  }

  /// «Показать в папке».
  Future<ActionResult?> reveal(FileItem item) async {
    final p = _path(item);
    if (p == null) return null;
    if (!_fs.exists(p)) return _redownload(item);
    try {
      if (await _fs.reveal(p)) return null;
    } on Object catch (e) {
      debugPrint('reveal: $e');
    }
    return const ActionResult.fail(ActionMessage.fileOpenFailed);
  }

  /// «Поделиться…» (mobile).
  Future<ActionResult?> share(FileItem item) async {
    final p = _path(item);
    if (p == null) return null;
    if (!_fs.exists(p)) return _redownload(item);
    try {
      await _fs.share(p);
      return null;
    } on Object catch (e) {
      debugPrint('share: $e');
      return const ActionResult.fail(ActionMessage.fileOpenFailed);
    }
  }
}

final fileActionsProvider = Provider<FileActions>(FileActions.new);
