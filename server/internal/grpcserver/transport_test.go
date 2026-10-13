package grpcserver

import (
	"testing"

	"google.golang.org/grpc/encoding"

	"buffer/server/internal/service"
	"buffer/server/internal/transport"
)

func TestTransportChunkSize(t *testing.T) {
	if transport.MaxChunkSize != service.MaxChunkSize {
		t.Fatalf("transport.MaxChunkSize %d != service.MaxChunkSize %d", transport.MaxChunkSize, service.MaxChunkSize)
	}
}

// TestNoCompressorRegistered: payloads are ciphertext (incompressible). No
// package linked into the server may register gzip (or another compressor),
// which would let clients make the server compress every response.
func TestNoCompressorRegistered(t *testing.T) {
	for _, name := range []string{"gzip", "snappy", "zstd", "deflate"} {
		if encoding.GetCompressor(name) != nil {
			t.Errorf("compressor %q is registered", name)
		}
	}
}
