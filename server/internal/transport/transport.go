// Package transport holds the gRPC server transport settings of the Buffer
// server (flow-control windows, message limits, keepalive). They live apart
// from grpcserver so that the service tests and benchmarks run over exactly
// the production transport.
package transport

import (
	"time"

	"google.golang.org/grpc"
	"google.golang.org/grpc/keepalive"
)

// Transport limits.
const (
	// MaxChunkSize mirrors service.MaxChunkSize (checked by a grpcserver
	// test): the largest clip/file chunk plaintext.
	MaxChunkSize = 1 << 20
	// MaxRecvMsgSize: the largest client message is a 1 MiB (+16 B tag)
	// chunk plus protobuf framing.
	MaxRecvMsgSize       = MaxChunkSize + 64<<10
	MaxConcurrentStreams = 128
	MaxConnectionIdle    = 15 * time.Minute
)

// ServerOptions are the transport options of the Buffer gRPC server
// (credentials and interceptors are added by the caller).
//
// No compressor is registered or enabled: clip and file payloads are
// ciphertext (incompressible), so gzip would only burn CPU. A request
// compressed by a client is rejected (UNIMPLEMENTED) and responses are never
// compressed (grpcserver TestNoCompressorRegistered).
func ServerOptions() []grpc.ServerOption {
	return []grpc.ServerOption{
		grpc.MaxRecvMsgSize(MaxRecvMsgSize),
		// Clients use a handful of streams per connection (Subscribe, a few
		// transfers); the default is unlimited.
		grpc.MaxConcurrentStreams(MaxConcurrentStreams),
		// Fixed receive windows instead of BDP estimation (which grpc-go
		// disables once these are set): its estimate ramps slowly and
		// varies run to run (tool/bench: Go uploads 20-33 MB/s, Dart ones
		// down to 3.8 MB/s at 60 ms RTT). 8 MiB per stream / 16 MiB per
		// connection cover ~130 MB/s at 60 ms RTT; the upload handler writes
		// every chunk to disk at once, so little of it is ever buffered.
		grpc.InitialWindowSize(8 << 20),
		grpc.InitialConnWindowSize(16 << 20),
		grpc.KeepaliveEnforcementPolicy(keepalive.EnforcementPolicy{MinTime: 10 * time.Second, PermitWithoutStream: true}),
		// MaxConnectionIdle only counts time without any open stream, so
		// long-lived Subscribe connections are not affected.
		grpc.KeepaliveParams(keepalive.ServerParameters{Time: 60 * time.Second, Timeout: 20 * time.Second, MaxConnectionIdle: MaxConnectionIdle}),
	}
}
