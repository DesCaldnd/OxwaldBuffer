import 'dart:async';
import 'dart:typed_data';

import 'package:buffer_core/buffer_core.dart'
    show ClipPayload, FileSource, MemoryFileSource, UploadRecord;

import 'platform_interfaces.dart';

/// No-op implementations for mobile / tests / unsupported platforms.
class NoopClipboardWatcher implements ClipboardWatcherService {
  @override
  Stream<void> get changes => const Stream.empty();
  @override
  Future<void> start() async {}
  @override
  Future<void> stop() async {}
}

class NoopHotkeys implements HotkeyService {
  @override
  Future<void> registerAll(Map<HotkeyAction, HotkeyBinding> b, void Function(HotkeyAction) f) async {}
  @override
  Future<void> unregisterAll() async {}
}

class NoopTray implements TrayService {
  @override
  Future<void> init() async {}
  @override
  Future<void> update(TrayModel model) async {}
  @override
  Stream<TrayCommand> get commands => const Stream.empty();
}

class NoopWindow implements WindowService {
  @override
  Future<void> init() async {}
  @override
  Future<void> show() async {}
  @override
  Future<void> hide() async {}
  @override
  Future<bool> isVisible() async => true;
  @override
  Future<void> setMinimizeToTray(bool enabled) async {}
  @override
  Future<void> quit() async {}
}

class NoopNotifications implements NotificationService {
  @override
  Future<void> init() async {}
  @override
  Future<void> show({required String title, required String body}) async {}
}

class NoopAutostart implements AutostartService {
  @override
  Future<void> setEnabled(bool enabled) async {}
}

class NoopFileSaver implements FileSaver {
  @override
  Future<String?> saveImage(Uint8List bytes, String mime) async => null;
}

class NoopConnectivity implements ConnectivityService {
  const NoopConnectivity();
  @override
  Stream<bool> get changes => const Stream.empty();
}

/// In-memory clipboard (tests, fallback).
class MemoryClipboard implements ClipboardService {
  ClipPayload? content;
  bool concealed = false;

  /// The last [write] was marked sensitive.
  bool sensitive = false;

  /// Number of [clear] calls.
  var clears = 0;

  /// Rich text next to [content] (set by tests, or by [write] of an HTML
  /// clip).
  ClipboardHtml? html;

  /// Thrown by [snapshot] when set (an unreadable clipboard).
  Object? readError;

  @override
  Future<ClipPayload?> read({bool preferImage = true}) async => content;

  /// Like a real clipboard: an HTML clip becomes plain text [content] +
  /// [html].
  @override
  Future<void> clear() async {
    clears++;
    content = null;
    html = null;
    sensitive = false;
  }

  @override
  Future<void> write(ClipPayload payload, {bool sensitive = false}) async {
    this.sensitive = sensitive;
    final d = ClipboardWriteData.of(payload);
    if (d.html == null) {
      content = payload;
      html = null;
    } else {
      content = ClipPayload.text(d.plainText!);
      html = ClipboardHtml(html: d.html!, plainText: d.plainText!);
    }
  }

  @override
  Future<ClipboardSnapshot> snapshot(
      {bool preferImage = true, bool skipConcealed = false}) async {
    final e = readError;
    if (e != null) throw e;
    if (concealed && skipConcealed) {
      return const ClipboardSnapshot(null, concealed: true);
    }
    return ClipboardSnapshot(content,
        concealed: concealed, html: content?.isImage == true ? null : html);
  }
}

/// In-memory [FileSystemService] (tests, unsupported platforms): returns
/// [picks] from the picker, "files" live in [files], every call is
/// recorded in [calls] (e.g. `open:/Downloads/a.pdf`).
class MemoryFileSystem implements FileSystemService {
  MemoryFileSystem({
    this.desktop = true,
    this.downloads = '/Downloads/Remote Buffer',
  });

  final bool desktop;
  String? downloads;
  final calls = <String>[];

  /// Result of the next [pickFiles] calls.
  List<PickedFile> picks = const [];

  /// Result of [chooseSaveLocation] / [chooseDirectory].
  String? saveLocation;
  String? directory;
  bool exportResult = true;

  /// Thrown by the next [exportFile] calls when set.
  Object? exportError;

  /// Known files (path → bytes); [stat] and [openSource] use them.
  final files = <String, Uint8List>{};

  /// Paths that do not exist (e.g. a download deleted in the file manager):
  /// [exists] is false and [open] / [reveal] fail for them. Downloads are
  /// written elsewhere (`FakeBufferFiles.storage`), so any other path
  /// exists. [delete] adds to it.
  final missing = <String>{};
  final directories = <String>{};

  @override
  Future<List<PickedFile>> pickFiles() async {
    calls.add('pickFiles');
    return picks;
  }

  @override
  Future<PickedFile?> stat(String path, {String? name, String? mime}) async {
    final base = name ?? path.split(RegExp(r'[/\\]')).last;
    if (directories.contains(path)) {
      return PickedFile(path: path, name: base, size: 0, isDirectory: true);
    }
    final b = files[path];
    if (b == null) return null;
    return PickedFile(path: path, name: base, size: b.length, mime: mime ?? '');
  }

  @override
  Future<FileSource> openSource(PickedFile f) async {
    final b = files[f.path];
    if (b != null) return MemoryFileSource(f.name, b, mime: f.mime);
    return SizedFileSource(f.name, f.size, mime: f.mime);
  }

  @override
  Future<void> releaseSource(PickedFile f) async =>
      calls.add('release:${f.path}');

  @override
  Future<FileSource?> resolveUploadSource(UploadRecord r) async {
    calls.add('resolve:${r.sourceKey}');
    final b = files[r.sourceKey];
    if (b == null || b.length != r.size) return null;
    return MemoryFileSource(r.name, b, mime: r.mime);
  }

  @override
  bool get canChooseSaveLocation => desktop;
  @override
  Future<String?> chooseSaveLocation(String suggestedName) async {
    calls.add('chooseSaveLocation:$suggestedName');
    return saveLocation;
  }

  @override
  bool get canChooseDirectory => desktop;
  @override
  Future<String?> chooseDirectory({String? initial}) async {
    calls.add('chooseDirectory');
    return directory;
  }

  @override
  Future<String?> defaultDownloadDirectory() async => downloads;
  @override
  Future<void> ensureDirectory(String directory) async =>
      calls.add('ensureDirectory:$directory');
  @override
  Future<String?> temporaryDirectory() async => '/tmp';

  @override
  Future<bool> exportFile(String path, String name) async {
    calls.add('export:$path:$name');
    if (exportError case final e?) throw e;
    return exportResult;
  }

  @override
  bool exists(String path) => !missing.contains(path);
  @override
  Future<void> delete(String path) async {
    calls.add('delete:$path');
    files.remove(path);
    missing.add(path);
  }

  @override
  Future<void> markDownloaded(String path) async {
    calls.add('mark:$path');
  }

  @override
  Future<bool> open(String path) async {
    calls.add('open:$path');
    return exists(path);
  }

  @override
  bool get canReveal => desktop;
  @override
  Future<bool> reveal(String path) async {
    calls.add('reveal:$path');
    return exists(path);
  }

  @override
  Future<bool> share(String path) async {
    calls.add('share:$path');
    return true;
  }
}

/// [ShareIntentService] driven by tests ([push]); no-op in the app.
class MemoryShareIntents implements ShareIntentService {
  List<SharedPayload> initialItems = const [];
  final _ctl = StreamController<List<SharedPayload>>.broadcast();
  var resets = 0;

  void push(List<SharedPayload> items) => _ctl.add(items);

  @override
  Future<List<SharedPayload>> initial() async => initialItems;
  @override
  Stream<List<SharedPayload>> get stream => _ctl.stream;
  @override
  Future<void> reset() async => resets++;
}

/// A source that only claims [size] (zeros, produced lazily in 64 KiB
/// pieces): lets tests and fakes use 4 GiB files without allocating them.
class SizedFileSource implements FileSource {
  SizedFileSource(this.name, this.size, {this.mime = ''});
  @override
  final String name;
  @override
  final int size;
  @override
  final String mime;
  @override
  int get mtimeMs => 0;

  static final _zeros = Uint8List(64 * 1024);

  @override
  Stream<List<int>> openRead() async* {
    for (var left = size; left > 0; left -= _zeros.length) {
      yield left >= _zeros.length
          ? _zeros
          : Uint8List.sublistView(_zeros, 0, left);
    }
  }
}
