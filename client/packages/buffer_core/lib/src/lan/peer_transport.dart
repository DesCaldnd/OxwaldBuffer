import 'dart:async';
import 'dart:typed_data';

import '../gen/buffer/v1/clips.pb.dart';
import '../gen/buffer/v1/files.pb.dart';
import '../gen/buffer/v1/lan.pbenum.dart';

export '../gen/buffer/v1/lan.pbenum.dart' show LanAckStatus;

/// A clip exactly as the server would store/serve it: authenticated header
/// (+ sender display name / platform, not authenticated), encrypted chunks
/// and the optional signature trailer. Peers ship the same bytes as the
/// server Push/Fetch streams, so a peer-delivered clip goes through the
/// same validation as a fetched one (SyncEngine).
class PeerClip {
  PeerClip({required this.info, required this.chunks, this.signature});

  final ClipInfo info;
  final List<EncryptedChunk> chunks;
  final ContentSignature? signature;

  ClipHeader get header => info.header;
  String get id => info.header.clipId;

  /// The clip as a Fetch message sequence (info, chunks, signature).
  List<FetchResponse> get messages => [
    FetchResponse(info: info),
    for (final c in chunks) FetchResponse(chunk: c),
    if (signature != null) FetchResponse(signature: signature),
  ];

  /// The clip as a Push request sequence (header, chunks, signature).
  List<PushRequest> get pushRequests => [
    PushRequest(header: info.header),
    for (final c in chunks) PushRequest(chunk: c),
    if (signature != null) PushRequest(signature: signature),
  ];
}

/// Who we are on the local network, and how to judge the other side.
/// Built by `LanPeers` from the namespace session.
class PeerContext {
  PeerContext({
    required this.namespace,
    required this.proofKey,
    required this.deviceId,
    required this.staticPrivateKey,
    required this.staticPublicKey,
    required this.authorize,
    required this.onClip,
    required this.maxClipBytes,
    this.maxChunkSize = 0,
    this.onFileAnnounce,
    this.serveFile,
  });

  final String namespace;

  /// Namespace `proof_key` (spec/crypto.md §4): every LAN key derives from it,
  /// so only namespace members can discover or talk to each other.
  final Uint8List proofKey;
  final String deviceId;

  /// This device's registered X25519 key pair (spec §6.1).
  final Uint8List staticPrivateKey;
  final Uint8List staticPublicKey;

  /// True if [deviceId] is a current (non-revoked, password-verified)
  /// member whose registered device key is [staticPublicKey].
  final Future<bool> Function(String deviceId, Uint8List staticPublicKey)
  authorize;

  /// Validates and stores a clip delivered by [fromDeviceId] (already
  /// authenticated by the transport).
  final Future<LanAckStatus> Function(String fromDeviceId, PeerClip clip)
  onClip;

  /// Largest acceptable `plaintext_size` (namespace `max_clip_bytes`).
  final int Function() maxClipBytes;

  /// Largest acceptable `chunk_size` (namespace `max_chunk_size`; 0 = 1 MiB).
  final int maxChunkSize;

  /// Validates and shows a file announced by [fromDeviceId] (its uploader,
  /// authenticated by the transport). Null = files not supported
  /// (REJECTED).
  final Future<LanAckStatus> Function(String fromDeviceId, FileInfo info)?
  onFileAnnounce;

  /// The file [fileId] for the authenticated member [toDeviceId], as a
  /// Download message sequence (info, chunks from [fromChunk], signature)
  /// re-encrypted from a verified local copy; null = not held (NOT_FOUND);
  /// throws [PeerServeBusy] when it is not served now (BUSY).
  final Future<Stream<DownloadResponse>?> Function(
    String toDeviceId,
    String fileId,
    int fromChunk,
  )?
  serveFile;
}

/// The holder refused a file request (NOT_FOUND, BUSY, REJECTED) or is not
/// reachable.
class PeerFileUnavailable implements Exception {
  const PeerFileUnavailable(this.reason);
  final String reason;
  @override
  String toString() => 'PeerFileUnavailable($reason)';
}

/// The holder will not serve a file now (too many serves running, or the
/// requester asked too often): answered BUSY.
class PeerServeBusy implements Exception {
  const PeerServeBusy();
  @override
  String toString() => 'PeerServeBusy';
}

/// A device found nearby by some transport.
class PeerInfo {
  const PeerInfo({
    required this.deviceId,
    required this.transport,
    required this.lastSeen,
  });
  final String deviceId;
  final String transport;
  final DateTime lastSeen;

  @override
  String toString() => 'PeerInfo($deviceId via $transport)';
}

/// A way of reaching nearby devices of the same namespace directly (LAN
/// today; Bluetooth could implement the same interface later).
///
/// Transports authenticate peers themselves (namespace membership from
/// `proof_key`, device identity from the registered device key) and hand
/// received clips to [PeerContext.onClip]; content validation (decryption,
/// signature, replay) is the caller's job.
abstract interface class PeerTransport {
  /// Short name ("lan").
  String get name;

  /// Nearby devices currently known (not necessarily reachable).
  List<PeerInfo> get peers;
  Stream<List<PeerInfo>> get peerChanges;

  bool get isRunning;

  Future<void> start(PeerContext context);
  Future<void> stop();

  /// Sends [clip] to every known peer; returns the number of peers that
  /// accepted it (new or duplicate). Never throws.
  Future<int> deliver(PeerClip clip);

  /// Announces the file [info] to every known peer; returns the number of
  /// peers that accepted it (new or duplicate). Never throws.
  Future<int> announceFile(FileInfo info);

  /// [deviceId] is a nearby peer of this transport right now.
  bool knows(String deviceId);

  /// Downloads [fileId] from the nearby device [deviceId] starting at
  /// [fromChunk]: the holder's Download message sequence. The stream fails
  /// with [PeerFileUnavailable] when the peer does not hold the file, with
  /// socket / timeout / handshake errors otherwise; cancelling it closes
  /// the connection.
  Stream<DownloadResponse> openFile(
    String deviceId,
    String fileId,
    int fromChunk,
  );
}

/// Receiver of locally created clips that may be delivered to nearby
/// devices (implemented by `LanPeers`, used by `SyncEngine`).
abstract interface class PeerClipSink {
  /// Some transport is running (worth sealing a queued clip for).
  bool get isActive;

  /// Delivers [clip] in the background; returns the number of peers that
  /// accepted it.
  Future<int> deliver(PeerClip clip);
}

/// Nearby devices for the files feed (implemented by `LanPeers`, used by
/// `FilesEngine`): announces own uploads and downloads from a nearby copy
/// (the uploader's source or another device's verified download).
abstract interface class PeerFileLink {
  /// Some transport is running.
  bool get isActive;

  /// Announces own new file [info]; returns the number of peers that took
  /// it.
  Future<int> announceFile(FileInfo info);

  /// [deviceId] is currently reachable directly.
  bool canReach(String deviceId);

  /// Device ids of every nearby peer (any of them may hold a copy).
  List<String> get nearby;

  /// See [PeerTransport.openFile]; fails with [PeerFileUnavailable] when no
  /// transport reaches [deviceId].
  Stream<DownloadResponse> openFile(
    String deviceId,
    String fileId,
    int fromChunk,
  );
}
