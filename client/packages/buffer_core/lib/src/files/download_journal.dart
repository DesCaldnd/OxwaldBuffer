import 'dart:convert';
import 'dart:typed_data';

import '../gen/buffer/v1/files.pb.dart';
import '../storage/stores.dart';

/// A partially downloaded file (spec §13.5: persisted so resume also works
/// after an app restart).
class DownloadRecord {
  const DownloadRecord({
    required this.fileId,
    required this.header,
    required this.tempPath,
    required this.targetPath,
    required this.exactPath,
    required this.name,
    this.chunkHashes = const [],
  });

  final String fileId;

  /// Header of the first attempt; a resumed `FileInfo` must match it
  /// bit-exactly.
  final FileHeader header;
  final String tempPath;

  /// Chosen final path (for collision handling the name may still change).
  final String targetPath;

  /// [targetPath] came from a save dialog: overwrite, no suffixes.
  final bool exactPath;

  /// Sanitized base name (collision suffixes derive from it).
  final String name;

  /// `SHA256(ct_i)` of the first verified chunks (contract v1.2, spec
  /// §15.4): a resumed download completes `chunks_hash` from them to check
  /// the signature. Resume never starts beyond `chunkHashes.length`.
  final List<Uint8List> chunkHashes;

  DownloadRecord withHashes(List<Uint8List> hashes) => DownloadRecord(
      fileId: fileId,
      header: header,
      tempPath: tempPath,
      targetPath: targetPath,
      exactPath: exactPath,
      name: name,
      chunkHashes: List.unmodifiable(hashes));

  Map<String, Object?> toJson() => {
        'file_id': fileId,
        'header': base64.encode(header.writeToBuffer()),
        'temp': tempPath,
        'target': targetPath,
        'exact': exactPath,
        'name': name,
        if (chunkHashes.isNotEmpty)
          'hashes': base64.encode([for (final h in chunkHashes) ...h]),
      };

  static DownloadRecord fromJson(Map<String, dynamic> m) => DownloadRecord(
        fileId: m['file_id'] as String,
        header: FileHeader.fromBuffer(base64.decode(m['header'] as String)),
        tempPath: m['temp'] as String,
        targetPath: m['target'] as String,
        exactPath: m['exact'] as bool? ?? false,
        name: m['name'] as String? ?? '',
        chunkHashes: _hashes(m['hashes'] as String?),
      );

  static List<Uint8List> _hashes(String? b64) {
    if (b64 == null) return const [];
    final b = base64.decode(b64);
    return [
      for (var i = 0; i + 32 <= b.length; i += 32)
        Uint8List.sublistView(b, i, i + 32)
    ];
  }
}

/// Persistence of [DownloadRecord]s.
abstract interface class DownloadJournal {
  Future<Map<String, DownloadRecord>> load();
  Future<void> put(DownloadRecord r);
  Future<void> remove(String fileId);
}

/// In-memory journal (tests, UI fakes).
class MemoryDownloadJournal implements DownloadJournal {
  final records = <String, DownloadRecord>{};
  @override
  Future<Map<String, DownloadRecord>> load() async => Map.of(records);
  @override
  Future<void> put(DownloadRecord r) async => records[r.fileId] = r;
  @override
  Future<void> remove(String fileId) async => records.remove(fileId);
}

/// Journal stored as one JSON value in the app's [KvStore] (per namespace).
class KvDownloadJournal implements DownloadJournal {
  KvDownloadJournal(this._kv, String namespaceId)
      : _key = 'buffer.files.$namespaceId.downloads';

  final KeyValueStore _kv;
  final String _key;
  Map<String, DownloadRecord>? _cache;

  @override
  Future<Map<String, DownloadRecord>> load() async {
    final c = _cache;
    if (c != null) return Map.of(c);
    final out = <String, DownloadRecord>{};
    final raw = await _kv.read(_key);
    if (raw != null) {
      try {
        final list = jsonDecode(raw) as List<dynamic>;
        for (final m in list.cast<Map<String, dynamic>>()) {
          final r = DownloadRecord.fromJson(m);
          out[r.fileId] = r;
        }
      } on Object {
        // Corrupt journal: start over (temp files are only an optimization).
      }
    }
    _cache = out;
    return Map.of(out);
  }

  Future<void> _save() => _kv.write(
      _key, jsonEncode([for (final r in _cache!.values) r.toJson()]));

  @override
  Future<void> put(DownloadRecord r) async {
    await load();
    _cache![r.fileId] = r;
    await _save();
  }

  @override
  Future<void> remove(String fileId) async {
    await load();
    if (_cache!.remove(fileId) != null) await _save();
  }
}
