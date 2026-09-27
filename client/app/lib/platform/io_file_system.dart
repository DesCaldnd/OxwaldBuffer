import 'dart:io';

import 'package:buffer_core/buffer_core.dart' show FileSource, LocalFileSource;
import 'package:file_picker/file_picker.dart' as fp;
import 'package:file_selector/file_selector.dart' as fs;
import 'package:flutter/foundation.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart' as pp;
import 'package:share_plus/share_plus.dart';

import '../ui/util/file_kinds.dart' show mimeForName;
import 'platform_interfaces.dart';

/// Real [FileSystemService].
///
/// * Picking: file_selector `openFiles` on desktop; file_picker on mobile
///   (file_selector_android returns file bytes in memory, file_picker copies
///   to a cache file with a path, which the upload streams).
/// * Default folder: `~/Downloads/Buffer` (desktop; sandboxed macOS needs
///   `files.downloads.read-write`), public `Download/Buffer` on Android
///   (direct paths under scoped storage, Android 10+ with
///   requestLegacyExternalStorage, ≤ 9 with WRITE_EXTERNAL_STORAGE; falls
///   back to the app-specific downloads folder when not writable), app
///   Documents on iOS (visible in «Файлы» via UIFileSharingEnabled).
/// * «Скачать в…»: file_selector `getSaveLocation` on desktop; on mobile
///   the file is downloaded to the cache and handed to file_picker
///   `saveFile` (SAF on Android / document picker on iOS — reads the file
///   into memory, fine for ≤ 100 MB).
/// * Open: open_filex; reveal: `open -R` / `explorer /select,` / xdg-open of
///   the folder; share: share_plus.
class IoFileSystem implements FileSystemService {
  IoFileSystem({required this.desktop});

  final bool desktop;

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
  Future<FileSource> openSource(PickedFile f) =>
      LocalFileSource.open(f.path, name: f.name, mime: f.mime);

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
        return '$base${Platform.pathSeparator}Buffer';
      }
      if (Platform.isAndroid) return _androidDownloads();
      final docs = await pp.getApplicationDocumentsDirectory();
      return docs.path;
    } on Object catch (e) {
      debugPrint('downloads dir: $e');
      return null;
    }
  }

  Future<String?> _androidDownloads() async {
    const public = '/storage/emulated/0/Download/Buffer';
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
  Future<bool> exportFile(String path, String name) async {
    final bytes = await File(path).readAsBytes();
    final r = await fp.FilePicker.saveFile(fileName: name, bytes: bytes);
    return r != null;
  }

  @override
  bool exists(String path) => File(path).existsSync();

  @override
  Future<void> delete(String path) async {
    try {
      await File(path).delete();
    } on FileSystemException {
      // already gone
    }
  }

  @override
  Future<bool> open(String path) async {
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
