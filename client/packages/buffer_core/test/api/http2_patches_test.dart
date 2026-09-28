import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:http2/transport.dart';
import 'package:test/test.dart';

/// Regression tests for the vendored package:http2 fixes
/// (client/packages/third_party/http2/PATCH.md, hunks 4 and 5).
void main() {
  // Hunk 4: terminating a connection while a stream closed by both ends
  // still has undelivered messages for a paused consumer used to trip
  // `assert(_stream2messageQueue.isEmpty)` in ConnectionMessageQueueIn; the
  // messages are now delivered to the consumer.
  test('terminate with a closed stream whose consumer is paused', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final serverConn = Completer<ServerTransportConnection>();
    final requestPaused = Completer<StreamSubscription<StreamMessage>>();
    final responded = Completer<void>();
    server.listen((socket) {
      final conn = ServerTransportConnection.viaSocket(socket);
      serverConn.complete(conn);
      conn.incomingStreams.listen((stream) {
        late StreamSubscription<StreamMessage> sub;
        sub = stream.incomingMessages.listen((m) {
          // Take the headers, then stop reading: the rest of the request
          // (data + END_STREAM) stays queued at the connection level.
          if (m is HeadersStreamMessage) {
            sub.pause();
            requestPaused.complete(sub);
            stream.sendHeaders([Header.ascii(':status', '200')],
                endStream: true);
            responded.complete();
          }
        });
      });
    });

    final socket =
        await Socket.connect(InternetAddress.loopbackIPv4, server.port);
    final client = ClientTransportConnection.viaSocket(socket);
    addTearDown(client.terminate);
    final s = client.makeRequest(_request);
    final responseDone = s.incomingMessages.drain<void>();
    await requestPaused.future;
    await responded.future;
    s.sendData(List.filled(100, 1), endStream: true);
    await responseDone;
    // Frames are handled in order: once the PING is answered the server has
    // processed the request body and END_STREAM.
    await client.ping();

    final conn = await serverConn.future;
    await conn.terminate().timeout(const Duration(seconds: 5));
    // The request had fully arrived: its reader still gets the rest of it
    // (the body and the end of the stream), without an error.
    final sub = await requestPaused.future;
    final ended = Completer<void>();
    final body = <int>[];
    Object? error;
    sub
      ..onData((m) {
        if (m is DataStreamMessage) body.addAll(m.bytes);
      })
      ..onError((Object e) => error = e)
      ..onDone(ended.complete)
      ..resume();
    await ended.future.timeout(const Duration(seconds: 5));
    expect(error, isNull);
    expect(body, List.filled(100, 1));
  });

  // Hunk 5 (backport of http2 3.1.0): HEADERS arriving for a stream the
  // client already reset (a cancelled gRPC call whose trailers were in
  // flight) used to be a connection-level PROTOCOL_ERROR that failed every
  // other call on the connection.
  test('HEADERS for a stream the client reset keep the connection', () async {
    final server = await _RawH2Server.start();
    addTearDown(server.close);
    final socket =
        await Socket.connect(InternetAddress.loopbackIPv4, server.port);
    final client = ClientTransportConnection.viaSocket(socket);
    addTearDown(client.terminate);

    final s = client.makeRequest(_request);
    unawaited(s.incomingMessages.drain<void>().catchError((Object _) {}));
    await server.headers.future;
    s.terminate(); // RST_STREAM(CANCEL)
    // The server answers the reset with late HEADERS for that stream.
    await server.lateHeadersSent.future;

    // PING is handled after the late HEADERS: the connection is still up.
    await client.ping().timeout(const Duration(seconds: 5));
    expect(client.isOpen, isTrue);
    // The client told the server that stream is closed.
    await server.streamClosedRst.future.timeout(const Duration(seconds: 5));
  });

  test('HEADERS for a stream the server never had are still fatal', () async {
    final server = await _RawH2Server.start(unsolicitedStream: 2);
    addTearDown(server.close);
    final socket =
        await Socket.connect(InternetAddress.loopbackIPv4, server.port);
    final client = ClientTransportConnection.viaSocket(socket);
    addTearDown(client.terminate);
    final s = client.makeRequest(_request);
    final done = s.incomingMessages.drain<void>().then<Object?>(
        (_) => null,
        onError: (Object e) => e);
    expect(await done.timeout(const Duration(seconds: 5)),
        isA<TransportException>());
    expect(client.isOpen, isFalse);
  });
}

final _request = [
  Header.ascii(':method', 'POST'),
  Header.ascii(':scheme', 'http'),
  Header.ascii(':path', '/'),
  Header.ascii(':authority', 'localhost'),
];

/// A minimal HTTP/2 server speaking raw frames, to send what
/// ServerTransportConnection never would.
class _RawH2Server {
  _RawH2Server._(this._server, this.unsolicitedStream);

  static Future<_RawH2Server> start({int? unsolicitedStream}) async {
    final s = _RawH2Server._(
        await ServerSocket.bind(InternetAddress.loopbackIPv4, 0),
        unsolicitedStream);
    s._server.listen(s._serve);
    return s;
  }

  final ServerSocket _server;

  /// When set: answer the first request with HEADERS on this (never
  /// opened, server-side) stream id instead.
  final int? unsolicitedStream;
  final headers = Completer<void>();
  final lateHeadersSent = Completer<void>();
  final streamClosedRst = Completer<void>();
  final _sockets = <Socket>[];
  final _buf = BytesBuilder();
  var _prefaceSkipped = false;

  int get port => _server.port;

  Future<void> close() async {
    for (final s in _sockets) {
      s.destroy();
    }
    await _server.close();
  }

  static const _preface = 24;
  static const _data = 0, _headers = 1, _rst = 3, _settings = 4, _ping = 6;
  static const _streamClosed = 5;

  /// HPACK: indexed ":status: 200".
  static const _status200 = [0x88];

  void _serve(Socket socket) {
    _sockets.add(socket);
    _frame(socket, _settings, 0, 0, const []);
    socket.listen((bytes) {
      _buf.add(bytes);
      var data = _buf.takeBytes();
      if (!_prefaceSkipped) {
        if (data.length < _preface) {
          _buf.add(data);
          return;
        }
        data = data.sublist(_preface);
        _prefaceSkipped = true;
      }
      var off = 0;
      while (data.length - off >= 9) {
        final len = (data[off] << 16) | (data[off + 1] << 8) | data[off + 2];
        if (data.length - off < 9 + len) break;
        final type = data[off + 3];
        final flags = data[off + 4];
        final stream = ((data[off + 5] & 0x7f) << 24) |
            (data[off + 6] << 16) |
            (data[off + 7] << 8) |
            data[off + 8];
        final payload = data.sublist(off + 9, off + 9 + len);
        off += 9 + len;
        _handle(socket, type, flags, stream, payload);
      }
      _buf.add(data.sublist(off));
    }, onError: (Object _) {});
  }

  void _handle(Socket socket, int type, int flags, int stream,
      List<int> payload) {
    switch (type) {
      case _settings when flags & 1 == 0:
        _frame(socket, _settings, 1, 0, const []);
      case _ping when flags & 1 == 0:
        _frame(socket, _ping, 1, 0, payload);
      case _headers:
        if (!headers.isCompleted) headers.complete();
        final u = unsolicitedStream;
        if (u != null) _frame(socket, _headers, 0x5, u, _status200);
      case _rst:
        final code = (payload[0] << 24) |
            (payload[1] << 16) |
            (payload[2] << 8) |
            payload[3];
        if (code == _streamClosed) {
          if (!streamClosedRst.isCompleted) streamClosedRst.complete();
        } else if (!lateHeadersSent.isCompleted) {
          // END_HEADERS | END_STREAM on the stream the client just reset.
          _frame(socket, _headers, 0x5, stream, _status200);
          lateHeadersSent.complete();
        }
      case _data:
        break;
    }
  }

  static void _frame(
      Socket socket, int type, int flags, int stream, List<int> payload) {
    socket.add([
      (payload.length >> 16) & 0xff,
      (payload.length >> 8) & 0xff,
      payload.length & 0xff,
      type,
      flags,
      (stream >> 24) & 0x7f,
      (stream >> 16) & 0xff,
      (stream >> 8) & 0xff,
      stream & 0xff,
      ...payload,
    ]);
  }
}
