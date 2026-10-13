import 'package:buffer_core/crypto.dart';
import 'package:buffer_core/src/bt/bt_crypto.dart';
import 'package:buffer_core/src/lan/lan_crypto.dart';
import 'package:test/test.dart';

void main() {
  late BtKeys k;
  final now = DateTime.utc(2026, 10, 13, 12, 3);
  const members = ['dev-a', 'dev-b', 'dev-c'];

  setUp(() async {
    k = await BtKeys.derive(await LanKeys.derive('family', randomBytes(32)));
  });

  test('tag: 16 bytes with the prefix; fits a legacy advertisement', () async {
    final t = await makeBtTag(k, 'dev-a', now: now);
    expect(t, hasLength(16));
    expect(isBtTag(t), isTrue);
    expect(t.sublist(0, 6), btTagPrefix);
    // flags (3) + complete list of 128-bit service UUIDs (2 + 16) ≤ 31.
    expect(3 + 2 + t.length, lessThanOrEqualTo(31));
    expect(uuidBytes(uuidString(t)), t);
  });

  test('members identify the device (current and adjacent windows)', () async {
    final t = await makeBtTag(k, 'dev-b', now: now);
    expect(await matchBtTag(k, t, members, now: now), 'dev-b');
    expect(await matchBtTag(k, t, members, now: now.add(btTagWindow)), 'dev-b');
    expect(
      await matchBtTag(k, t, members, now: now.subtract(btTagWindow)),
      'dev-b',
    );
    // Two windows away: stale (replayed) tag.
    expect(
      await matchBtTag(k, t, members, now: now.add(btTagWindow * 2)),
      isNull,
    );
  });

  test('rotation: every tag of one device looks unrelated', () async {
    final tags = {
      for (var i = 0; i < 50; i++)
        hexEncode(await makeBtTag(k, 'dev-a', now: now)),
    };
    expect(tags, hasLength(50));
    // Same salt, other window: different MAC too.
    final salt = [1, 2, 3, 4];
    final t1 = await makeBtTag(k, 'dev-a', now: now, salt: salt);
    final t2 = await makeBtTag(
      k,
      'dev-a',
      now: now.add(btTagWindow),
      salt: salt,
    );
    expect(t1.sublist(10), isNot(t2.sublist(10)));
    // Different devices with the same salt and window differ.
    final t3 = await makeBtTag(k, 'dev-b', now: now, salt: salt);
    expect(t1.sublist(10), isNot(t3.sublist(10)));
  });

  test('non-members and other namespaces cannot attribute a tag', () async {
    final t = await makeBtTag(k, 'dev-a', now: now);
    final other = await BtKeys.derive(
      await LanKeys.derive('family', randomBytes(32)),
    );
    expect(await matchBtTag(other, t, members, now: now), isNull);
    // Same proof key, other namespace name: other key.
    final pk = randomBytes(32);
    final k1 = await BtKeys.derive(await LanKeys.derive('family', pk));
    final k2 = await BtKeys.derive(await LanKeys.derive('work', pk));
    final t1 = await makeBtTag(k1, 'dev-a', now: now);
    expect(await matchBtTag(k1, t1, members, now: now), 'dev-a');
    expect(await matchBtTag(k2, t1, members, now: now), isNull);
  });

  test(
    'unknown devices, foreign UUIDs and tampered tags do not match',
    () async {
      final t = await makeBtTag(k, 'dev-x', now: now);
      expect(await matchBtTag(k, t, members, now: now), isNull);
      final u = await makeBtTag(k, 'dev-a', now: now);
      for (final i in [6, 9, 10, 15]) {
        final bad = [...u];
        bad[i] ^= 1;
        expect(
          await matchBtTag(k, bad, members, now: now),
          isNull,
          reason: '$i',
        );
      }
      final foreign = uuidBytes('0000180f-0000-1000-8000-00805f9b34fb');
      expect(isBtTag(foreign), isFalse);
      expect(await matchBtTag(k, foreign, members, now: now), isNull);
      expect(isBtTag(uuidBytes(btServiceUuid)), isFalse);
    },
  );
}
