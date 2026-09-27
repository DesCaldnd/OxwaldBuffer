import 'dart:math';

import 'package:buffer_core/src/sync/backoff.dart';
import 'package:test/test.dart';

void main() {
  test('grows exponentially with jitter and caps at 30 s', () {
    final b = Backoff(random: Random(1));
    final ds = [for (var i = 0; i < 10; i++) b.next().inMilliseconds];
    expect(ds.first, inInclusiveRange(800, 1200));
    expect(ds[1], inInclusiveRange(1600, 2400));
    expect(ds.last, inInclusiveRange(24000, 36000));
    b.reset();
    expect(b.next().inMilliseconds, lessThanOrEqualTo(1200));
  });
}
