import 'dart:async';

import 'package:grpc/grpc.dart';
import 'package:grpc/grpc_connection_interface.dart' show ClientConnection;

import 'transport_meter.dart';

/// A [ClientChannel] whose HTTP/2 connection can be thrown away and
/// recreated with [reset].
///
/// Why: when a mobile app is backgrounded, Android/iOS may kill its sockets
/// without a FIN/RST. grpc-dart keeps the "ready" connection and puts every
/// new call (including the Subscribe retry and token refresh) on the dead
/// socket, where it hangs until TCP gives up. After returning to the
/// foreground the client resets the channel, so the next call dials anew.
///
/// All generated clients hold this object, so they transparently switch to
/// the new connection.
class ResettableChannel extends ClientChannel {
  ResettableChannel._(this._factory, ClientChannel first, this.meter)
      : _inner = first,
        super(first.host, port: first.port, options: first.options);

  factory ResettableChannel(ClientChannel Function() factory,
          {TransportMeter? meter}) =>
      ResettableChannel._(factory, factory(), meter);

  /// Bytes written by the connections of this channel (upload pacing).
  final TransportMeter? meter;

  final ClientChannel Function() _factory;
  ClientChannel _inner;
  bool _closed = false;

  /// Number of [reset]s performed (diagnostics / tests).
  int generation = 0;

  ClientChannel get inner => _inner;

  /// Routes new calls through a fresh connection. The old one is shut down
  /// gracefully in the background: calls still running on it (a long
  /// Upload/Download) continue if its socket is alive; on a dead socket they
  /// are ended by keepalive or the files engine's idle checks. Callers abort
  /// their own long-lived streams (Subscribe) before resetting.
  Future<void> reset() async {
    if (_closed) return;
    final old = _inner;
    _inner = _factory();
    generation++;
    unawaited(old.shutdown().then((_) {}, onError: (Object _) {}));
  }

  @override
  ClientCall<Q, R> createCall<Q, R>(
          ClientMethod<Q, R> method, Stream<Q> requests, CallOptions options) =>
      _inner.createCall(method, requests, options);

  @override
  Stream<ConnectionState> get onConnectionStateChanged =>
      _inner.onConnectionStateChanged;

  @override
  ClientConnection createConnection() =>
      throw UnsupportedError('ResettableChannel delegates to its inner channel');

  @override
  Future<void> shutdown() async {
    _closed = true;
    await _inner.shutdown();
  }

  @override
  Future<void> terminate() async {
    _closed = true;
    await _inner.terminate();
  }
}
