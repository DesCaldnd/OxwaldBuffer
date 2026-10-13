package bolt

import (
	"path/filepath"
	"testing"
	"time"

	bbolt "go.etcd.io/bbolt"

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

// lastTxID is the id of the last committed write transaction.
func lastTxID(t *testing.T, s *Store) int {
	t.Helper()
	var id int
	if err := s.db.View(func(tx *bbolt.Tx) error { id = tx.ID(); return nil }); err != nil {
		t.Fatal(err)
	}
	return id
}

// TestSweepWithoutWorkIsReadOnly: the janitor's expiry calls open no write
// transaction (no fsync) when there is nothing to delete, and still delete
// when there is.
func TestSweepWithoutWorkIsReadOnly(t *testing.T) {
	s, err := Open(filepath.Join(t.TempDir(), "buffer.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	now := time.Date(2026, 1, 2, 3, 4, 5, 0, time.UTC)
	for _, c := range []store.Clip{
		{ClipMeta: store.ClipMeta{Namespace: "a", ID: "c", ReceivedAt: now}, Chunks: [][]byte{{1}}},
		{ClipMeta: store.ClipMeta{Namespace: "a", ID: "s", ReceivedAt: now.Add(time.Second), SensitiveTTLSeconds: 60}, Chunks: [][]byte{{1}}},
	} {
		if _, err := s.PutClip(c, 10); err != nil {
			t.Fatal(err)
		}
	}
	// Pinned: only the sensitive expiry deletes it.
	if _, err := s.SetClipPinned("a", "s", true, now, "d"); err != nil {
		t.Fatal(err)
	}
	if err := s.PutFile(store.FileMeta{Namespace: "a", ID: "f", ReceivedAt: now}); err != nil {
		t.Fatal(err)
	}
	env := store.Envelope{Namespace: "a", Epoch: 1, Sender: "d", Recipient: "d"}
	if err := s.CreateEpoch(store.Epoch{Namespace: "a", Epoch: 1, CreatedBy: "d"}, []store.Envelope{env}); err != nil {
		t.Fatal(err)
	}
	if err := s.PutRefreshToken(store.RefreshToken{Hash: "h", FamilyID: "fam", Namespace: "a", ExpiresAt: now.Add(time.Hour)}); err != nil {
		t.Fatal(err)
	}
	sweep := func(at time.Time, envBelow uint32) (clips, sensitive []string, files []store.FileMeta, envs int) {
		t.Helper()
		var err error
		if clips, err = s.ExpireClips("a", at.Add(-time.Hour)); err != nil {
			t.Fatal(err)
		}
		if sensitive, err = s.ExpireSensitiveClips("a", at); err != nil {
			t.Fatal(err)
		}
		if files, err = s.ExpireFiles("a", at.Add(-time.Hour)); err != nil {
			t.Fatal(err)
		}
		if envs, err = s.DeleteEnvelopesBelow("a", envBelow); err != nil {
			t.Fatal(err)
		}
		if err := s.DeleteExpiredTokens(at); err != nil {
			t.Fatal(err)
		}
		return
	}
	before := lastTxID(t, s)
	c, sc, f, e := sweep(now, 1)
	if c != nil || sc != nil || f != nil || e != 0 {
		t.Fatalf("deleted %v %v %v %d", c, sc, f, e)
	}
	if got := lastTxID(t, s); got != before {
		t.Fatalf("an empty sweep committed %d write transactions", got-before)
	}
	c, sc, f, e = sweep(now.Add(2*time.Hour), 2)
	if len(c) != 1 || c[0] != "c" || len(sc) != 1 || sc[0] != "s" || len(f) != 1 || f[0].ID != "f" || e != 1 {
		t.Fatalf("deleted %v %v %v %d", c, sc, f, e)
	}
	if _, err := s.UseRefreshToken("h"); err != store.ErrNotFound {
		t.Fatalf("expired token kept: %v", err)
	}
	if ms, _ := s.ListClips("a", 0); len(ms) != 0 {
		t.Fatalf("clips left: %v", ms)
	}
}

func TestOpenError(t *testing.T) {
	if _, err := Open(filepath.Join(t.TempDir(), "missing", "x.db")); err == nil {
		t.Fatal("expected error")
	}
}
