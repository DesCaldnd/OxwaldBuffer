/// Shared steps for the interop scenarios.
library;

import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:buffer_core/buffer_core.dart' hide Platform;
import 'package:test/test.dart';

import 'dart_device.dart';
import 'it_server.dart';

/// Runs [op], waiting out RATE_LIMITED (the server delays an IP after failed
/// logins; every test client shares 127.0.0.1).
Future<T> retryRateLimited<T>(Future<T> Function() op) async {
  for (var i = 0;; i++) {
    try {
      return await op();
    } on BufferApiException catch (e) {
      if (!e.has(ErrorReason.ERROR_REASON_RATE_LIMITED) || i > 10) rethrow;
      await Future<void>.delayed(
          Duration(seconds: e.retryAfterSeconds ?? 1, milliseconds: 100));
    }
  }
}

/// Adds [ns] on [d] through the connect link printed by the server.
Future<void> addViaLink(DartDevice d, ItServer s, String ns, String password) async {
  final link = ConnectLink.parse(s.connectLink(ns)!);
  final check = await d.client.checkLink(link);
  await retryRateLimited(() => d.client
      .addNamespace(check: check, password: password, deviceName: d.name));
}

/// Pushes [p] from [d] and returns the new clip id.
Future<String> pushFrom(DartDevice d, ClipPayload p) async {
  final before = {for (final h in d.state.history) h.id};
  expect(await d.client.push(p), PushResult.sent);
  final s = await d.until(
      (s) => s.history.any((h) => h.fromSelf && !before.contains(h.id)),
      'own clip in history');
  return s.history.firstWhere((h) => h.fromSelf && !before.contains(h.id)).id;
}

/// Random bytes with a PNG signature (the server only checks the MIME type).
Uint8List fakePng(int size, [int seed = 1]) {
  final r = Random(seed);
  final b = Uint8List(size);
  for (var i = 0; i < size; i++) {
    b[i] = r.nextInt(256);
  }
  b.setAll(0, const [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
  return b;
}

Matcher apiError(ErrorReason r) =>
    isA<BufferApiException>().having((e) => e.reason, 'reason', r);
