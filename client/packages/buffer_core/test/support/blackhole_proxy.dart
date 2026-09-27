import 'dart:async';
import 'dart:io';

/// TCP proxy in front of a test server that can turn existing connections
/// into "half-dead" sockets: bytes are silently dropped in both directions
/// but nothing is closed — exactly what Android leaves behind after it kills
/// an app's network while backgrounded. New connections work normally.
class BlackholeProxy {
  BlackholeProxy(this.targetPort);

  final int targetPort;
  ServerSocket? _server;
  final _links = <_Link>[];

  int get port => _server!.port;
  int get connections => _links.length;

  Future<void> start() async {
    _server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _server!.listen((client) async {
      final upstream =
          await Socket.connect(InternetAddress.loopbackIPv4, targetPort);
      final link = _Link(client, upstream);
      _links.add(link);
      client.listen((d) {
        if (!link.dead) upstream.add(d);
      }, onDone: link.close, onError: (Object _) => link.close());
      upstream.listen((d) {
        if (!link.dead) client.add(d);
      }, onDone: link.close, onError: (Object _) => link.close());
    });
  }

  /// Every currently open connection stops delivering bytes (no FIN/RST).
  void blackholeExisting() {
    for (final l in _links) {
      l.dead = true;
    }
  }

  Future<void> stop() async {
    for (final l in _links) {
      l.close();
    }
    await _server?.close();
  }
}

class _Link {
  _Link(this.client, this.upstream);
  final Socket client;
  final Socket upstream;
  bool dead = false;

  void close() {
    client.destroy();
    upstream.destroy();
  }
}
