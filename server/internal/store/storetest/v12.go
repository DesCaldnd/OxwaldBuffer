package storetest

import (
	"bytes"
	"errors"
	"fmt"
	"testing"
	"time"

	"buffer/server/internal/store"
)

// Contract v1.2 store tests: pinning, sensitive expiry, signatures, signing
// keys, epoch listing, envelope GC, min_live_epoch persistence.

func clipIDs(ms []store.ClipMeta) string {
	out := make([]string, len(ms))
	for i, m := range ms {
		out[i] = m.ID
	}
	return fmt.Sprint(out)
}

func testClipPinning(t *testing.T, s store.Store) {
	if _, err := s.SetClipPinned("a", "x", true, t0, "d"); !errors.Is(err, store.ErrNotFound) {
		t.Fatalf("pin in unknown namespace: %v", err)
	}
	for i := range 3 {
		must2(t, s, clip("a", fmt.Sprintf("c%d", i), t0.Add(time.Duration(i)*time.Second), chunk(16, 0)))
	}
	if _, err := s.SetClipPinned("a", "x", true, t0, "d"); !errors.Is(err, store.ErrNotFound) {
		t.Fatalf("pin unknown clip: %v", err)
	}
	at := t0.Add(time.Minute)
	m, err := s.SetClipPinned("a", "c0", true, at, "dev")
	must(t, err)
	if !m.Pinned || !m.PinnedAt.Equal(at) || m.PinnedBy != "dev" || m.ID != "c0" {
		t.Fatalf("pinned meta %+v", m)
	}
	got, err := s.GetClip("a", "c0")
	must(t, err)
	if !got.Pinned || !got.PinnedAt.Equal(at) || got.PinnedBy != "dev" || len(got.Chunks) != 1 {
		t.Fatalf("stored pin %+v", got.ClipMeta)
	}
	// History 2 unpinned: pushing c3 evicts c1 (the oldest unpinned), not c0.
	ev, err := s.PutClip(clip("a", "c3", t0.Add(3*time.Second), chunk(16, 0)), 2)
	must(t, err)
	if fmt.Sprint(ev) != "[c1]" {
		t.Fatalf("evicted %v", ev)
	}
	list, _ := s.ListClips("a", 0)
	if clipIDs(list) != "[c3 c2 c0]" || !list[2].Pinned {
		t.Fatalf("list %s", clipIDs(list))
	}
	// Pinned clips are exempt from the TTL.
	gone, err := s.ExpireClips("a", t0.Add(time.Hour))
	must(t, err)
	if fmt.Sprint(gone) != "[c2 c3]" && fmt.Sprint(gone) != "[c3 c2]" {
		t.Fatalf("expired %v", gone)
	}
	list, _ = s.ListClips("a", 0)
	if clipIDs(list) != "[c0]" {
		t.Fatalf("after expiry %s", clipIDs(list))
	}
	// Unpin clears the pin fields; EvictClips then applies the history rule.
	for i := 4; i < 6; i++ {
		must2(t, s, clip("a", fmt.Sprintf("c%d", i), t0.Add(time.Duration(i)*time.Second), chunk(16, 0)))
	}
	m, err = s.SetClipPinned("a", "c0", false, at, "dev")
	must(t, err)
	if m.Pinned || !m.PinnedAt.IsZero() || m.PinnedBy != "" {
		t.Fatalf("unpinned meta %+v", m)
	}
	ev, err = s.EvictClips("a", 2)
	must(t, err)
	if fmt.Sprint(ev) != "[c0]" {
		t.Fatalf("evict after unpin %v", ev)
	}
	ev, err = s.EvictClips("a", 0)
	must(t, err)
	if len(ev) != 0 {
		t.Fatalf("history 0 evicted %v", ev)
	}
	if ev, err := s.EvictClips("empty", 1); err != nil || len(ev) != 0 {
		t.Fatalf("empty ns: %v %v", ev, err)
	}
}

func testSensitiveExpiry(t *testing.T, s store.Store) {
	c := clip("a", "s1", t0, chunk(16, 0))
	c.SensitiveTTLSeconds = 10
	c.Signature = bytes.Repeat([]byte{7}, 64)
	must2(t, s, c)
	c2 := clip("a", "s2", t0, chunk(16, 0))
	c2.SensitiveTTLSeconds = 60
	must2(t, s, c2)
	must2(t, s, clip("a", "n1", t0, chunk(16, 0)))
	_, err := s.SetClipPinned("a", "s1", true, t0, "d")
	must(t, err)
	got, err := s.GetClip("a", "s1")
	must(t, err)
	if got.SensitiveTTLSeconds != 10 || !bytes.Equal(got.Signature, c.Signature) {
		t.Fatalf("stored %+v", got.ClipMeta)
	}
	if !got.SensitiveExpiry().Equal(t0.Add(10*time.Second)) || !(store.ClipMeta{}).SensitiveExpiry().IsZero() {
		t.Fatal("SensitiveExpiry")
	}
	got.Signature[0] = 0 // returned copies must not alias the store
	if again, _ := s.GetClip("a", "s1"); again.Signature[0] != 7 {
		t.Fatal("signature aliased")
	}
	gone, err := s.ExpireSensitiveClips("a", t0.Add(9*time.Second))
	must(t, err)
	if len(gone) != 0 {
		t.Fatalf("early %v", gone)
	}
	// Exactly at the expiry, even when pinned.
	gone, err = s.ExpireSensitiveClips("a", t0.Add(10*time.Second))
	must(t, err)
	if fmt.Sprint(gone) != "[s1]" {
		t.Fatalf("expired %v", gone)
	}
	gone, _ = s.ExpireSensitiveClips("a", t0.Add(time.Hour))
	if fmt.Sprint(gone) != "[s2]" {
		t.Fatalf("expired %v", gone)
	}
	list, _ := s.ListClips("a", 0)
	if clipIDs(list) != "[n1]" {
		t.Fatalf("left %s", clipIDs(list))
	}
	if gone, err := s.ExpireSensitiveClips("empty", t0); err != nil || len(gone) != 0 {
		t.Fatalf("empty: %v %v", gone, err)
	}
}

func testSigningKey(t *testing.T, s store.Store) {
	d := device("a", "d1", t0)
	d.SigningPublicKey, d.SigningKeyProof = bytes.Repeat([]byte{3}, 32), bytes.Repeat([]byte{4}, 32)
	must(t, s.PutDevice(d))
	got, err := s.GetDevice("a", "d1")
	must(t, err)
	if !bytes.Equal(got.SigningPublicKey, d.SigningPublicKey) || !bytes.Equal(got.SigningKeyProof, d.SigningKeyProof) {
		t.Fatalf("signing key %+v", got)
	}
	list, _ := s.ListDevices("a")
	if len(list) != 1 || !bytes.Equal(list[0].SigningPublicKey, d.SigningPublicKey) {
		t.Fatal("list signing key")
	}
}

func testListEpochsAndGC(t *testing.T, s store.Store) {
	if es, err := s.ListEpochs("a"); err != nil || len(es) != 0 {
		t.Fatalf("empty: %v %v", es, err)
	}
	must(t, s.PutDevice(device("a", "d1", t0)))
	must(t, s.PutDevice(device("a", "d2", t0)))
	for e := uint32(1); e <= 12; e++ { // > 9 checks numeric (not lexical) order
		must(t, s.CreateEpoch(store.Epoch{Namespace: "a", Epoch: e, CreatedAt: t0, CreatedBy: "d1", Reason: 5},
			[]store.Envelope{env("a", e, "d1", "d2", t0), env("a", e, "d2", "d1", t0)}))
	}
	es, err := s.ListEpochs("a")
	must(t, err)
	if len(es) != 12 {
		t.Fatalf("epochs %d", len(es))
	}
	for i, e := range es {
		if e.Epoch != uint32(i+1) || e.Reason != 5 {
			t.Fatalf("epoch %d: %+v", i, e)
		}
	}
	n, err := s.DeleteEnvelopesBelow("a", 11)
	must(t, err)
	if n != 20 {
		t.Fatalf("deleted %d", n)
	}
	for _, r := range []string{"d1", "d2"} {
		left, _ := s.ListEnvelopes("a", r, 0)
		if len(left) != 2 || left[0].Epoch != 12 || left[1].Epoch != 11 {
			t.Fatalf("%s left %+v", r, left)
		}
	}
	if n, err := s.DeleteEnvelopesBelow("a", 11); err != nil || n != 0 {
		t.Fatalf("again %d %v", n, err)
	}
	if n, err := s.DeleteEnvelopesBelow("empty", 5); err != nil || n != 0 {
		t.Fatalf("empty %d %v", n, err)
	}
	// MinLiveEpoch is persisted with the state and kept by CreateEpoch.
	st, _ := s.GetNamespace("a")
	st.MinLiveEpoch = 11
	must(t, s.PutNamespace(st))
	must(t, s.CreateEpoch(store.Epoch{Namespace: "a", Epoch: 13, CreatedAt: t0, CreatedBy: "d1"}, nil))
	st, _ = s.GetNamespace("a")
	if st.MinLiveEpoch != 11 || st.CurrentEpoch != 13 {
		t.Fatalf("state %+v", st)
	}
}
