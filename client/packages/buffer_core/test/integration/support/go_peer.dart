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
        data = base64.decode(m['data'] as String);
  final String clipId;
  final int kind;
  final String mime;
  final int epoch;
  final String sender;
  final Uint8List data;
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

  Future<String> push(int kind, String mime, List<int> data) async =>
      (await cmd({'cmd': 'push', 'kind': kind, 'mime': mime, 'data': base64.encode(data)}))['clip_id']
          as String;

  Future<String> pushText(String text) =>
      push(1, 'text/plain; charset=utf-8', utf8.encode(text));

  Future<GoClip> waitClip({int timeoutMs = 20000}) async => GoClip(await cmd(
      {'cmd': 'wait_clip', 'timeout_ms': timeoutMs},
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
