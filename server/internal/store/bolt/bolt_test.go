package bolt

import (
	"path/filepath"
	"testing"
	"time"

	"buffer/server/internal/store"
	"buffer/server/internal/store/storetest"
)

func TestContract(t *testing.T) {
	storetest.Run(t, func(t *testing.T) store.Store {
		s, err := Open(filepath.Join(t.TempDir(), "buffer.db"))
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { s.Close() })
		return s
	})
}

func TestPersistence(t *testing.T) {
	p := filepath.Join(t.TempDir(), "buffer.db")
	s, err := Open(p)
	if err != nil {
		t.Fatal(err)
	}
	at := time.Date(2026, 1, 2, 3, 4, 5, 6, time.UTC)
	s.PutDevice(store.Device{Namespace: "a", ID: "d", RegisteredAt: at, PublicKey: []byte{1}})
	s.PutClip(store.Clip{ClipMeta: store.ClipMeta{Namespace: "a", ID: "c", ReceivedAt: at}, Chunks: [][]byte{{1, 2}}}, 5)
	if err := s.Close(); err != nil {
		t.Fatal(err)
	}
	s, err = Open(p)
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	d, err := s.GetDevice("a", "d")
	if err != nil || !d.RegisteredAt.Equal(at) {
		t.Fatalf("device %+v %v", d, err)
	}
	c, err := s.LatestClip("a")
	if err != nil || len(c.Chunks) != 1 || c.Chunks[0][1] != 2 {
		t.Fatalf("clip %+v %v", c, err)
	}
}

func TestOpenError(t *testing.T) {
	if _, err := Open(filepath.Join(t.TempDir(), "missing", "x.db")); err == nil {
		t.Fatal("expected error")
	}
}
