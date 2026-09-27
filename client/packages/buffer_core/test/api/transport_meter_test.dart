import 'dart:async';

import 'package:buffer_core/src/api/transport_meter.dart';
import 'package:test/test.dart';

void main() {
  const mib = 1024 * 1024;

  test('reserve passes while the backlog is within the limit', () async {
    final m = TransportMeter(defaultLimit: 2 * mib);
    await m.reserve(mib);
    await m.reserve(mib);
    await m.reserve(mib); // backlog 2 MiB ≤ limit → allowed, now 3 MiB
    expect(m.backlog, 3 * mib);
    var passed = false;
    final f = m.reserve(mib).then((_) => passed = true);
    await Future<void>.delayed(Duration.zero);
    expect(passed, isFalse, reason: '3 MiB unsent > 2 MiB limit');
    m.onWritten(mib ~/ 2);
    await Future<void>.delayed(Duration.zero);
    expect(passed, isFalse);
    m.onWritten(mib ~/ 2);
    await f;
    expect(passed, isTrue);
    expect(m.backlog, 3 * mib);
  });

  test('4 GiB producer never gets more than limit + one chunk ahead',
      () async {
    // 4096 × 1 MiB chunks, the "socket" drains 1 MiB per tick: nothing is
    // allocated, only the accounting is exercised.
    final m = TransportMeter(defaultLimit: 4 * mib);
    const chunks = 4096;
    var maxBacklog = 0;
    var produced = 0;
    final drain = Timer.periodic(Duration.zero, (_) {
      if (m.backlog > 0) m.onWritten(mib);
    });
    for (var i = 0; i < chunks; i++) {
      await m.reserve(mib);
      produced++;
      if (m.backlog > maxBacklog) maxBacklog = m.backlog;
    }
    drain.cancel();
    expect(produced, chunks);
    expect(maxBacklog, lessThanOrEqualTo(5 * mib));
  });

  test('waiters are released in order', () async {
    final m = TransportMeter(defaultLimit: 0);
    await m.reserve(10);
    final order = <int>[];
    final a = m.reserve(10).then((_) => order.add(1));
    final b = m.reserve(10).then((_) => order.add(2));
    m.onWritten(10);
    await a;
    expect(order, [1]);
    m.onWritten(10);
    await b;
    expect(order, [1, 2]);
  });

  test('no socket progress for the stall time → TimeoutException', () async {
    final m = TransportMeter(defaultLimit: 0);
    await m.reserve(10);
    await expectLater(
        m.reserve(10, stall: const Duration(milliseconds: 30)),
        throwsA(isA<TimeoutException>()));
    // Progress keeps a waiter alive.
    final f = m.reserve(10, stall: const Duration(milliseconds: 60));
    for (var i = 0; i < 4; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
      m.onWritten(1);
    }
    m.onWritten(10);
    await f;
  });

  test('a new connection forgets the backlog of the old one', () async {
    final m = TransportMeter(defaultLimit: 0);
    await m.reserve(100);
    final f = m.reserve(10);
    m.onConnect();
    await f;
    expect(m.backlog, 10);
  });

  test('other traffic does not build credit beyond the limit', () async {
    final m = TransportMeter(defaultLimit: 10);
    m.onWritten(1000); // event stream etc.
    await m.reserve(10);
    await m.reserve(10);
    expect(m.backlog, 20);
  });
}
