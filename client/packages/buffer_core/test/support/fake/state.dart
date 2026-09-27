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

/// In-memory namespace on the fake server.
class FakeNamespace {
  FakeNamespace(this.name, this.salt, this.params, this.verifier, this.pwv);
  final String name;
  final Uint8List salt;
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

  /// Fault injection for Download: after sending this many chunks the
  /// stream fails with UNAVAILABLE (once; null = off).
  int? downloadCutAfter;

  /// `from_chunk` of every Download request.
  final downloadFrom = <int>[];

  /// Flip one bit of this chunk index in Download responses.
  int? tamperChunk;

  /// Pause before each Upload chunk is accepted (tests of progress/cancel).
  Future<void> Function(String fileId)? uploadChunkGate;

  /// In-flight upload reservations (quota).
  int reservedBytes = 0;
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
  );

  List<DeviceInfo> liveDevices() => [
        for (final d in devices.values)
          if (!d.info.revoked) d.info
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

  void invalidateSessionsOf(String deviceId, SessionInvalidatedReason r,
      ErrorReason reason) {
    final ev = Event(
        seq: Int64(++seq),
        at: ts(DateTime.now()),
        sessionInvalidated: SessionInvalidated(reason: r));
    closeStreamsOf(deviceId, apiError(StatusCode.unauthenticated, reason),
        last: ev);
  }
}
