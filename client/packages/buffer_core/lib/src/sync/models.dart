import 'dart:convert';
import 'dart:typed_data';

import '../crypto/clip_crypto.dart';
import '../crypto/signing.dart' show SignatureStatus;
import '../gen/buffer/v1/clips.pb.dart';
import '../gen/buffer/v1/common.pb.dart';
import '../gen/buffer/v1/events.pbenum.dart';

/// Decrypted (or to-be-sent) clip content.
///
/// For opaque clips (contract v1.2) this is the decoded inner content: the
/// real kind/mime, never `CLIP_KIND_OPAQUE`.
class ClipPayload {
  ClipPayload(
      {required this.kind,
      required this.mime,
      required this.bytes,
      this.plainText});

  factory ClipPayload.text(String text) => ClipPayload(
      kind: ClipKind.CLIP_KIND_TEXT,
      mime: textMime,
      bytes: Uint8List.fromList(utf8.encode(text)));

  /// HTML text (contract v1.2, [htmlMime]): [html] is the markup source.
  /// [plainText] is the plain-text flavour of the clipboard, sent instead
  /// when some device cannot read HTML (CONTRACT.md §13.5); without it the
  /// tags are stripped ([htmlToPlainText]).
  factory ClipPayload.html(String html, {String? plainText}) => ClipPayload(
      kind: ClipKind.CLIP_KIND_TEXT,
      mime: htmlMime,
      bytes: Uint8List.fromList(utf8.encode(html)),
      plainText: plainText);

  /// Markdown text (contract v1.2, [markdownMime]); downgraded to the same
  /// source as plain text when needed.
  factory ClipPayload.markdown(String markdown) => ClipPayload(
      kind: ClipKind.CLIP_KIND_TEXT,
      mime: markdownMime,
      bytes: Uint8List.fromList(utf8.encode(markdown)));

  factory ClipPayload.image(Uint8List bytes, {String mime = 'image/png'}) =>
      ClipPayload(kind: ClipKind.CLIP_KIND_IMAGE, mime: mime, bytes: bytes);

  final ClipKind kind;
  final String mime;
  final Uint8List bytes;

  /// Sender side only: plain-text flavour of an HTML clip (not transmitted).
  final String? plainText;

  bool get isText => kind == ClipKind.CLIP_KIND_TEXT;
  bool get isImage => kind == ClipKind.CLIP_KIND_IMAGE;

  /// `text/html` clip (render only on demand and sanitized).
  bool get isHtml => isText && mime == htmlMime;

  /// `text/markdown` clip.
  bool get isMarkdown => isText && mime == markdownMime;

  /// HTML or Markdown.
  bool get isRichText => isHtml || isMarkdown;

  /// Text content (malformed UTF-8 is replaced).
  String? get text => isText ? utf8.decode(bytes, allowMalformed: true) : null;

  /// This payload as `text/plain` (HTML: [plainText] or tags stripped;
  /// Markdown: the source). Returns itself for plain text and images.
  ClipPayload toPlainText() {
    if (!isRichText) return this;
    final t = isHtml ? (plainText ?? htmlToPlainText(text!)) : text!;
    return ClipPayload.text(t);
  }
}

final _tags = RegExp(r'<[^>]*>');
final _blockEnd = RegExp(r'</(p|div|li|tr|h[1-6])\s*>|<br\s*/?>', caseSensitive: false);
final _dropBlocks = RegExp(r'<(script|style)\b[^>]*>[\s\S]*?</\1\s*>', caseSensitive: false);
const _entities = {
  '&amp;': '&',
  '&lt;': '<',
  '&gt;': '>',
  '&quot;': '"',
  '&#39;': "'",
  '&apos;': "'",
  '&nbsp;': ' ',
};

/// Crude plain-text rendering of HTML markup (tags stripped, line breaks at
/// block ends, basic entities decoded): the fallback flavour when an HTML
/// clip must be sent as plain text and no plain flavour is known.
String htmlToPlainText(String html) {
  var s = html.replaceAll(_dropBlocks, '').replaceAll(_blockEnd, '\n');
  s = s.replaceAll(_tags, '');
  _entities.forEach((k, v) => s = s.replaceAll(k, v));
  return s.trim();
}

enum ClipItemStatus {
  /// Metadata known, content not decrypted yet.
  encrypted,

  /// Downloading / decrypting.
  loading,

  /// Decrypted payload available.
  ready,

  /// Decryption failed (tampered, damaged opaque envelope or key missing).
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
    this.signature,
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

  /// Sender signature check (contract v1.2, spec §15.4), known once the
  /// content was decrypted (null before). [SignatureStatus.untrusted]
  /// (invalid, revoked sender, signature missing from a signing device):
  /// show a security warning and never auto-copy.
  final SignatureStatus? signature;

  String get id => info.header.clipId;

  /// Content kind: for opaque clips the decrypted inner kind (the header
  /// says `CLIP_KIND_OPAQUE` until then).
  ClipKind get kind => payload?.kind ?? info.header.kind;

  /// MIME of the content (inner MIME for opaque clips once decrypted).
  String get mime => payload?.mime ?? info.header.mime;

  /// Content size (for opaque clips the padded size until decrypted).
  int get size => payload?.bytes.length ?? info.header.plaintextSize.toInt();
  int get epoch => info.header.epoch;
  String get senderName => info.senderDisplayName;
  DateTime get time => info.hasReceivedAt()
      ? info.receivedAt.toDateTime()
      : info.header.createdAt.toDateTime();

  /// Hidden-metadata clip (contract v1.2): kind/mime are only known after
  /// decryption.
  bool get isOpaque => info.header.kind == ClipKind.CLIP_KIND_OPAQUE;

  /// Sensitive / self-destructing clip (contract v1.2, CONTRACT.md §13.2):
  /// mark the clipboard entry sensitive, never write it to disk, hide
  /// previews, clear the clipboard after [clipboardClearDelay].
  bool get isSensitive => info.header.sensitiveTtlSeconds != 0;

  /// Sender-chosen lifetime of a sensitive clip (null otherwise).
  Duration? get sensitiveTtl => isSensitive
      ? Duration(seconds: info.header.sensitiveTtlSeconds)
      : null;

  /// Clock skew tolerated between the sender's authenticated `created_at`
  /// and the server's `received_at` when bounding a sensitive clip's
  /// expiry (see [expiresAt]).
  static const sensitiveExpirySkew = Duration(minutes: 5);

  /// Scheduled deletion. Null = none (e.g. pinned normal clip).
  ///
  /// Normal clips: the server's `ClipInfo.expires_at`. Sensitive clips: the
  /// server's `expires_at` and `received_at` are not authenticated, so the
  /// local expiry is bounded by the authenticated TTL (CONTRACT.md §13.2):
  /// `min(expires_at, received_at + ttl, created_at + ttl +`
  /// [sensitiveExpirySkew]`)` — a malicious server cannot extend a secret's
  /// lifetime on this device.
  DateTime? get expiresAt {
    final server = info.hasExpiresAt() ? info.expiresAt.toDateTime() : null;
    final ttl = sensitiveTtl;
    if (ttl == null) return server;
    DateTime? at = server;
    void bound(DateTime t) {
      if (at == null || t.isBefore(at!)) at = t;
    }

    if (info.hasReceivedAt()) bound(info.receivedAt.toDateTime().add(ttl));
    if (info.header.hasCreatedAt()) {
      bound(info.header.createdAt.toDateTime().add(ttl + sensitiveExpirySkew));
    }
    return at;
  }

  /// Delay after which a sensitive clip written to the clipboard must be
  /// cleared: `min(expires_at − now, localSetting)` (CONTRACT.md §13.2;
  /// default setting 60 s). Null for normal clips.
  Duration? clipboardClearDelay(DateTime now,
      {Duration localSetting = const Duration(seconds: 60)}) {
    if (!isSensitive) return null;
    final e = expiresAt;
    if (e == null) return localSetting;
    final left = e.difference(now);
    if (left.isNegative) return Duration.zero;
    return left < localSetting ? left : localSetting;
  }

  /// Pinned by a member (contract v1.2): exempt from eviction and TTL.
  bool get pinned => info.pinned;
  DateTime? get pinnedAt =>
      info.hasPinnedAt() ? info.pinnedAt.toDateTime() : null;
  String? get pinnedByDeviceId =>
      info.pinnedByDeviceId.isEmpty ? null : info.pinnedByDeviceId;

  /// The server reports a signature trailer for this clip.
  bool get signed => info.signed;

  /// Content may be written into the system clipboard automatically
  /// (auto-receive): decrypted, not a replay, signature not untrusted
  /// (invalid, revoked sender, or missing from a device with a signing
  /// key).
  bool get canAutoCopy =>
      status == ClipItemStatus.ready &&
      payload != null &&
      !isReplay &&
      !(signature?.untrusted ?? false);

  /// First non-empty line of a text clip (null for sensitive clips: show
  /// "••••" until tapped).
  String? get previewLine {
    if (isSensitive) return null;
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
    SignatureStatus? signature,
  }) =>
      HistoryItem(
        info: info ?? this.info,
        status: status ?? this.status,
        payload: payload ?? this.payload,
        fromSelf: fromSelf,
        isReplay: isReplay ?? this.isReplay,
        signature: signature ?? this.signature,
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

/// A clip disappeared. Reason `CLIP_DELETED_REASON_SENSITIVE_EXPIRED`
/// (contract v1.2) also comes from the local expiry timer: clear the
/// clipboard if it still holds this content.
class ClipDeletedEvent extends SyncEvent {
  const ClipDeletedEvent(this.clipId, this.reason);
  final String clipId;
  final ClipDeletedReason reason;
}

/// A clip was pinned/unpinned by [byDeviceId] (contract v1.2).
class ClipPinnedEvent extends SyncEvent {
  const ClipPinnedEvent(this.clipId, this.pinned, this.byDeviceId, this.item);
  final String clipId;
  final bool pinned;
  final String byDeviceId;

  /// The updated history item (null if the clip is not cached).
  final HistoryItem? item;
}

/// `NamespaceSettingsChanged` (contract v1.2): limits/options were
/// replaced (see `AuthManager.limits` / `AuthManager.options`).
class NamespaceSettingsChangedEvent extends SyncEvent {
  const NamespaceSettingsChangedEvent(this.limits, this.options);
  final ServerLimits limits;
  final NamespaceOptions options;
}

class QueuedPushSentEvent extends SyncEvent {
  const QueuedPushSentEvent(this.item);
  final HistoryItem item;
}

/// A clip queued while offline as sensitive was NOT sent: when the queue
/// was flushed, sensitive clips were no longer supported (the server or a
/// device no longer allows v1.2 content, CONTRACT.md §13.5). It is never
/// silently sent as a normal, persistent clip; the user decides.
class QueuedPushDroppedEvent extends SyncEvent {
  const QueuedPushDroppedEvent(this.payload, this.sensitiveTtl);
  final ClipPayload payload;
  final Duration sensitiveTtl;
}

class KeyServedEvent extends SyncEvent {
  const KeyServedEvent(this.deviceName);
  final String deviceName;
}

enum PushResult { sent, queued, duplicate }

/// Result of `SyncEngine.pushClip` (contract v1.2 aware).
class PushOutcome {
  const PushOutcome(
    this.result, {
    this.clipId,
    this.downgradedToPlainText = false,
    this.sensitiveDropped = false,
    this.opaque = false,
    this.signed = false,
  });

  final PushResult result;

  /// Id of the sent clip ([PushResult.sent] only).
  final String? clipId;

  /// HTML/Markdown was sent as `text/plain` because some device reports a
  /// client < 1.4.0 or the server is pre-v1.2 (CONTRACT.md §13.5).
  final bool downgradedToPlainText;

  /// The clip was sent as a normal (non-sensitive) clip for the same reason.
  final bool sensitiveDropped;

  /// Sent as `CLIP_KIND_OPAQUE` (namespace option `hide_metadata`).
  final bool opaque;

  /// A signature trailer was sent.
  final bool signed;

  @override
  String toString() => 'PushOutcome($result, $clipId, plain: '
      '$downgradedToPlainText, sensitiveDropped: $sensitiveDropped, '
      'opaque: $opaque, signed: $signed)';
}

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

/// Pinning is not available: pre-v1.2 server or `max_pinned == 0`.
class PinningUnsupportedException implements Exception {
  const PinningUnsupportedException();
  @override
  String toString() => 'PinningUnsupportedException';
}

/// `RESOURCE_EXHAUSTED / TOO_MANY_PINNED`: already [maxPinned] pinned clips.
class TooManyPinnedException implements Exception {
  const TooManyPinnedException(this.maxPinned);
  final int maxPinned;
  @override
  String toString() => 'TooManyPinnedException(max $maxPinned)';
}
