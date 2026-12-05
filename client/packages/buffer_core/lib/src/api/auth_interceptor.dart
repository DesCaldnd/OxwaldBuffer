import 'dart:async';

import 'package:grpc/grpc.dart';

/// Supplies a valid access token (refreshing if needed).
typedef AccessTokenProvider = Future<String> Function();

/// Adds `authorization: Bearer <token>` to every call (unary + streaming).
class AuthInterceptor extends ClientInterceptor {
  AuthInterceptor(this._token, {this.namespace});

  final AccessTokenProvider _token;
  final String? namespace;

  CallOptions _withAuth(CallOptions options) => options.mergedWith(
        CallOptions(providers: [
          (metadata, uri) async {
            metadata['authorization'] = 'Bearer ${await _token()}';
            final scope = namespace;
            if (scope != null) metadata['x-buffer-namespace'] = scope;
          }
        ]),
      );

  @override
  ResponseFuture<R> interceptUnary<Q, R>(ClientMethod<Q, R> method, Q request,
          CallOptions options, ClientUnaryInvoker<Q, R> invoker) =>
      invoker(method, request, _withAuth(options));

  @override
  ResponseStream<R> interceptStreaming<Q, R>(
          ClientMethod<Q, R> method,
          Stream<Q> requests,
          CallOptions options,
          ClientStreamingInvoker<Q, R> invoker) =>
      invoker(method, requests, _withAuth(options));
}
