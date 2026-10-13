import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:grpc/grpc.dart';
// Http2ClientConnection is not exported, but it is the only way to run a
// ClientChannel over a custom ClientTransportConnector with keepalive.
// ignore: implementation_imports
import 'package:grpc/src/client/http2_connection.dart' show Http2ClientConnection;
import 'package:grpc/grpc_connection_interface.dart' show ClientConnection;
import 'package:http2/transport.dart';

import 'pinned_tls.dart';

/// Backpressure for client-streamed requests (Upload).
///
/// grpc-dart never pauses the request stream of a call: whatever the
/// producer yields is queued in memory until HTTP/2 flow control lets it
/// out. A 4 GiB upload on a slow link would therefore be encrypted into RAM
/// far ahead of the network. The meter counts bytes actually handed to the
/// channel's sockets ([onWritten], fed by [MeteredTransportConnector]) and
/// [reserve] makes the producer wait while more than `limit` bytes it
/// queued are still unsent.
class TransportMeter {
  TransportMeter({this.defaultLimit = 4 * 1024 * 1024});

  /// Default backlog (bytes queued but not yet written) allowed by [reserve]
  /// (4 MiB = four 1 MiB chunks; mutable for tests).
  int defaultLimit;

  int _written = 0;
  int _queued = 0;
  final _waiters = Queue<_Waiter>();

  /// Bytes written to sockets so far (all calls of the channel).
  int get written => _written;

  /// Bytes queued by [reserve] and not yet written.
  int get backlog => _queued > _written ? _queued - _written : 0;

  void onWritten(int n) {
    _written += n;
    for (final w in _waiters) {
      w.progress();
    }
    _drain();
  }

  /// A new connection: whatever was queued on the old one is gone.
  void onConnect() {
    _queued = _written;
    _drain();
  }

  /// Waits until the backlog is at most [limit] (default [defaultLimit]),
  /// then accounts [bytes] as queued. Throws [TimeoutException] when the
  /// sockets make no progress for [stall] while waiting (a stuck
  /// connection that keepalive did not catch).
  Future<void> reserve(int bytes,
      {int? limit, Duration stall = const Duration(seconds: 60)}) {
    final max = limit ?? defaultLimit;
    if (_waiters.isEmpty && backlog <= max) {
      _queue(bytes);
      return Future.value();
    }
    final w = _Waiter(bytes, max, stall, this);
    _waiters.add(w);
    return w.completer.future;
  }

  void _queue(int bytes) {
    if (_queued < _written) _queued = _written;
    _queued += bytes;
  }

  void _drain() {
    while (_waiters.isNotEmpty) {
      final w = _waiters.first;
      if (w.completer.isCompleted) {
        _waiters.removeFirst();
        continue;
      }
      if (backlog > w.limit) return;
      _waiters.removeFirst();
      w.done();
      _queue(w.bytes);
      w.completer.complete();
    }
  }

  void _remove(_Waiter w) {
    _waiters.remove(w);
    _drain();
  }
}

class _Waiter {
  _Waiter(this.bytes, this.limit, this.stall, this.meter) {
    _arm();
  }
  final int bytes;
  final int limit;
  final Duration stall;
  final TransportMeter meter;
  final completer = Completer<void>();
  Timer? _timer;

  void _arm() {
    _timer?.cancel();
    _timer = Timer(stall, () {
      if (completer.isCompleted) return;
      completer.completeError(
          TimeoutException('no upload progress', stall));
      meter._remove(this);
    });
  }

  void progress() => _arm();
  void done() => _timer?.cancel();
}

/// Plain [ClientChannel] behaviour (TLS, keepalive, idle timeout) over
/// [MeteredTransportConnector]: optional byte metering and leaf pinning
/// ([PinnedChannelCredentials]).
class MeteredClientChannel extends ClientChannel {
  MeteredClientChannel(super.host,
      {super.port, super.options, required this.meter, this.dialHost});

  final TransportMeter? meter;

  /// Address actually dialled instead of `host` (TLS and `:authority`
  /// still use `host`); null = `host`. Tests use it as a DNS override.
  final String? dialHost;

  @override
  ClientConnection createConnection() =>
      Http2ClientConnection.fromClientTransportConnector(
          MeteredTransportConnector(host as String, port, options, meter,
              dialHost: dialHost),
          options);
}

/// HTTP/2 receive windows announced by our connections.
///
/// The HTTP/2 default (64 KiB per stream AND per connection) caps a
/// download at 64 KiB per round trip: ~1.3 MB/s at 50 ms RTT. 8 MiB per
/// stream covers ~80 MB/s at 100 ms; the connection window is twice that
/// so a download never starves the event stream. Memory stays bounded:
/// package:http2 stops granting window while the consumer is paused, so a
/// stream buffers at most its window. Needs the vendored http2 with
/// `connectionWindowSize` (client/packages/third_party/http2/PATCH.md).
const receiveWindows = ClientSettings(
  streamWindowSize: 8 * 1024 * 1024,
  connectionWindowSize: 16 * 1024 * 1024,
);

/// grpc's socket connector (no proxy support) whose outgoing byte stream
/// is counted by [meter]. With [PinnedChannelCredentials] the leaf
/// certificate is checked against the pin after the handshake.
class MeteredTransportConnector implements ClientTransportConnector {
  MeteredTransportConnector(this.host, this.port, this.options, this.meter,
      {this.dialHost});

  final String host;

  /// See [MeteredClientChannel.dialHost].
  final String? dialHost;
  final int port;
  final ChannelOptions options;
  final TransportMeter? meter;
  Socket? _socket;

  @override
  Future<ClientTransportConnection> connect() async {
    var socket =
        await Socket.connect(dialHost ?? host, port,
            timeout: options.connectTimeout);
    socket.setOption(SocketOption.tcpNoDelay, true);
    final creds = options.credentials;
    final ctx = creds.securityContext;
    if (creds is PinnedChannelCredentials) {
      socket = await creds.secure(socket, creds.authority ?? host);
    } else if (ctx != null) {
      try {
        socket = await SecureSocket.secure(socket,
            host: creds.authority ?? host,
            context: ctx,
            onBadCertificate: (c) =>
                creds.onBadCertificate?.call(c, authority) ?? false);
      } catch (_) {
        socket.destroy();
        rethrow;
      }
    }
    _socket = socket;
    final m = meter;
    m?.onConnect();
    return ClientTransportConnection.viaStreams(
        socket, m == null ? socket : _CountingSink(socket, m),
        settings: receiveWindows);
  }

  @override
  Future get done => _socket!.done;

  @override
  void shutdown() => _socket?.destroy();

  @override
  String get authority =>
      options.credentials.authority ?? (port == 443 ? host : '$host:$port');
}

class _CountingSink implements StreamSink<List<int>> {
  _CountingSink(this._inner, this._meter);
  final StreamSink<List<int>> _inner;
  final TransportMeter _meter;

  @override
  void add(List<int> data) {
    _inner.add(data);
    _meter.onWritten(data.length);
  }

  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      _inner.addError(error, stackTrace);

  @override
  Future addStream(Stream<List<int>> stream) =>
      _inner.addStream(stream.map((d) {
        _meter.onWritten(d.length);
        return d;
      }));

  @override
  Future close() => _inner.close();

  @override
  Future get done => _inner.done;
}
