/// Source/target abstractions of file transfers, with `dart:io` and
/// in-memory implementations.
library;

import 'dart:async';
import 'dart:io' as io;
import 'dart:typed_data';

/// Something to upload. [openRead] may be called more than once (a retried
/// upload re-reads the source from the start) and MUST yield exactly
/// [size] bytes, otherwise the upload aborts (spec §13.4).
abstract interface class FileSource {
  /// Base name (no directories); sent encrypted.
  String get name;

  /// MIME type or '' / 'application/octet-stream' when unknown.
  String get mime;
  int get size;

  /// Modification time (Unix ms), 0 = unknown.
  int get mtimeMs;
  Stream<List<int>> openRead();
}

/// A [FileSource] that can be re-opened after an app restart (resumable
/// uploads, contract v1.2): [reopenKey] is persisted in the upload journal
/// and handed to `FilesEngine.resolveUploadSource` (the default resolver
/// treats it as a filesystem path and checks size and mtime).
abstract interface class ReopenableFileSource implements FileSource {
  /// Stable identity of the source (path, content URI, …).
  String get reopenKey;
}

/// A file on the local filesystem (desktop picker, drag & drop, share
/// sheet copies). Use [LocalFileSource.open] to stat it.
class LocalFileSource implements ReopenableFileSource {
  LocalFileSource(this.path,
      {required this.size, String? name, this.mime = '', this.mtimeMs = 0})
      : name = name ?? _basename(path);

  /// Stats [path] (size, mtime). [name] overrides the base name (e.g. the
  /// display name of a content URI copy).
  static Future<LocalFileSource> open(String path,
      {String? name, String mime = ''}) async {
    final st = await io.File(path).stat();
    if (st.type != io.FileSystemEntityType.file) {
      throw io.PathNotFoundException(path, const io.OSError('not a file'));
    }
    return LocalFileSource(path,
        size: st.size,
        name: name,
        mime: mime,
        mtimeMs: st.modified.millisecondsSinceEpoch);
  }

  final String path;

  @override
  String get reopenKey => path;

  @override
  final String name;
  @override
  final String mime;
  @override
  final int size;
  @override
  final int mtimeMs;

  @override
  Stream<List<int>> openRead() => io.File(path).openRead();
}

/// In-memory source (tests, clipboard-to-file, share of generated data).
class MemoryFileSource implements FileSource {
  MemoryFileSource(this.name, List<int> bytes,
      {this.mime = '', this.mtimeMs = 0, this.pieceSize = 64 * 1024})
      : bytes = Uint8List.fromList(bytes);

  @override
  final String name;
  @override
  final String mime;
  @override
  final int mtimeMs;
  final Uint8List bytes;
  final int pieceSize;

  @override
  int get size => bytes.length;

  @override
  Stream<List<int>> openRead() async* {
    if (bytes.isEmpty) return;
    for (var i = 0; i < bytes.length; i += pieceSize) {
      yield Uint8List.sublistView(
          bytes, i, i + pieceSize > bytes.length ? bytes.length : i + pieceSize);
    }
  }
}

String _basename(String path) {
  final i = path.lastIndexOf(RegExp(r'[/\\]'));
  return i < 0 ? path : path.substring(i + 1);
}

/// Append-only writer of a temporary download file.
abstract interface class FileSink {
  Future<void> add(List<int> data);

  /// Flush + fsync.
  Future<void> flush();
  Future<void> close();
}

/// Filesystem operations needed by downloads (temp file, resume, atomic
/// no-overwrite rename).
abstract interface class FileStorage {
  String join(String directory, String name);

  /// Length of [path] or null if it does not exist.
  Future<int?> length(String path);
  Future<bool> exists(String path);

  /// Opens [path] for appending after truncating it to [truncateTo] bytes
  /// (creating it, and missing parent directories, if needed).
  Future<FileSink> openAppend(String path, {required int truncateTo});

  /// Deletes [path] if it exists.
  Future<void> delete(String path);

  /// Moves [from] to [to]. Without [replace] an existing [to] is never
  /// overwritten: returns false instead.
  Future<bool> move(String from, String to, {bool replace = false});

  Future<void> setModified(String path, DateTime time);

  /// Contents of the file at [path] (fails when it does not exist).
  Stream<List<int>> openRead(String path);
}

/// `dart:io` implementation.
class LocalFileStorage implements FileStorage {
  const LocalFileStorage();

  @override
  String join(String directory, String name) {
    final sep = io.Platform.pathSeparator;
    if (directory.endsWith(sep) || directory.endsWith('/')) {
      return '$directory$name';
    }
    return '$directory$sep$name';
  }

  @override
  Future<int?> length(String path) async {
    final f = io.File(path);
    return await f.exists() ? f.length() : null;
  }

  @override
  Future<bool> exists(String path) async =>
      await io.FileSystemEntity.type(path) != io.FileSystemEntityType.notFound;

  @override
  Future<FileSink> openAppend(String path, {required int truncateTo}) async {
    final f = io.File(path);
    await f.parent.create(recursive: true);
    final raf = await f.open(mode: io.FileMode.append);
    await raf.truncate(truncateTo);
    await raf.setPosition(truncateTo);
    return _RafSink(raf);
  }

  @override
  Future<void> delete(String path) async {
    try {
      await io.File(path).delete();
    } on io.PathNotFoundException {
      // already gone
    }
  }

  @override
  Future<bool> move(String from, String to, {bool replace = false}) async {
    if (!replace) {
      // O_EXCL placeholder so a concurrent writer cannot be overwritten
      // (spec §13.6), then rename over our own placeholder.
      try {
        await io.File(to).create(exclusive: true);
      } on io.FileSystemException {
        return false;
      }
    }
    await io.File(from).rename(to);
    return true;
  }

  @override
  Future<void> setModified(String path, DateTime time) =>
      io.File(path).setLastModified(time);

  @override
  Stream<List<int>> openRead(String path) => io.File(path).openRead();
}

class _RafSink implements FileSink {
  _RafSink(this._raf);
  final io.RandomAccessFile _raf;

  @override
  Future<void> add(List<int> data) async => _raf.writeFrom(data);

  @override
  Future<void> flush() async => _raf.flush();

  @override
  Future<void> close() => _raf.close();
}

/// In-memory filesystem (tests and UI fakes).
class MemoryFileStorage implements FileStorage {
  final files = <String, Uint8List>{};
  final modified = <String, DateTime>{};

  /// Fault injection: throw on the next [openAppend] / [FileSink.add].
  Object? failNextWrite;

  @override
  String join(String directory, String name) =>
      directory.endsWith('/') ? '$directory$name' : '$directory/$name';

  @override
  Future<int?> length(String path) async => files[path]?.length;

  @override
  Future<bool> exists(String path) async => files.containsKey(path);

  @override
  Future<FileSink> openAppend(String path, {required int truncateTo}) async {
    final cur = files[path] ?? Uint8List(0);
    files[path] = Uint8List.fromList(
        cur.length > truncateTo ? cur.sublist(0, truncateTo) : cur);
    return _MemSink(this, path);
  }

  @override
  Future<void> delete(String path) async {
    files.remove(path);
  }

  @override
  Future<bool> move(String from, String to, {bool replace = false}) async {
    if (!replace && files.containsKey(to)) return false;
    final data = files.remove(from);
    if (data == null) throw StateError('no such file: $from');
    files[to] = data;
    return true;
  }

  @override
  Future<void> setModified(String path, DateTime time) async =>
      modified[path] = time;

  /// Number of [openRead] calls (tests).
  int reads = 0;

  @override
  Stream<List<int>> openRead(String path) async* {
    reads++;
    final data = files[path];
    if (data == null) throw StateError('no such file: $path');
    const piece = 7; // odd pieces: exercises re-chunking
    for (var o = 0; o < data.length; o += piece) {
      yield Uint8List.fromList(
        data.sublist(o, o + piece < data.length ? o + piece : data.length),
      );
    }
  }
}

class _MemSink implements FileSink {
  _MemSink(this._fs, this._path);
  final MemoryFileStorage _fs;
  final String _path;

  @override
  Future<void> add(List<int> data) async {
    final f = _fs.failNextWrite;
    if (f != null) {
      _fs.failNextWrite = null;
      throw f;
    }
    final cur = _fs.files[_path] ?? Uint8List(0);
    _fs.files[_path] = Uint8List(cur.length + data.length)
      ..setAll(0, cur)
      ..setAll(cur.length, data);
  }

  @override
  Future<void> flush() async {}

  @override
  Future<void> close() async {}
}
