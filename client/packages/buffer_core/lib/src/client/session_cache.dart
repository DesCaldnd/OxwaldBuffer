import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../auth/auth_manager.dart';
import '../crypto/bytes.dart' show constantTimeEquals;
import '../crypto/signing.dart' show SignatureStatus;
import '../files/files_engine.dart';
import '../files/models.dart';
import '../gen/buffer/v1/clips.pb.dart';
import '../gen/buffer/v1/common.pb.dart';
import '../gen/buffer/v1/files.pb.dart';
import '../gen/buffer/v1/keys.pb.dart' show EpochInfo;
import '../keys/key_manager.dart';
import '../storage/local_cache.dart';
import '../storage/namespace_cache.dart';
import '../sync/sync_engine.dart';

/// Offline cache of one namespace session: restores history, devices,
/// epoch info and the files feed at start (before any network), and
/// writes changes through (debounced) to the encrypted [NamespaceCache].
///
/// What is stored (all rows AES-GCM encrypted, see [NamespaceCache]):
/// * clips of the history except sensitive ones (never on disk, CONTRACT.md
///   §13.2) and own clips not yet on the server; the decrypted payload only
///   up to [maxPayloadBytes] (larger ones are fetched again);
/// * the device list and the current `EpochInfo`;
/// * the files feed (`FileInfo`, meta stays encrypted under K_ns) and quota.
///
/// The cache is written only while the session is active and is wiped when
/// it ends (logout, revoked device, password required).
class SessionCache {
  SessionCache({
    required this.cache,
    required this.auth,
    required this.keys,
    required this.sync,
    required this.files,
    this.debounce = const Duration(milliseconds: 300),
    this.maxPayloadBytes = defaultMaxPayloadBytes,
  });

  /// Larger decrypted payloads are not cached (fetched when needed).
  static const defaultMaxPayloadBytes = 8 << 20;

  final NamespaceCache cache;
  final AuthManager auth;
  final KeyManager keys;
  final SyncEngine sync;
  final FilesEngine files;
  final Duration debounce;
  final int maxPayloadBytes;

  final _subs = <StreamSubscription<Object?>>[];
  Timer? _timer;
  Future<void> _queue = Future.value();
  bool _disposed = false;

  /// Last error of a background read/write (diagnostics, tests).
  Object? lastError;

  // What the cache holds now (to write only differences).
  var _clips = <String, HistoryItem>{};
  var _devices = <String, Uint8List>{};
  var _files = <String, CachedFileEntry>{};
  Uint8List? _epoch;
  Uint8List? _quota;

  static const _epochKey = 'epoch';
  static const _quotaKey = 'files_quota';

  bool get _active => auth.state.status == SessionStatus.active;

  // ------------------------------------------------------------ restore

  /// Loads the cache and seeds the engines (no network, no events). Call
  /// after `auth.restore()` and `keys.load()`; does nothing unless the
  /// session is active. Unreadable rows are dropped.
  Future<void> restore() => _serial(() async {
        if (!_active || _disposed) return;
        try {
          final clipRows = await cache.read(CacheTable.clips);
          final deviceRows = await cache.read(CacheTable.devices);
          final fileRows = await cache.read(CacheTable.files);
          final meta = await cache.read(CacheTable.meta);

          final items = <HistoryItem>[];
          final bad = <String>[];
          for (final e in clipRows.entries) {
            final h = _tryDecode(() => decodeClip(e.value));
            if (h == null || h.id != e.key) {
              bad.add(e.key);
            } else {
              items.add(h);
              _clips[h.id] = h;
            }
          }
          final devices = <DeviceInfo>[];
          for (final e in deviceRows.entries) {
            final d = _tryDecode(() => DeviceInfo.fromBuffer(e.value));
            if (d != null && d.deviceId == e.key) {
              devices.add(d);
              _devices[e.key] = e.value;
            }
          }
          final entries = <CachedFileEntry>[];
          for (final e in fileRows.entries) {
            final f = _tryDecode(() => decodeFile(e.value));
            if (f != null && f.info.header.fileId == e.key) {
              entries.add(f);
              _files[e.key] = f;
            }
          }
          final epochBytes = meta[_epochKey];
          final epoch = epochBytes == null
              ? null
              : _tryDecode(() => EpochInfo.fromBuffer(epochBytes));
          if (epoch != null) _epoch = epochBytes;
          final quotaBytes = meta[_quotaKey];
          final quota = quotaBytes == null
              ? null
              : _tryDecode(() => decodeQuota(quotaBytes));
          if (quota != null) _quota = quotaBytes;
          if (bad.isNotEmpty) {
            await cache.write(CacheTable.clips, delete: bad);
          }

          sync.seed(items);
          await keys.seedDevices(devices, epoch: epoch);
          if (entries.isNotEmpty || quota != null) {
            await files.seed(entries, quota: quota);
          }
        } on Object catch (e) {
          lastError = e;
        }
      });

  static T? _tryDecode<T>(T Function() f) {
    try {
      return f();
    } on Object {
      return null;
    }
  }

  // ------------------------------------------------------------ write-through

  /// Starts writing changes through (and wipes the cache when the session
  /// is not active).
  void attach() {
    if (_disposed || _subs.isNotEmpty) return;
    _subs
      ..add(sync.historyChanges.listen((_) => _schedule()))
      ..add(keys.deviceChanges.listen((_) => _schedule()))
      ..add(keys.states.listen((_) => _schedule()))
      ..add(files.states.listen((_) => _schedule()))
      ..add(auth.states.listen((s) {
        if (s.status == SessionStatus.active) {
          _schedule();
        } else {
          unawaited(wipe());
        }
      }));
    if (!_active) unawaited(wipe());
  }

  void _schedule() {
    if (_disposed || !_active) return;
    _timer ??= Timer(debounce, () {
      _timer = null;
      unawaited(flush());
    });
  }

  /// Runs [f] after every earlier cache operation (one at a time).
  Future<void> _serial(Future<void> Function() f) {
    final next = _queue.then((_) => f());
    _queue = next.then((_) {}, onError: (Object _) {});
    return next;
  }

  /// Writes pending changes now (also called on dispose / app pause).
  Future<void> flush() {
    _timer?.cancel();
    _timer = null;
    return _serial(() async {
      if (!_active) return;
      try {
        await _flushClips();
        await _flushDevices();
        await _flushFiles();
        await _flushEpoch();
      } on Object catch (e) {
        lastError = e;
      }
    });
  }

  static bool persistable(HistoryItem h) =>
      !h.isSensitive &&
      h.info.hasReceivedAt() &&
      h.status != ClipItemStatus.uploading &&
      h.status != ClipItemStatus.uploadFailed;

  bool _sameClip(HistoryItem? a, HistoryItem b) {
    if (a == null) return false;
    if (a.fromSelf != b.fromSelf ||
        a.isReplay != b.isReplay ||
        a.signature != b.signature) {
      return false;
    }
    if (!identical(a.info, b.info) && a.info != b.info) return false;
    final pa = _storedPayload(a), pb = _storedPayload(b);
    if (identical(pa, pb)) return true;
    if (pa == null || pb == null) return false;
    return pa.kind == pb.kind &&
        pa.mime == pb.mime &&
        pa.bytes.length == pb.bytes.length &&
        constantTimeEquals(pa.bytes, pb.bytes);
  }

  ClipPayload? _storedPayload(HistoryItem h) {
    final p = h.payload;
    return p != null && p.bytes.length <= maxPayloadBytes ? p : null;
  }

  Future<void> _flushClips() async {
    final want = <String, HistoryItem>{
      for (final h in sync.history)
        if (persistable(h)) h.id: h
    };
    final put = <String, Uint8List>{
      for (final e in want.entries)
        if (!_sameClip(_clips[e.key], e.value))
          e.key: encodeClip(e.value, maxPayloadBytes: maxPayloadBytes)
    };
    final delete = [
      for (final id in _clips.keys)
        if (!want.containsKey(id)) id
    ];
    await cache.write(CacheTable.clips, put: put, delete: delete);
    _clips = want;
  }

  static bool _sameBytes(Uint8List? a, Uint8List? b) =>
      a != null && b != null && a.length == b.length && constantTimeEquals(a, b);

  Future<void> _flushDevices() async {
    final list = keys.devices;
    if (list.isEmpty) return;
    final want = <String, Uint8List>{
      for (final d in list) d.info.deviceId: d.info.writeToBuffer()
    };
    final changed = want.length != _devices.length ||
        want.entries.any((e) => !_sameBytes(_devices[e.key], e.value));
    if (!changed) return;
    await cache.write(CacheTable.devices, put: want, replace: true);
    _devices = want;
  }

  Future<void> _flushFiles() async {
    final st = files.state;
    if (st.supported != true) return;
    final want = <String, CachedFileEntry>{
      for (final i in st.items)
        if (i.info.hasReceivedAt() &&
            i.status != FileItemStatus.uploading &&
            i.status != FileItemStatus.uploadFailed)
          i.id: CachedFileEntry(i.info,
              fromSelf: i.fromSelf, signature: i.signature, digest: i.digest)
    };
    bool same(CachedFileEntry? a, CachedFileEntry b) =>
        a != null &&
        a.fromSelf == b.fromSelf &&
        a.signature == b.signature &&
        a.digest == b.digest &&
        (identical(a.info, b.info) || a.info == b.info);
    final put = <String, Uint8List>{
      for (final e in want.entries)
        if (!same(_files[e.key], e.value)) e.key: encodeFile(e.value)
    };
    final delete = [
      for (final id in _files.keys)
        if (!want.containsKey(id)) id
    ];
    await cache.write(CacheTable.files, put: put, delete: delete);
    _files = want;
    final q = encodeQuota(st.quota);
    if (!_sameBytes(_quota, q)) {
      await cache.write(CacheTable.meta, put: {_quotaKey: q});
      _quota = q;
    }
  }

  Future<void> _flushEpoch() async {
    final e = keys.epochInfo?.writeToBuffer();
    if (e == null || _sameBytes(_epoch, e)) return;
    await cache.write(CacheTable.meta, put: {_epochKey: e});
    _epoch = e;
  }

  /// Deletes everything cached for the namespace (and its cache key).
  Future<void> wipe() {
    _timer?.cancel();
    _timer = null;
    return _serial(() async {
      _clips = {};
      _devices = {};
      _files = {};
      _epoch = null;
      _quota = null;
      try {
        await cache.wipe();
      } on Object catch (e) {
        lastError = e;
      }
    });
  }

  /// Flushes pending changes and stops listening.
  Future<void> dispose() async {
    if (_disposed) return;
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    await flush();
    _disposed = true;
  }

  // ------------------------------------------------------------ codecs

  static const _clipVersion = 1;
  /// 2: + content digest (chunks hash, signature) for serving to peers.
  static const _fileVersion = 2;

  /// Serialized clip: `ClipInfo`, flags, signature state and (when cached)
  /// the decrypted payload.
  static Uint8List encodeClip(HistoryItem h,
      {int maxPayloadBytes = defaultMaxPayloadBytes}) {
    final p = h.payload;
    final withPayload = p != null && p.bytes.length <= maxPayloadBytes;
    final w = _Writer()
      ..u8(_clipVersion)
      ..bytes(h.info.writeToBuffer())
      ..u8((h.fromSelf ? 1 : 0) |
          (h.isReplay ? 2 : 0) |
          (withPayload ? 4 : 0))
      ..u8(h.signature == null ? 0 : h.signature!.index + 1);
    if (withPayload) {
      w
        ..u32(p.kind.value)
        ..bytes(utf8.encode(p.mime))
        ..bytes(p.bytes);
    }
    return w.done();
  }

  static HistoryItem decodeClip(Uint8List data) {
    final r = _Reader(data);
    if (r.u8() != _clipVersion) throw const FormatException('clip version');
    final info = ClipInfo.fromBuffer(r.bytes());
    final flags = r.u8();
    final sig = _signature(r.u8());
    ClipPayload? payload;
    if (flags & 4 != 0) {
      final kind = ClipKind.valueOf(r.u32());
      if (kind == null) throw const FormatException('clip kind');
      final mime = utf8.decode(r.bytes());
      payload = ClipPayload(kind: kind, mime: mime, bytes: r.bytes());
    }
    r.end();
    return HistoryItem(
      info: info,
      status: payload != null ? ClipItemStatus.ready : ClipItemStatus.encrypted,
      payload: payload,
      fromSelf: flags & 1 != 0,
      isReplay: flags & 2 != 0,
      signature: sig,
    );
  }

  static Uint8List encodeFile(CachedFileEntry f) {
    final d = f.digest;
    final w = _Writer()
      ..u8(_fileVersion)
      ..bytes(f.info.writeToBuffer())
      ..u8((f.fromSelf ? 1 : 0) |
          (d != null ? 2 : 0) |
          (d?.signature != null ? 4 : 0))
      ..u8(f.signature == null ? 0 : f.signature!.index + 1);
    if (d != null) {
      w.bytes(d.chunksHash);
      if (d.signature != null) w.bytes(d.signature!);
    }
    return w.done();
  }

  static CachedFileEntry decodeFile(Uint8List data) {
    final r = _Reader(data);
    final v = r.u8();
    if (v != 1 && v != _fileVersion) {
      throw const FormatException('file version');
    }
    final info = FileInfo.fromBuffer(r.bytes());
    final flags = r.u8();
    final sig = _signature(r.u8());
    FileDigest? digest;
    if (v >= 2 && flags & 2 != 0) {
      final sum = r.bytes();
      if (sum.length != 32) throw const FormatException('chunks hash');
      digest = FileDigest(sum, signature: flags & 4 != 0 ? r.bytes() : null);
    }
    r.end();
    return CachedFileEntry(info,
        fromSelf: flags & 1 != 0, signature: sig, digest: digest);
  }

  static Uint8List encodeQuota(FilesQuota q) {
    final b = ByteData(16)
      ..setInt64(0, q.usedBytes)
      ..setInt64(8, q.quotaBytes);
    return b.buffer.asUint8List();
  }

  static FilesQuota decodeQuota(Uint8List data) {
    if (data.length != 16) throw const FormatException('quota');
    final b = ByteData.sublistView(data);
    return FilesQuota(usedBytes: b.getInt64(0), quotaBytes: b.getInt64(8));
  }

  static SignatureStatus? _signature(int v) {
    if (v == 0) return null;
    if (v > SignatureStatus.values.length) {
      throw const FormatException('signature status');
    }
    return SignatureStatus.values[v - 1];
  }
}

class _Writer {
  final _b = BytesBuilder(copy: false);
  void u8(int v) => _b.addByte(v);
  void u32(int v) =>
      _b.add((ByteData(4)..setUint32(0, v)).buffer.asUint8List());
  void bytes(List<int> v) {
    u32(v.length);
    _b.add(v);
  }

  Uint8List done() => _b.takeBytes();
}

class _Reader {
  _Reader(this._d);
  final Uint8List _d;
  var _o = 0;

  void _need(int n) {
    if (_o + n > _d.length) throw const FormatException('truncated');
  }

  int u8() {
    _need(1);
    return _d[_o++];
  }

  int u32() {
    _need(4);
    final v = ByteData.sublistView(_d, _o, _o + 4).getUint32(0);
    _o += 4;
    return v;
  }

  Uint8List bytes() {
    final n = u32();
    _need(n);
    final v = Uint8List.fromList(Uint8List.sublistView(_d, _o, _o + n));
    _o += n;
    return v;
  }

  void end() {
    if (_o != _d.length) throw const FormatException('trailing bytes');
  }
}
