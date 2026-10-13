import 'dart:async';
import 'dart:typed_data';

import 'package:buffer_core/api.dart';
import 'package:buffer_core/crypto.dart';
import 'package:fixnum/fixnum.dart';
import 'package:grpc/grpc.dart';

import 'errors.dart';

Timestamp ts(DateTime t) {
  final us = t.toUtc().microsecondsSinceEpoch;
  return Timestamp(seconds: Int64(us ~/ 1000000), nanos: (us % 1000000) * 1000);
}

class FakeDevice {
  FakeDevice(this.info);
  DeviceInfo info;
  final families = <String>{};
}

class Subscriber {
  Subscriber(this.deviceId, this.family);
  final String deviceId;
  final String family;
  final controller = StreamController<Event>();
}

class AccessToken {
  AccessToken(this.ns, this.deviceId, this.family, this.pwv, this.exp);
  final String ns;
  final String deviceId;
  final String family;
  final String pwv;
  DateTime exp;
}

class RefreshTok {
  RefreshTok(this.ns, this.deviceId, this.family, this.pwv);
  final String ns;
  final String pwv;
  final String deviceId;
  final String family;
  bool used = false;
}

/// A broken upload kept for resume (contract v1.2 §13.8).
class PartialUpload {
  PartialUpload(
    this.owner,
    this.header,
    this.chunks,
    this.reserved,
    this.expiresAt,
  );
  final String owner;
  final FileHeader header;
  final List<EncryptedChunk> chunks;
  final int reserved;
  DateTime expiresAt;

  /// A resume stream is open (a second one gets UPLOAD_OFFSET_MISMATCH).
  bool active = false;
}

/// In-memory namespace on the fake server.
class FakeNamespace {
  FakeNamespace(this.name, this.salt, this.params, this.verifier, this.pwv);
  final String name;
  Uint8List salt;
  final Argon2idParams params;
  Uint8List verifier;
  String pwv;
  int currentEpoch = 0;
  final epochs = <int, EpochInfo>{};
  bool rotationRequired = false;
  final devices = <String, FakeDevice>{};
  final envelopes = <KeyEnvelope>[];
  final clips = <ClipInfo>[];
  final clipChunks = <String, List<EncryptedChunk>>{};
  final revokedFamilies = <String>{};

  /// Files feed (newest first) and their chunks.
  final files = <FileInfo>[];
  final fileChunks = <String, List<EncryptedChunk>>{};

  /// Every upload chunk received (also of partial / abandoned uploads),
  /// with the `nonce_prefix` of its header.
  final uploadLog = <(List<int>, EncryptedChunk)>[];

  /// Fault injection for Download: after sending this many chunks the
  /// stream fails with UNAVAILABLE (once; null = off).
  int? downloadCutAfter;

  /// `from_chunk` of every Download request.
  final downloadFrom = <int>[];

  /// Flip one bit of this chunk index in Download responses.
  int? tamperChunk;

  /// Pause before each Upload chunk is accepted (tests of progress/cancel).
  Future<void> Function(String fileId)? uploadChunkGate;

  /// In-flight upload reservations (quota), incl. partial uploads.
  int reservedBytes = 0;

  /// Uploads aborted (DeleteFile) before their stream ended: not kept.
  final Set<String> abortedUploads = {};

  /// Contract v1.2 namespace options (`hide_metadata`, `key_rotation_days`).
  NamespaceOptions options = NamespaceOptions();

  /// `min_live_epoch` (contract v1.2): never decreases.
  int minLiveEpoch = 0;

  /// Stored signature trailers (contract v1.2) by clip / file id.
  final clipSignatures = <String, List<int>>{};
  final fileSignatures = <String, List<int>>{};

  /// Partial uploads kept for resume (contract v1.2 §13.8) by file id.
  final partials = <String, PartialUpload>{};

  /// Fault injection for Upload: after this many chunks were accepted the
  /// stream fails with UNAVAILABLE, keeping the partial (once; null = off).
  int? uploadCutAfter;

  /// Messages appended after the Fetch signature trailer (malicious server).
  final fetchExtra = <FetchResponse>[];

  /// `FetchRequest.include_signature` of every Fetch, in order.
  final fetchIncludeSignature = <bool>[];

  /// Replace every Fetch/Download signature trailer with this value.
  List<int>? tamperSignature;

  /// Every `UploadRequest.resume` received (file id, from_chunk).
  final resumes = <(String, int)>[];
  int get usedFileBytes =>
      files.fold<int>(0, (s, f) => s + f.header.plaintextSize.toInt()) +
      reservedBytes;
  int seq = 0;
  String generation = 'gen-1';
  final log = <Event>[];
  final subscribers = <Subscriber>[];
  ServerLimits limits = ServerLimits(
    maxClipBytes: Int64(20 * 1048576),
    maxTextBytes: Int64(1048576),
    historySize: 20,
    clipTtlSeconds: 604800,
    maxDevices: 50,
    maxChunkSize: 1048576,
    heartbeatIntervalSeconds: 20,
    accessTokenTtlSeconds: 900,
    refreshTokenTtlSeconds: 2592000,
    maxFileBytes: Int64(1 << 20),
    fileTtlSeconds: 604800,
    filesQuotaBytes: Int64(4 << 20),
    maxPinned: 50,
    uploadResumeSeconds: 86400,
  );

  /// History eviction (CONTRACT.md §13.1): pinned clips are exempt.
  void evict() {
    var unpinned = clips.where((c) => !c.pinned).length;
    for (
      var i = clips.length - 1;
      i >= 0 && unpinned > limits.historySize;
      i--
    ) {
      final c = clips[i];
      if (c.pinned) continue;
      clips.removeAt(i);
      unpinned--;
      _dropClip(c.header.clipId);
      emit(
        Event(
          clipDeleted: ClipDeleted(
            clipId: c.header.clipId,
            reason: ClipDeletedReason.CLIP_DELETED_REASON_EVICTED,
          ),
        ),
      );
    }
    updateMinLiveEpoch();
  }

  void _dropClip(String id) {
    clipChunks.remove(id);
    clipSignatures.remove(id);
  }

  /// Janitor run for sensitive clips (CONTRACT.md §13.2): deletes every
  /// clip whose sensitive expiry is at or before [now].
  void expireSensitive(DateTime now) {
    for (final c in List.of(clips)) {
      final ttl = c.header.sensitiveTtlSeconds;
      if (ttl == 0) continue;
      final at = c.receivedAt.toDateTime().add(Duration(seconds: ttl));
      if (at.isAfter(now)) continue;
      clips.remove(c);
      _dropClip(c.header.clipId);
      emit(
        Event(
          clipDeleted: ClipDeleted(
            clipId: c.header.clipId,
            reason: ClipDeletedReason.CLIP_DELETED_REASON_SENSITIVE_EXPIRED,
          ),
        ),
      );
    }
    updateMinLiveEpoch();
  }

  /// Recomputes `min_live_epoch` (§13.6): oldest epoch of a live clip or
  /// committed file, the current epoch if none, 0 without epochs. Never
  /// decreases; an increase emits `MinLiveEpochChanged` and drops older
  /// envelopes.
  void updateMinLiveEpoch() {
    if (currentEpoch == 0) return;
    var m = currentEpoch;
    for (final c in clips) {
      if (c.header.epoch < m) m = c.header.epoch;
    }
    for (final f in files) {
      if (f.header.epoch < m) m = f.header.epoch;
    }
    if (m <= minLiveEpoch) return;
    minLiveEpoch = m;
    envelopes.removeWhere((e) => e.epoch < m);
    if (v12) {
      emit(Event(minLiveEpochChanged: MinLiveEpochChanged(minLiveEpoch: m)));
    }
  }

  /// Contract v1.2 behaviour enabled (set from the server's
  /// `contractRevision`).
  bool v12 = true;

  /// Config reload (§12): replaces limits/options and emits
  /// `NamespaceSettingsChanged` when something changed.
  void updateSettings({ServerLimits? limits, NamespaceOptions? options}) {
    final l = limits ?? this.limits;
    final o = options ?? this.options;
    if (l == this.limits && o == this.options) return;
    this.limits = l;
    this.options = o;
    if (v12) {
      emit(
        Event(
          namespaceSettingsChanged: NamespaceSettingsChanged(
            limits: l,
            options: o,
          ),
        ),
      );
    }
  }

  List<DeviceInfo> liveDevices() => [
    for (final d in devices.values)
      if (!d.info.revoked) d.info,
  ];

  /// Logs + broadcasts an event. [only]: target device; [except]: skip.
  void emit(Event e, {String? only, String? except, DateTime? at}) {
    e.seq = Int64(++seq);
    e.at = ts(at ?? DateTime.now());
    log.add(e);
    for (final s in List.of(subscribers)) {
      if (only != null && s.deviceId != only) continue;
      if (except != null && s.deviceId == except) continue;
      s.controller.add(e);
    }
  }

  void closeStreamsOf(String deviceId, GrpcError err, {Event? last}) {
    for (final s in List.of(subscribers)) {
      if (s.deviceId != deviceId) continue;
      if (last != null) s.controller.add(last);
      s.controller.addError(err);
      s.controller.close();
      subscribers.remove(s);
    }
  }

  void invalidateSessionsOf(
    String deviceId,
    SessionInvalidatedReason r,
    ErrorReason reason,
  ) {
    final ev = Event(
      seq: Int64(++seq),
      at: ts(DateTime.now()),
      sessionInvalidated: SessionInvalidated(reason: r),
    );
    closeStreamsOf(
      deviceId,
      apiError(StatusCode.unauthenticated, reason),
      last: ev,
    );
  }
}
