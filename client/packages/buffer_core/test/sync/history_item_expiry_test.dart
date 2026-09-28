import 'package:buffer_core/buffer_core.dart';
import 'package:test/test.dart';

/// A sensitive clip's local expiry is bounded by its authenticated TTL
/// (CONTRACT.md §13.2): the server's `expires_at` / `received_at` cannot
/// extend it.
void main() {
  final created = DateTime.utc(2026, 1, 1, 12);
  const ttl = Duration(seconds: 30);

  HistoryItem item({
    int ttlSeconds = 30,
    DateTime? receivedAt,
    DateTime? expiresAt,
  }) {
    final info = ClipInfo(
      header: ClipHeader(
        clipId: 'c',
        sensitiveTtlSeconds: ttlSeconds,
        createdAt: Timestamp.fromDateTime(created),
      ),
    );
    if (receivedAt != null) {
      info.receivedAt = Timestamp.fromDateTime(receivedAt);
    }
    if (expiresAt != null) {
      info.expiresAt = Timestamp.fromDateTime(expiresAt);
    }
    return HistoryItem(info: info, status: ClipItemStatus.ready);
  }

  test('honest server: received_at + ttl', () {
    final rx = created.add(const Duration(seconds: 2));
    expect(item(receivedAt: rx, expiresAt: rx.add(ttl)).expiresAt, rx.add(ttl));
  });

  test('a far-future expires_at is capped by received_at + ttl', () {
    final rx = created.add(const Duration(seconds: 2));
    expect(
      item(receivedAt: rx, expiresAt: DateTime.utc(2100)).expiresAt,
      rx.add(ttl),
    );
  });

  test('a forged received_at is capped by created_at + ttl + skew', () {
    expect(
      item(
        receivedAt: DateTime.utc(2099),
        expiresAt: DateTime.utc(2100),
      ).expiresAt,
      created.add(ttl + HistoryItem.sensitiveExpirySkew),
    );
  });

  test('without server times: created_at + ttl + skew', () {
    final i = item();
    expect(i.expiresAt, created.add(ttl + HistoryItem.sensitiveExpirySkew));
    expect(i.clipboardClearDelay(created), const Duration(seconds: 60));
    expect(i.clipboardClearDelay(DateTime.utc(2030)), Duration.zero);
  });

  test('an earlier server expires_at is honoured', () {
    final early = created.add(const Duration(seconds: 5));
    expect(item(receivedAt: created, expiresAt: early).expiresAt, early);
  });

  test('normal clips keep the server expires_at', () {
    expect(
      item(ttlSeconds: 0, expiresAt: DateTime.utc(2100)).expiresAt,
      DateTime.utc(2100),
    );
    expect(item(ttlSeconds: 0).expiresAt, isNull);
  });
}
