import 'dart:io';

import 'package:buffer_core/buffer_core.dart'
    show FileSource, FilesEngine, LocalFileSource, UploadRecord;
import 'package:file_picker/file_picker.dart' as fp;
import 'package:file_selector/file_selector.dart' as fs;
import 'package:flutter/foundation.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart' as pp;
import 'package:share_plus/share_plus.dart';

import '../ui/util/file_kinds.dart' show mimeForName;
import 'native_files.dart';
import 'platform_interfaces.dart';
import 'windows_shell.dart';

/// Real [FileSystemService].
///
/// * Picking: file_selector `openFiles` on desktop; on Android the SAF
///   picker of MainActivity.kt (`content://` URIs streamed chunk by chunk
///   by [ContentUriSource]: no cache copy, no bytes in memory); on iOS
///   file_picker (the document picker imports a copy into tmp — an APFS
///   clone for local files — deleted by [releaseSource] after the upload).
/// * Default folder: `~/Downloads/Buffer` (desktop; sandboxed macOS needs
///   `files.downloads.read-write`), public `Download/Buffer` on Android
///   (direct paths under scoped storage, Android 10+ with
///   requestLegacyExternalStorage, ≤ 9 with WRITE_EXTERNAL_STORAGE; falls
///   back to the app-specific downloads folder when not writable), app
///   Documents on iOS (visible in «Файлы» via UIFileSharingEnabled).
/// * «Скачать в…»: file_selector `getSaveLocation` on desktop; on mobile
///   the file is downloaded to a scratch folder and handed to
///   [NativeFiles.saveAs]: SAF ACTION_CREATE_DOCUMENT + chunked copy on
///   Android, `UIDocumentPickerViewController(forExporting:)` moving the
///   file on iOS (never read into memory).
/// * Open: open_filex; `ShellExecuteW` on Windows (open_filex runs
///   `cmd /c start`, which would interpret `&`, `^`, `%` in peer-chosen
///   file names); reveal: `open -R` / `explorer /select,` / xdg-open of
///   the folder; share: share_plus.
class IoFileSystem implements FileSystemService {
  IoFileSystem({required this.desktop, NativeFiles? native})
      : _native = native ?? (desktop ? null : NativeFiles());

  final bool desktop;
  final NativeFiles? _native;
  bool get _android => !desktop && Platform.isAndroid;

  @override
  Future<List<PickedFile>> pickFiles() async {
    if (desktop) {
      final files = await fs.openFiles();
      final out = <PickedFile>[];
      for (final f in files) {
        final p = await stat(f.path, name: f.name);
        if (p != null) out.add(p);
      }
      return out;
    }
    if (_android) return _native!.pick();
    final r = await fp.FilePicker.pickFiles(allowMultiple: true);
    if (r == null) return const [];
    return [
      for (final f in r.files)
        if (f.path != null)
          PickedFile(
              path: f.path!,
              name: f.name,
              size: f.size,
              mime: mimeForName(f.name)),
    ];
  }

  @override
  Future<PickedFile?> stat(String path, {String? name, String? mime}) async {
    if (isContentUri(path)) {
      final f = await _native?.stat(path);
      if (f == null) return null;
      return PickedFile(
          path: f.path,
          name: name ?? f.name,
          size: f.size,
          mime: f.mime.isNotEmpty
              ? f.mime
              : (mime == null || mime.isEmpty ? mimeForName(f.name) : mime));
    }
    final st = await FileStat.stat(path);
    final base = name ?? path.split(Platform.pathSeparator).last;
    switch (st.type) {
      case FileSystemEntityType.directory:
        return PickedFile(path: path, name: base, size: 0, isDirectory: true);
      case FileSystemEntityType.file:
        return PickedFile(
            path: path,
            name: base,
            size: st.size,
            mime: (mime == null || mime.isEmpty) ? mimeForName(base) : mime);
      default:
        return null;
    }
  }

  @override
  Future<FileSource> openSource(PickedFile f) async {
    if (isContentUri(f.path)) {
      if (f.size < 0) {
        throw FileSystemException('unknown size', f.path);
      }
      return ContentUriSource(_native!, f.path,
          name: f.name, size: f.size, mime: f.mime);
    }
    return LocalFileSource.open(f.path, name: f.name, mime: f.mime);
  }

  @override
  Future<FileSource?> resolveUploadSource(UploadRecord r) async {
    final key = r.sourceKey;
    if (key == null) return null;
    if (!isContentUri(key)) return FilesEngine.defaultUploadSource(r);
    final native = _native;
    if (native == null) return null;
    try {
      final f = await native.stat(key);
      if (f == null || f.size != r.size) return null;
      return ContentUriSource(native, key,
          name: r.name, size: r.size, mime: r.mime);
    } on Object {
      return null; // grant gone (shared stream) or document deleted
    }
  }

  @override
  Future<void> releaseSource(PickedFile f) async {
    if (isContentUri(f.path)) {
      try {
        await _native?.release(f.path);
      } on Object {
        // best effort
      }
      return;
    }
    if (desktop) return;
    try {
      final tmp = (await pp.getTemporaryDirectory()).path;
      final export = await temporaryDirectory();
      if (f.path.startsWith(tmp) &&
          (export == null || !f.path.startsWith(export))) {
        await File(f.path).delete();
      }
    } on Object {
      // best effort; the OS purges tmp eventually
    }
  }

  @override
  bool get canChooseSaveLocation => desktop;

  @override
  Future<String?> chooseSaveLocation(String suggestedName) async {
    final loc = await fs.getSaveLocation(suggestedName: suggestedName);
    return loc?.path;
  }

  @override
  bool get canChooseDirectory => desktop;

  @override
  Future<String?> chooseDirectory({String? initial}) =>
      fs.getDirectoryPath(initialDirectory: initial);

  @override
  Future<String?> defaultDownloadDirectory() async {
    try {
      if (desktop) {
        final d = await pp.getDownloadsDirectory();
        final base = d?.path ??
            '${Platform.environment['HOME'] ?? Platform.environment['USERPROFILE']}'
                '${Platform.pathSeparator}Downloads';
        return '$base${Platform.pathSeparator}Remote Buffer';
      }
      if (Platform.isAndroid) return await _androidDownloads();
      final docs = await pp.getApplicationDocumentsDirectory();
      return docs.path;
    } on Object catch (e) {
      debugPrint('downloads dir: $e');
      return null;
    }
  }

  Future<String?> _androidDownloads() async {
    const public = '/storage/emulated/0/Download/Remote Buffer';
    try {
      await Directory(public).create(recursive: true);
      final probe = File('$public/.buffer-probe');
      await probe.writeAsString('');
      await probe.delete();
      return public;
    } on Object {
      final dirs = await pp.getExternalStorageDirectories(
          type: pp.StorageDirectory.downloads);
      return dirs == null || dirs.isEmpty ? null : dirs.first.path;
    }
  }

  @override
  Future<void> ensureDirectory(String directory) async {
    await Directory(directory).create(recursive: true);
  }

  @override
  Future<String?> temporaryDirectory() async {
    final t = await pp.getTemporaryDirectory();
    final d = Directory('${t.path}${Platform.pathSeparator}buffer-export');
    await d.create(recursive: true);
    return d.path;
  }

  @override
  Future<bool> exportFile(String path, String name) =>
      _native!.saveAs(path, name, mimeForName(name));

  @override
  bool exists(String path) =>
      // SAF documents cannot be stat-ed here: assume they are still there.
      isContentUri(path) || File(path).existsSync();

  @override
  Future<void> delete(String path) async {
    try {
      await File(path).delete();
    } on FileSystemException {
      // already gone
    }
  }

  @override
  Future<void> markDownloaded(String path) => writeMarkOfTheWeb(path);

  @override
  Future<bool> open(String path) async {
    if (Platform.isWindows) {
      if (!File(path).existsSync()) return false;
      return windowsShellOpen(path);
    }
    final r = await OpenFilex.open(path);
    return r.type == ResultType.done;
  }

  @override
  bool get canReveal => desktop;

  @override
  Future<bool> reveal(String path) async {
    try {
      final ProcessResult r;
      if (Platform.isMacOS) {
        r = await Process.run('open', ['-R', path]);
      } else if (Platform.isWindows) {
        r = await Process.run('explorer.exe', ['/select,', path]);
        return true; // explorer exits with 1 even on success
      } else {
        r = await Process.run('xdg-open', [File(path).parent.path]);
      }
      return r.exitCode == 0;
    } on Object {
      return false;
    }
  }

  @override
  Future<bool> share(String path) async {
    final r = await SharePlus.instance.share(ShareParams(files: [XFile(path)]));
    return r.status != ShareResultStatus.unavailable;
  }
}
