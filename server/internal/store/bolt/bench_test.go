package bolt

// Store-level benchmarks (CPU and allocations of the bbolt layer; fsync is
// disabled with NoSync so the numbers do not depend on the disk):
//
//	cd server && go test ./internal/store/bolt -run '^$' -bench . -benchmem

import (
	"fmt"
	"path/filepath"
	"testing"
	"time"

	"buffer/server/internal/store"
)

func benchStore(b *testing.B) *Store {
	b.Helper()
	s, err := Open(filepath.Join(b.TempDir(), "buffer.db"))
	if err != nil {
		b.Fatal(err)
	}
	s.db.NoSync = true
	b.Cleanup(func() { _ = s.Close() })
	return s
}

func benchClip(i int, at time.Time) store.Clip {
	return store.Clip{ClipMeta: store.ClipMeta{
		Namespace: "ns", ID: fmt.Sprintf("clip-%08d", i), Epoch: 1, SenderID: "0190a0a0-0000-7000-8000-000000000001",
		Kind: 1, Mime: "text/plain; charset=utf-8", PlaintextSize: 1024, ChunkSize: 1 << 20, ChunkCount: 1,
		NoncePrefix: make([]byte, 16), CreatedAtSeconds: at.Unix(), ReceivedAt: at.Add(time.Duration(i)), CiphertextSize: 1040,
		Signature: make([]byte, 64),
	}, Chunks: [][]byte{make([]byte, 1040)}}
}

func benchPutClip(b *testing.B, history int) {
	s := benchStore(b)
	at := time.Now()
	for i := range history {
		if _, err := s.PutClip(benchClip(i, at), history); err != nil {
			b.Fatal(err)
		}
	}
	b.ReportAllocs()
	b.ResetTimer()
	for i := range b.N {
		if _, err := s.PutClip(benchClip(history+i, at), history); err != nil {
			b.Fatal(err)
		}
	}
}

// BenchmarkPutClip: PutClip into a full history (evicting one clip).
func BenchmarkPutClip50(b *testing.B)   { benchPutClip(b, 50) }
func BenchmarkPutClip1000(b *testing.B) { benchPutClip(b, 1000) }

func benchFilled(b *testing.B, n int) *Store {
	s := benchStore(b)
	at := time.Now()
	for i := range n {
		if _, err := s.PutClip(benchClip(i, at), n); err != nil {
			b.Fatal(err)
		}
	}
	return s
}

func BenchmarkListClips50(b *testing.B) {
	s := benchFilled(b, 50)
	b.ReportAllocs()
	b.ResetTimer()
	for range b.N {
		if ms, err := s.ListClips("ns", 0); err != nil || len(ms) != 50 {
			b.Fatal(err)
		}
	}
}

func BenchmarkGetClip(b *testing.B) {
	s := benchFilled(b, 50)
	b.ReportAllocs()
	b.ResetTimer()
	for range b.N {
		if _, err := s.GetClip("ns", "clip-00000049"); err != nil {
			b.Fatal(err)
		}
	}
}

func BenchmarkGetDevice(b *testing.B) {
	s := benchStore(b)
	if err := s.PutDevice(store.Device{Namespace: "ns", ID: "d", DisplayName: "Phone", PublicKey: make([]byte, 32), Proof: make([]byte, 32)}); err != nil {
		b.Fatal(err)
	}
	b.ReportAllocs()
	b.ResetTimer()
	for range b.N {
		if _, err := s.GetDevice("ns", "d"); err != nil {
			b.Fatal(err)
		}
	}
}
