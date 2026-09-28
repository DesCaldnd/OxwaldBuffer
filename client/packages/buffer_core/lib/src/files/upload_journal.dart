import 'dart:convert';
import 'dart:typed_data';

import '../gen/buffer/v1/files.pb.dart';
import '../storage/stores.dart';

/// Write-ahead state of a resumable upload (contract v1.2, CONTRACT.md
/// §13.8, spec/crypto.md §13.8): the header and the hash of every chunk
/// ciphertext are persisted *before* they are sent, so a resumed upload can
/// prove that it re-sends identical ciphertext under the same nonces.
class UploadRecord {
  UploadRecord({
    required this.fileId,
    required this.header,
    required this.name,
    required this.mime,
    required this.size,
    required this.mtimeMs,
    this.sourceKey,
    List<Uint8List>? chunkHashes,
  }) : chunkHashes = chunkHashes ?? <Uint8List>[];

  final String fileId;

  /// The header sent (and kept by the server for the partial upload).
  final FileHeader header;

  /// Source identity: display name, mime, size and mtime (Unix ms).
  final String name;
  final String mime;
  final int size;
  final int mtimeMs;

  /// How to re-open the source after an app restart
  /// ([ReopenableFileSource.reopenKey], e.g. a filesystem path); null =
  /// in-memory / one-shot source (resumable only within the session).
  final String? sourceKey;

  /// `SHA256(ct_i)` of chunks `0 … chunkHashes.length − 1`, in index order.
  final List<Uint8List> chunkHashes;

  Map<String, Object?> toJson() => {
        'file_id': fileId,
        'header': base64.encode(header.writeToBuffer()),
        'name': name,
        'mime': mime,
        'size': size,
        'mtime': mtimeMs,
        if (sourceKey != null) 'source': sourceKey,
      };

  static UploadRecord fromJson(Map<String, dynamic> m,
          [List<Uint8List>? hashes]) =>
      UploadRecord(
        fileId: m['file_id'] as String,
        header: FileHeader.fromBuffer(base64.decode(m['header'] as String)),
        name: m['name'] as String? ?? '',
        mime: m['mime'] as String? ?? '',
        size: (m['size'] as num?)?.toInt() ?? 0,
        mtimeMs: (m['mtime'] as num?)?.toInt() ?? 0,
        sourceKey: m['source'] as String?,
        chunkHashes: hashes,
      );
}

/// Persistence of [UploadRecord]s (mirrors `DownloadJournal`).
///
/// [put] (header) and [addChunkHash] MUST be durable when they complete:
/// the upload sends the header / chunk only afterwards.
abstract interface class UploadJournal {
  /// Every record, including its chunk hashes.
  Future<Map<String, UploadRecord>> load();

  /// Stores (or replaces) [r]; existing chunk hashes of `r.fileId` are
  /// replaced by `r.chunkHashes`.
  Future<void> put(UploadRecord r);

  /// Appends the hash of chunk [index] (must be the next index).
  Future<void> addChunkHash(String fileId, int index, List<int> hash);

  Future<void> remove(String fileId);
}

/// In-memory journal (tests, UI fakes). Survives an engine restart when the
/// same instance is reused.
class MemoryUploadJournal implements UploadJournal {
  final records = <String, UploadRecord>{};

  @override
  Future<Map<String, UploadRecord>> load() async => {
        for (final r in records.values)
          r.fileId: UploadRecord.fromJson(r.toJson(), [...r.chunkHashes])
      };

  @override
  Future<void> put(UploadRecord r) async => records[r.fileId] =
      UploadRecord.fromJson(r.toJson(), [...r.chunkHashes]);

  @override
  Future<void> addChunkHash(String fileId, int index, List<int> hash) async {
    final r = records[fileId];
    if (r == null) throw StateError('no upload record $fileId');
    _append(r.chunkHashes, index, hash);
  }

  @override
  Future<void> remove(String fileId) async => records.remove(fileId);
}

void _append(List<Uint8List> hashes, int index, List<int> hash) {
  if (index != hashes.length) {
    throw StateError('chunk hash $index out of order (have ${hashes.length})');
  }
  if (hash.length != 32) throw ArgumentError('chunk hash must be 32 bytes');
  hashes.add(Uint8List.fromList(hash));
}

/// Journal in the app's [KvStore] (per namespace): the record list in one
/// value, chunk hashes in segments of [segment] hashes so that appending a
/// hash rewrites at most one small value.
class KvUploadJournal implements UploadJournal {
  KvUploadJournal(this._kv, String namespaceId)
      : _key = 'buffer.files.$namespaceId.uploads';

  /// Hashes per stored segment.
  static const segment = 64;

  final KeyValueStore _kv;
  final String _key;
  Map<String, UploadRecord>? _cache;

  String _segKey(String fileId, int seg) => '$_key.$fileId.$seg';

  Future<Map<String, UploadRecord>> _load() async {
    final c = _cache;
    if (c != null) return c;
    final out = <String, UploadRecord>{};
    final raw = await _kv.read(_key);
    if (raw != null) {
      try {
        final list = jsonDecode(raw) as List<dynamic>;
        for (final m in list.cast<Map<String, dynamic>>()) {
          final r = UploadRecord.fromJson(m);
          await _loadHashes(r);
          out[r.fileId] = r;
        }
      } on Object {
        // Corrupt journal: uploads restart from scratch (always safe).
        out.clear();
      }
    }
    return _cache = out;
  }

  Future<void> _loadHashes(UploadRecord r) async {
    final n = r.header.chunkCount;
    for (var seg = 0; seg * segment < n; seg++) {
      final v = await _kv.read(_segKey(r.fileId, seg));
      if (v == null) return;
      final b = base64.decode(v);
      for (var i = 0; i + 32 <= b.length; i += 32) {
        r.chunkHashes.add(Uint8List.sublistView(b, i, i + 32));
      }
      if (b.length < segment * 32) return;
    }
  }

  @override
  Future<Map<String, UploadRecord>> load() async => {
        for (final r in (await _load()).values)
          r.fileId: UploadRecord.fromJson(r.toJson(), [...r.chunkHashes])
      };

  Future<void> _saveIndex() => _kv.write(
      _key, jsonEncode([for (final r in _cache!.values) r.toJson()]));

  Future<void> _deleteHashes(UploadRecord r) async {
    final n = r.header.chunkCount;
    for (var seg = 0; seg * segment < n; seg++) {
      await _kv.delete(_segKey(r.fileId, seg));
    }
  }

  Future<void> _writeSegment(UploadRecord r, int seg) {
    final from = seg * segment;
    final to = (from + segment) < r.chunkHashes.length
        ? from + segment
        : r.chunkHashes.length;
    final b = BytesBuilder(copy: false);
    for (var i = from; i < to; i++) {
      b.add(r.chunkHashes[i]);
    }
    return _kv.write(_segKey(r.fileId, seg), base64.encode(b.toBytes()));
  }

  @override
  Future<void> put(UploadRecord r) async {
    final m = await _load();
    final old = m[r.fileId];
    if (old != null) await _deleteHashes(old);
    final copy = UploadRecord.fromJson(r.toJson(), [...r.chunkHashes]);
    m[r.fileId] = copy;
    for (var seg = 0; seg * segment < copy.chunkHashes.length; seg++) {
      await _writeSegment(copy, seg);
    }
    await _saveIndex();
  }

  @override
  Future<void> addChunkHash(String fileId, int index, List<int> hash) async {
    final r = (await _load())[fileId];
    if (r == null) throw StateError('no upload record $fileId');
    _append(r.chunkHashes, index, hash);
    await _writeSegment(r, index ~/ segment);
  }

  @override
  Future<void> remove(String fileId) async {
    final m = await _load();
    final r = m.remove(fileId);
    if (r == null) return;
    await _deleteHashes(r);
    await _saveIndex();
  }
}
