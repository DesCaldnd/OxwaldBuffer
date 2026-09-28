import 'dart:convert';
import 'dart:typed_data';

import 'package:buffer_core/buffer_core.dart';
import 'package:fixnum/fixnum.dart';

import 'sample_images.dart';

/// Fixed "now" for goldens: Thu 25 Sep 2026, 14:34 local.
final sampleNow = DateTime(2026, 9, 25, 14, 34);

const sampleCertHex =
    'a1f39c0e77b2d41a5e60c3b80f2d91aa4c7e2b19e8d036f5ab027c4d11e9f0b6';
const sampleFingerprint = 'KQ7M · 4ZTD · 9HXA · B2PN';

const sampleText =
    'Привет! Вот адрес на завтра:\nул. Садовая, 14, кв. 52, домофон 52В\n'
    'Подъезд со стороны двора, 4 этаж.\n\nИ не забудь забрать ключи от гаража '
    'у соседей — они будут дома после 18:00.';

const sampleDevice = DeviceDescriptor(
    displayName: 'MacBook Pro Ивана', platform: Platform.PLATFORM_MACOS);

/// Namespaces of the mockups: Семья (active), Работа, Личное (needs login).
final nsFamily = NamespaceConfig(
    id: 'ns-family',
    address: const ServerAddress('clip.home.lan', 7443),
    name: 'family',
    label: 'Семья',
    color: NamespaceColor.indigo,
    pinnedCertSha256: sampleCertHex,
    deviceName: 'MacBook Pro Ивана');
final nsWork = NamespaceConfig(
    id: 'ns-work',
    address: const ServerAddress('buffer.acme.io', 7443),
    name: 'team-dev',
    label: 'Работа',
    color: NamespaceColor.teal);
final nsPersonal = NamespaceConfig(
    id: 'ns-personal',
    address: const ServerAddress('192.168.1.20', 7443),
    name: 'personal',
    label: 'Личное',
    color: NamespaceColor.amber);
final sampleNamespaces = [nsFamily, nsWork, nsPersonal];

Timestamp _ts(DateTime t) => Timestamp.fromDateTime(t.toUtc());

HistoryItem clipItem({
  required String id,
  required String sender,
  required DateTime time,
  String? text,
  String? mime,
  List<int>? image,
  ClipItemStatus status = ClipItemStatus.ready,
  bool fromSelf = false,
  int epoch = 3,
  Platform platform = Platform.PLATFORM_MACOS,
  bool pinned = false,
  Duration? sensitiveTtl,
  DateTime? expiresAt,
  SignatureStatus? signature,
}) {
  final payload = text != null
      ? (mime == null
          ? ClipPayload.text(text)
          : ClipPayload(
              kind: ClipKind.CLIP_KIND_TEXT,
              mime: mime,
              bytes: Uint8List.fromList(utf8.encode(text))))
      : (image != null ? ClipPayload.image(Uint8List.fromList(image)) : null);
  final size = payload?.bytes.length ?? 0;
  return HistoryItem(
    info: ClipInfo(
      header: ClipHeader(
        clipId: id,
        epoch: epoch,
        senderDeviceId: 'dev-$sender',
        kind: image != null ? ClipKind.CLIP_KIND_IMAGE : ClipKind.CLIP_KIND_TEXT,
        mime: image != null ? 'image/png' : (mime ?? 'text/plain;charset=utf-8'),
        plaintextSize: Int64(size),
        createdAt: _ts(time),
        sensitiveTtlSeconds: sensitiveTtl?.inSeconds ?? 0,
      ),
      receivedAt: _ts(time),
      senderDisplayName: sender,
      senderPlatform: platform,
      pinned: pinned,
      pinnedAt: pinned ? _ts(time) : null,
      expiresAt: expiresAt == null ? null : _ts(expiresAt),
      signed: signature != null && signature != SignatureStatus.unverified,
    ),
    status: status,
    payload: status == ClipItemStatus.ready ||
            status == ClipItemStatus.uploading ||
            status == ClipItemStatus.uploadFailed
        ? payload
        : null,
    fromSelf: fromSelf,
    signature: signature,
  );
}

DateTime _today(int h, int m) =>
    DateTime(sampleNow.year, sampleNow.month, sampleNow.day, h, m);
DateTime _yesterday(int h, int m) => _today(h, m).subtract(const Duration(days: 1));

/// History of the mockups (S08), newest first.
List<HistoryItem> sampleHistory() => [
      clipItem(id: 'c1', sender: 'MacBook Pro', time: _today(14, 32), text: sampleText),
      clipItem(
          id: 'c2',
          sender: 'Pixel 8',
          time: _today(14, 10),
          image: sunsetPng,
          platform: Platform.PLATFORM_ANDROID),
      clipItem(
          id: 'c3',
          sender: 'MacBook Pro Ивана',
          time: _today(13, 55),
          text: 'https://github.com/acme/buffer/pull/42/files',
          fromSelf: true),
      clipItem(
          id: 'c4',
          sender: 'iPhone Ивана',
          time: _yesterday(21, 3),
          image: tealPng,
          platform: Platform.PLATFORM_IOS),
      clipItem(
          id: 'c5',
          sender: 'Pixel 8',
          time: _yesterday(18, 47),
          text: 'Код подтверждения: 482 913',
          platform: Platform.PLATFORM_ANDROID),
      clipItem(
          id: 'c6',
          sender: 'ThinkPad',
          time: _yesterday(12, 40),
          text: 'docker compose -f deploy/prod.yml up -d',
          platform: Platform.PLATFORM_WINDOWS),
      clipItem(
          id: 'c7',
          sender: 'MacBook Pro',
          time: _yesterday(9, 15),
          text: 'Список покупок: молоко, хлеб, яйца, сыр'),
    ];

DeviceView device({
  required String id,
  required String name,
  required Platform platform,
  required String fingerprint,
  bool online = true,
  bool self = false,
  bool proofValid = true,
  DateTime? lastSeen,
}) =>
    DeviceView(
      info: DeviceInfo(
        deviceId: id,
        displayName: name,
        platform: platform,
        online: online,
        lastSeenAt: _ts(lastSeen ?? sampleNow),
        registeredAt: _ts(DateTime(2026, 9, 1)),
      ),
      isSelf: self,
      proofValid: proofValid,
      fingerprint: fingerprint,
    );

/// Devices of the mockups (S10); [unverified] adds a bad-proof device.
List<DeviceView> sampleDevices({bool unverified = false}) => [
      device(
          id: 'd-mbp',
          name: 'MacBook Pro Ивана',
          platform: Platform.PLATFORM_MACOS,
          fingerprint: sampleFingerprint,
          self: true),
      device(
          id: 'd-pixel',
          name: 'Pixel 8',
          platform: Platform.PLATFORM_ANDROID,
          fingerprint: 'R3VC · 8LQE · 2WJY · T5HD'),
      device(
          id: 'd-thinkpad',
          name: 'ThinkPad (Windows)',
          platform: Platform.PLATFORM_WINDOWS,
          fingerprint: 'M9PA · C4XK · 7NRF · 1QZE'),
      device(
          id: 'd-iphone',
          name: 'iPhone Ивана',
          platform: Platform.PLATFORM_IOS,
          fingerprint: 'D8TB · Y6WS · 3KMV · H2LA',
          online: false,
          lastSeen: sampleNow.subtract(const Duration(hours: 3))),
      if (unverified)
        device(
            id: 'd-unknown',
            name: 'Unknown device',
            platform: Platform.PLATFORM_ANDROID,
            fingerprint: 'ZZ41 · 0PQR · 88XA · JJ2M',
            proofValid: false),
    ];

final sampleEpoch = EpochInfo(
    epoch: 3, createdAt: _ts(DateTime(2026, 9, 12, 10)));

/// Capabilities of a v1.2 server where every device is ≥ 1.4.0.
const v12Features = SessionFeatures(
    contractRevision: 2,
    maxPinned: 10,
    richContent: true,
    hideMetadata: true,
    signing: true,
    uploadResume: true,
    keyRotationDays: 30);

/// Ready-made [ClientState]s for screens and goldens.
abstract final class Samples {
  static ClientState home({
    String activeId = 'ns-family',
    List<HistoryItem>? history,
    ConnectionStatus connection = ConnectionStatus.online,
    KeyState keys = const KeyState(KeyStatus.ready, currentEpoch: 3),
    SessionState session = const SessionState(SessionStatus.active),
    bool unverified = false,
    bool queued = false,
    SessionFeatures features = const SessionFeatures(),
  }) =>
      ClientState(
        namespaces: NamespaceListState(sampleNamespaces, activeId),
        needsLogin: const {'ns-personal'},
        session: session,
        connection: connection,
        keys: keys,
        history: history ?? sampleHistory(),
        devices: sampleDevices(unverified: unverified),
        epoch: sampleEpoch,
        queued: queued,
        initialized: true,
        features: features,
      );

  /// S05a.
  static ClientState text() => home();

  /// S05b: image clip is current.
  static ClientState image() {
    final h = sampleHistory();
    return home(history: [h[1], h[0], ...h.skip(2)]);
  }

  /// S05c: «Работа» with an empty shared buffer.
  static ClientState empty() => home(activeId: 'ns-work', history: const []);

  /// S05d.
  static ClientState offline() => home(connection: ConnectionStatus.offline);

  /// S07.
  static ClientState waitingKey() => home(
      history: const [],
      keys: const KeyState(KeyStatus.waiting, currentEpoch: 3));

  /// S13: «Работа» password changed.
  static ClientState sessionExpired() => home(
      activeId: 'ns-work',
      connection: ConnectionStatus.idle,
      session: const SessionState(
          SessionStatus.needsPassword, SessionEndReason.passwordChanged));

  /// S01: first launch.
  static const welcome = ClientState(initialized: true);
}
