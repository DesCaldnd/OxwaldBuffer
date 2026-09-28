import 'dart:async';

import 'package:buffer_core/buffer_core.dart' show ReopenableFileSource;
import 'package:flutter/services.dart';

import 'platform_interfaces.dart';

/// Pull-based reader of `content://` URIs (Android SAF / share intents).
abstract interface class UriReader {
  Future<int> open(String uri);

  /// Up to [max] bytes; empty at end of stream.
  Future<Uint8List> read(int handle, int max);
  Future<void> close(int handle);
}

bool isContentUri(String path) => path.startsWith('content://');

/// Upload source streaming a content URI chunk by chunk: nothing is copied
/// to the app cache and at most one piece is in flight (the next read is
/// requested only when the uploader asks for more, so the engine's
/// transport pacing bounds memory for 4 GiB files).
///
/// Reopenable (contract v1.2 resumable uploads): the URI is the
/// [reopenKey]; after an app restart [IoFileSystem.resolveUploadSource]
/// re-opens it if the persisted SAF read grant is still there (picker
/// files). Shared streams only carry a temporary grant, so their
/// interrupted uploads are dropped after a restart.
class ContentUriSource implements ReopenableFileSource {
  ContentUriSource(this.reader, this.uri,
      {required this.name,
      required this.size,
      this.mime = '',
      this.pieceSize = 1024 * 1024});

  final UriReader reader;
  final String uri;
  @override
  final String name;
  @override
  final int size;
  @override
  final String mime;
  final int pieceSize;

  @override
  int get mtimeMs => 0;

  @override
  String get reopenKey => uri;

  @override
  Stream<List<int>> openRead() async* {
    final h = await reader.open(uri);
    try {
      while (true) {
        final b = await reader.read(h, pieceSize);
        if (b.isEmpty) return;
        yield b;
      }
    } finally {
      await reader.close(h);
    }
  }
}

/// Dart side of the `app.buffer/files` channel: MainActivity.kt on Android
/// (SAF pick / stat / streaming reads / save-as / shared streams),
/// AppDelegate.swift on iOS (`saveAs` only).
class NativeFiles implements UriReader {
  NativeFiles([MethodChannel? channel])
      : _ch = channel ?? const MethodChannel('app.buffer/files') {
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'shared') _shared.add(null);
    });
  }

  final MethodChannel _ch;
  final _shared = StreamController<void>.broadcast();

  /// Fires when the app received new shared streams (call [takeShared]).
  Stream<void> get sharedSignals => _shared.stream;

  static PickedFile? _picked(Object? m) {
    if (m is! Map) return null;
    final uri = m['uri'] as String?;
    final size = (m['size'] as num?)?.toInt() ?? -1;
    if (uri == null) return null;
    return PickedFile(
        path: uri,
        name: (m['name'] as String?) ?? 'file',
        size: size,
        mime: (m['mime'] as String?) ?? '');
  }

  /// SAF multi-document picker (no copies).
  Future<List<PickedFile>> pick() async {
    final r = await _ch.invokeListMethod<Object?>('pick') ?? const [];
    return [for (final m in r) ?_picked(m)];
  }

  Future<PickedFile?> stat(String uri) async =>
      _picked(await _ch.invokeMethod<Object?>('stat', {'uri': uri}));

  @override
  Future<int> open(String uri) async =>
      (await _ch.invokeMethod<int>('open', {'uri': uri}))!;

  @override
  Future<Uint8List> read(int handle, int max) async =>
      (await _ch.invokeMethod<Uint8List>(
          'read', {'handle': handle, 'max': max})) ??
      Uint8List(0);

  @override
  Future<void> close(int handle) =>
      _ch.invokeMethod<void>('close', {'handle': handle});

  /// Drops the persisted read grant of a picked [uri] (upload finished).
  Future<void> release(String uri) =>
      _ch.invokeMethod<void>('release', {'uri': uri});

  /// System "save as" for the file at [path]; streams it into the chosen
  /// document (Android) / moves it there (iOS). False when cancelled.
  Future<bool> saveAs(String path, String name, String mime) async =>
      await _ch.invokeMethod<bool>(
          'saveAs', {'path': path, 'name': name, 'mime': mime}) ??
      false;

  /// Content URIs shared with the app since the last call.
  Future<List<SharedPayload>> takeShared() async {
    final r = await _ch.invokeListMethod<Object?>('takeShared') ?? const [];
    return [
      for (final m in r)
        if (m is Map && m['uri'] is String)
          SharedPayload.file(m['uri'] as String,
              mime: (m['mime'] as String?) ?? ''),
    ];
  }
}
