import 'dart:convert';
import 'dart:typed_data';

import '../crypto/clip_crypto.dart';
import '../gen/buffer/v1/clips.pb.dart';
import '../gen/buffer/v1/common.pbenum.dart';
import '../gen/buffer/v1/events.pbenum.dart';

/// Decrypted (or to-be-sent) clip content.
class ClipPayload {
  ClipPayload({required this.kind, required this.mime, required this.bytes});

  factory ClipPayload.text(String text) => ClipPayload(
      kind: ClipKind.CLIP_KIND_TEXT,
      mime: textMime,
      bytes: Uint8List.fromList(utf8.encode(text)));

  factory ClipPayload.image(Uint8List bytes, {String mime = 'image/png'}) =>
      ClipPayload(kind: ClipKind.CLIP_KIND_IMAGE, mime: mime, bytes: bytes);

  final ClipKind kind;
  final String mime;
  final Uint8List bytes;

  bool get isText => kind == ClipKind.CLIP_KIND_TEXT;
  bool get isImage => kind == ClipKind.CLIP_KIND_IMAGE;

  /// Text content (malformed UTF-8 is replaced).
  String? get text => isText ? utf8.decode(bytes, allowMalformed: true) : null;
}

enum ClipItemStatus {
  /// Metadata known, content not decrypted yet.
  encrypted,

  /// Downloading / decrypting.
  loading,

  /// Decrypted payload available.
  ready,

  /// Decryption failed (tampered or key missing).
  decryptFailed,

  /// Our own clip being uploaded.
  uploading,

  /// Our own clip failed to upload (retry possible).
  uploadFailed,
}

/// One entry of the history list (S08) / current clip (ClipCard).
class HistoryItem {
  const HistoryItem({
    required this.info,
    required this.status,
    this.payload,
    this.fromSelf = false,
    this.isReplay = false,
  });

  final ClipInfo info;
  final ClipItemStatus status;
  final ClipPayload? payload;
  final bool fromSelf;

  /// The clip's authenticated `created_at` is older than the newest clip
  /// already seen in this namespace by more than `SyncEngine.replaySkew`:
  /// most likely an old clip replayed by the server as "new". It is still
  /// shown in the history, but must NOT be written into the system
  /// clipboard automatically (auto-receive) or announced as new.
  final bool isReplay;

  String get id => info.header.clipId;
  ClipKind get kind => info.header.kind;
  int get size => info.header.plaintextSize.toInt();
  int get epoch => info.header.epoch;
  String get senderName => info.senderDisplayName;
  DateTime get time => info.hasReceivedAt()
      ? info.receivedAt.toDateTime()
      : info.header.createdAt.toDateTime();

  /// First non-empty line of a text clip.
  String? get previewLine {
    final t = payload?.text;
    if (t == null) return null;
    return t
        .split(RegExp(r'\r?\n'))
        .firstWhere((l) => l.trim().isNotEmpty, orElse: () => '')
        .trim();
  }

  HistoryItem copyWith({
    ClipInfo? info,
    ClipItemStatus? status,
    ClipPayload? payload,
    bool? isReplay,
  }) =>
      HistoryItem(
        info: info ?? this.info,
        status: status ?? this.status,
        payload: payload ?? this.payload,
        fromSelf: fromSelf,
        isReplay: isReplay ?? this.isReplay,
      );
}

enum ConnectionStatus {
  /// Not started / stopped (no session).
  idle,

  /// First connection attempt.
  connecting,

  /// Welcome received; live.
  online,

  /// Lost connection; retrying with backoff.
  reconnecting,

  /// Several attempts failed (network down).
  offline,
}

/// Events for toasts / auto-receive.
sealed class SyncEvent {
  const SyncEvent();
}

class ClipAddedEvent extends SyncEvent {
  const ClipAddedEvent(this.item);
  final HistoryItem item;
  bool get fromSelf => item.fromSelf;

  /// See [HistoryItem.isReplay]: do not auto-write into the clipboard.
  bool get isReplay => item.isReplay;
}

class ClipDeletedEvent extends SyncEvent {
  const ClipDeletedEvent(this.clipId, this.reason);
  final String clipId;
  final ClipDeletedReason reason;
}

class QueuedPushSentEvent extends SyncEvent {
  const QueuedPushSentEvent(this.item);
  final HistoryItem item;
}

class KeyServedEvent extends SyncEvent {
  const KeyServedEvent(this.deviceName);
  final String deviceName;
}

enum PushResult { sent, queued, duplicate }

class ClipTooLargeException implements Exception {
  ClipTooLargeException(this.size, this.max);
  final int size;
  final int max;
  @override
  String toString() => 'ClipTooLargeException($size > $max)';
}

class MissingKeyException implements Exception {
  MissingKeyException(this.epoch);
  final int epoch;
  @override
  String toString() => 'MissingKeyException(epoch $epoch)';
}

class EmptyClipException implements Exception {
  @override
  String toString() => 'EmptyClipException';
}
