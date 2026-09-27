import 'dart:async';
import 'dart:io';

/// TCP proxy that can abruptly cut every connection once a number of bytes
/// has flowed server → client (simulates a network drop mid-download).
class CutProxy {
  CutProxy(this.targetPort);

  final int targetPort;
  ServerSocket? _server;
  final _links = <(Socket, Socket)>[];
  int? _cutAfter;
  int _counted = 0;
  final _cut = Completer<void>();

  int get port => _server!.port;

  /// Completes when the armed cut happened.
  Future<void> get cut => _cut.future;

  Future<void> start() async {
    _server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _server!.listen((client) async {
      final upstream =
          await Socket.connect(InternetAddress.loopbackIPv4, targetPort);
      final link = (client, upstream);
      _links.add(link);
      void close() {
        client.destroy();
        upstream.destroy();
        _links.remove(link);
      }

      client.listen(upstream.add, onDone: close, onError: (Object _) => close());
      upstream.listen((d) {
        client.add(d);
        final limit = _cutAfter;
        if (limit != null) {
          _counted += d.length;
          if (_counted >= limit) {
            _cutAfter = null;
            cutAll();
            if (!_cut.isCompleted) _cut.complete();
          }
        }
      }, onDone: close, onError: (Object _) => close());
    });
  }

  /// Cuts all connections after [bytes] more bytes server → client.
  void armCut(int bytes) {
    _counted = 0;
    _cutAfter = bytes;
  }

  void cutAll() {
    for (final (c, u) in List.of(_links)) {
      c.destroy();
      u.destroy();
    }
    _links.clear();
  }

  Future<void> stop() async {
    cutAll();
    await _server?.close();
  }
}
