/// Drives integration/go/cmd/goclient (a server/pkg/testclient device) over
/// JSON lines on stdin/stdout.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'it_server.dart';

class GoPeerException implements Exception {
  GoPeerException(this.error, this.reason);
  final String error;
  final String reason;
  @override
  String toString() => 'GoPeerException($reason: $error)';
}

/// A decrypted clip as seen by the Go device.
class GoClip {
  GoClip(Map<String, Object?> m)
      : clipId = m['clip_id'] as String,
        kind = m['kind'] as int,
        mime = m['mime'] as String,
        epoch = m['epoch'] as int,
        sender = m['sender_device_id'] as String,
        data = base64.decode(m['data'] as String),
        signed = m['signed'] as bool?,
        signature = m['signature'] as String?;
  final String clipId;
  final int kind;
  final String mime;
  final int epoch;
  final String sender;
  final Uint8List data;

  /// Contract v1.2, only when fetched with `verify`: `ClipInfo.signed` and
  /// the Go side's verdict ("verified", "invalid" or "unverified").
  final bool? signed;
  final String? signature;
  String get text => utf8.decode(data);
}

class GoPeer {
  GoPeer._(this._proc) {
    _proc.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((l) => _replies.add(l));
    _proc.stderr.transform(utf8.decoder).listen(stderrLog.write);
  }

  final Process _proc;
  final _replies = StreamController<String>();
  late final _it = StreamIterator(_replies.stream);
  final stderrLog = StringBuffer();
  late String deviceId;

  static Future<GoPeer> start(ItServer s, String ns, String password,
      {String name = 'Go device'}) async {
    final p = await Process.start(s.bin.goclient, [
      '--addr', '127.0.0.1:${s.port}', '--fp', s.fingerprintHex, //
      '--ns', ns, '--password', password, '--name', name,
    ]);
    return GoPeer._(p);
  }

  Future<Map<String, Object?>> cmd(Map<String, Object?> req,
      {Duration timeout = const Duration(seconds: 60)}) async {
    _proc.stdin.writeln(jsonEncode(req));
    await _proc.stdin.flush();
    final ok = await _it.moveNext().timeout(timeout);
    if (!ok) throw StateError('goclient exited: $stderrLog');
    final m = jsonDecode(_it.current) as Map<String, Object?>;
    if (m['ok'] != true) {
      throw GoPeerException('${m['error']}', '${m['reason']}');
    }
    return m;
  }

  Future<int> login() async {
    final r = await cmd({'cmd': 'login'});
    deviceId = r['device_id'] as String;
    return r['current_epoch'] as int;
  }

  Future<void> subscribe() => cmd({'cmd': 'subscribe'});

  Future<String> push(int kind, String mime, List<int> data, {bool sign = false}) async =>
      (await cmd({'cmd': 'push', 'kind': kind, 'mime': mime, 'data': base64.encode(data), 'sign': sign}))['clip_id']
          as String;

  Future<String> pushText(String text, {bool sign = false}) =>
      push(1, 'text/plain; charset=utf-8', utf8.encode(text), sign: sign);

  /// Contract v1.2: gives the Go device an Ed25519 signing key (sent at the
  /// next login, registered at once if already logged in). Returns the
  /// public key.
  Future<Uint8List> enableSigning() async =>
      base64.decode((await cmd({'cmd': 'enable_signing'}))['signing_public_key'] as String);

  /// Next clip from another device; with [verify] it is fetched with its
  /// signature trailer, which the Go side verifies ([GoClip.signature]).
  Future<GoClip> waitClip({int timeoutMs = 20000, bool verify = false}) async => GoClip(await cmd(
      {'cmd': 'wait_clip', 'timeout_ms': timeoutMs, 'verify': verify},
      timeout: Duration(milliseconds: timeoutMs + 10000)));

  Future<void> waitKey(int epoch, {int timeoutMs = 20000}) =>
      cmd({'cmd': 'wait_key', 'epoch': epoch, 'timeout_ms': timeoutMs});

  Future<Map<String, Object?>> state() => cmd({'cmd': 'state'});

  Future<void> revoke(String deviceId) => cmd({'cmd': 'revoke', 'device_id': deviceId});

  Future<void> close() async {
    try {
      await cmd({'cmd': 'quit'}, timeout: const Duration(seconds: 5));
    } catch (_) {
      // already gone
    }
    _proc.kill();
    await _proc.exitCode;
  }
}

/// Go logins can also hit the per-IP failure delay.
Future<T> retryGo<T>(Future<T> Function() op) async {
  for (var i = 0;; i++) {
    try {
      return await op();
    } on GoPeerException catch (e) {
      if (e.reason != 'ERROR_REASON_RATE_LIMITED' || i > 10) rethrow;
      await Future<void>.delayed(const Duration(seconds: 2));
    }
  }
}
