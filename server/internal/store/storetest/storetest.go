// Package storetest holds the contract tests every store.Store must pass.
package storetest

import (
	"bytes"
	"errors"
	"fmt"
	"reflect"
	"sort"
	"sync"
	"testing"
	"time"

	"buffer/server/internal/store"
)

// Factory returns a fresh, empty store. Cleanup is registered on t.
type Factory func(t *testing.T) store.Store

// Run runs all contract tests.
func Run(t *testing.T, newStore Factory) {
	tests := map[string]func(*testing.T, store.Store){
		"Namespace":           testNamespace,
		"Devices":             testDevices,
		"Epochs":              testEpochs,
		"Envelopes":           testEnvelopes,
		"Clips":               testClips,
		"ClipEviction":        testClipEviction,
		"ClipExpiry":          testClipExpiry,
		"RefreshTokens":       testRefresh,
		"DeleteExpiredTokens": testDeleteExpired,
		"DeleteNamespace":     testDeleteNamespace,
		"Concurrency":         testConcurrency,
		"Files":               testFiles,
		"FileOrderAndPaging":  testFileOrderAndPaging,
		"FileExpiry":          testFileExpiry,
		"FilesDeleteNS":       testFilesDeleteNamespace,
		"FilesConcurrency":    testFilesConcurrency,
		"ClipPinning":         testClipPinning,
		"SensitiveExpiry":     testSensitiveExpiry,
		"SigningKey":          testSigningKey,
		"ListEpochsAndGC":     testListEpochsAndGC,
	}
	names := make([]string, 0, len(tests))
	for n := range tests {
		names = append(names, n)
	}
	sort.Strings(names)
	for _, n := range names {
		t.Run(n, func(t *testing.T) { tests[n](t, newStore(t)) })
	}
}

var t0 = time.Date(2026, 9, 1, 12, 0, 0, 0, time.UTC)

func must(t *testing.T, err error) {
	t.Helper()
	if err != nil {
		t.Fatal(err)
	}
}

func device(ns, id string, at time.Time) store.Device {
	return store.Device{
		Namespace: ns, ID: id, DisplayName: "dev " + id, Platform: 1,
		PublicKey: bytes.Repeat([]byte{1}, 32), Proof: bytes.Repeat([]byte{2}, 32),
		ProofPwv: "pwv", ClientVersion: "1.0", RegisteredAt: at, LastSeenAt: at,
	}
}

func testNamespace(t *testing.T, s store.Store) {
	st, err := s.GetNamespace("a")
	must(t, err)
	if st != (store.NamespaceState{Name: "a"}) {
		t.Fatalf("default state %+v", st)
	}
	want := store.NamespaceState{Name: "a", CurrentEpoch: 3, RotationRequired: true, Pwv: "x"}
	must(t, s.PutNamespace(want))
	st, err = s.GetNamespace("a")
	must(t, err)
	if st != want {
		t.Fatalf("got %+v", st)
	}
	must(t, s.PutDevice(device("b", "d1", t0)))
	names, err := s.ListNamespaces()
	must(t, err)
	sort.Strings(names)
	if fmt.Sprint(names) != "[a b]" {
		t.Fatalf("namespaces %v", names)
	}
}

func testDevices(t *testing.T, s store.Store) {
	if _, err := s.GetDevice("a", "x"); !errors.Is(err, store.ErrNotFound) {
		t.Fatalf("missing device: %v", err)
	}
	d2 := device("a", "d2", t0)
	d1 := device("a", "d1", t0.Add(time.Second))
	d3 := device("a", "d0", t0.Add(time.Second))
	for _, d := range []store.Device{d1, d2, d3, device("other", "d9", t0)} {
		must(t, s.PutDevice(d))
	}
	got, err := s.GetDevice("a", "d1")
	must(t, err)
	if !deviceEqual(got, d1) {
		t.Fatalf("got %+v want %+v", got, d1)
	}
	got.PublicKey[0] = 99 // must not alias stored data
	again, _ := s.GetDevice("a", "d1")
	if again.PublicKey[0] != 1 {
		t.Fatal("returned device aliases stored bytes")
	}
	list, err := s.ListDevices("a")
	must(t, err)
	if len(list) != 3 || list[0].ID != "d2" || list[1].ID != "d0" || list[2].ID != "d1" {
		t.Fatalf("order %v", ids(list))
	}
	d1.DisplayName, d1.Revoked, d1.RevokedAt, d1.KeyEpoch = "renamed", true, t0.Add(time.Hour), 4
	must(t, s.PutDevice(d1))
	got, _ = s.GetDevice("a", "d1")
	if !deviceEqual(got, d1) {
		t.Fatalf("update: %+v", got)
	}
	empty, err := s.ListDevices("none")
	must(t, err)
	if len(empty) != 0 {
		t.Fatal("unknown namespace has devices")
	}
}

func deviceEqual(a, b store.Device) bool {
	return a.Namespace == b.Namespace && a.ID == b.ID && a.DisplayName == b.DisplayName &&
		a.Platform == b.Platform && bytes.Equal(a.PublicKey, b.PublicKey) && bytes.Equal(a.Proof, b.Proof) &&
		a.ProofPwv == b.ProofPwv && a.ClientVersion == b.ClientVersion && a.RegisteredAt.Equal(b.RegisteredAt) &&
		a.LastSeenAt.Equal(b.LastSeenAt) && a.KeyEpoch == b.KeyEpoch && a.Revoked == b.Revoked && a.RevokedAt.Equal(b.RevokedAt)
}

func ids(ds []store.Device) []string {
	out := make([]string, len(ds))
	for i, d := range ds {
		out[i] = d.ID
	}
	return out
}

func env(ns string, epoch uint32, sender, recipient string, at time.Time) store.Envelope {
	return store.Envelope{
		Namespace: ns, Epoch: epoch, Sender: sender, Recipient: recipient,
		HKDFSalt: bytes.Repeat([]byte{3}, 32), Nonce: bytes.Repeat([]byte{4}, 12), Ciphertext: bytes.Repeat([]byte{byte(epoch)}, 48),
		SenderPublicKey: bytes.Repeat([]byte{5}, 32), SenderProof: bytes.Repeat([]byte{6}, 32), CreatedAt: at,
	}
}

func testEpochs(t *testing.T, s store.Store) {
	for _, id := range []string{"c", "r1", "r2"} {
		must(t, s.PutDevice(device("a", id, t0)))
	}
	must(t, s.PutNamespace(store.NamespaceState{Name: "a", RotationRequired: true, Pwv: "p"}))
	if _, err := s.GetEpoch("a", 1); !errors.Is(err, store.ErrNotFound) {
		t.Fatalf("missing epoch: %v", err)
	}
	var ee *store.EpochError
	err := s.CreateEpoch(store.Epoch{Namespace: "a", Epoch: 2, CreatedAt: t0, CreatedBy: "c"}, nil)
	if !errors.Is(err, store.ErrEpochNotNext) || !errors.As(err, &ee) || ee.Current != 0 {
		t.Fatalf("epoch 2 on empty: %v", err)
	}
	if err := s.CreateEpoch(store.Epoch{Namespace: "a", Epoch: 0, CreatedBy: "c"}, nil); !errors.Is(err, store.ErrEpochNotNext) {
		t.Fatalf("epoch 0: %v", err)
	}
	e1 := store.Epoch{Namespace: "a", Epoch: 1, CreatedAt: t0, CreatedBy: "c", Reason: 1}
	must(t, s.CreateEpoch(e1, []store.Envelope{env("a", 1, "c", "r1", t0)}))
	got, err := s.GetEpoch("a", 1)
	must(t, err)
	if got.Epoch != 1 || got.CreatedBy != "c" || got.Reason != 1 || !got.CreatedAt.Equal(t0) || got.Namespace != "a" {
		t.Fatalf("epoch %+v", got)
	}
	st, _ := s.GetNamespace("a")
	if st.CurrentEpoch != 1 || st.RotationRequired || st.Pwv != "p" {
		t.Fatalf("state %+v", st)
	}
	c, _ := s.GetDevice("a", "c")
	r1, _ := s.GetDevice("a", "r1")
	r2, _ := s.GetDevice("a", "r2")
	if c.KeyEpoch != 1 || r1.KeyEpoch != 1 || r2.KeyEpoch != 0 {
		t.Fatalf("key epochs c=%d r1=%d r2=%d", c.KeyEpoch, r1.KeyEpoch, r2.KeyEpoch)
	}
	err = s.CreateEpoch(store.Epoch{Namespace: "a", Epoch: 1, CreatedBy: "r1"}, nil)
	if !errors.Is(err, store.ErrEpochExists) || !errors.As(err, &ee) || ee.Current != 1 {
		t.Fatalf("race loser: %v", err)
	}
	if err := s.CreateEpoch(store.Epoch{Namespace: "a", Epoch: 3, CreatedBy: "c"}, nil); !errors.Is(err, store.ErrEpochNotNext) {
		t.Fatalf("skip: %v", err)
	}
	// A failed CAS stores nothing.
	envs, _ := s.ListEnvelopes("a", "r2", 0)
	if len(envs) != 0 {
		t.Fatal("failed CAS stored envelopes")
	}
	must(t, s.CreateEpoch(store.Epoch{Namespace: "a", Epoch: 2, CreatedAt: t0, CreatedBy: "r1"},
		[]store.Envelope{env("a", 2, "r1", "r2", t0), env("a", 2, "r1", "c", t0)}))
	r1, _ = s.GetDevice("a", "r1")
	r2, _ = s.GetDevice("a", "r2")
	if r1.KeyEpoch != 2 || r2.KeyEpoch != 2 {
		t.Fatal("key epochs after epoch 2")
	}
	// Other namespaces are independent.
	must(t, s.CreateEpoch(store.Epoch{Namespace: "b", Epoch: 1, CreatedBy: "x"}, nil))
}

func testEnvelopes(t *testing.T, s store.Store) {
	must(t, s.PutDevice(device("a", "r", t0)))
	must(t, s.PutEnvelopes("a", []store.Envelope{
		env("a", 1, "s1", "r", t0),
		env("a", 2, "s1", "r", t0),
		env("a", 2, "s2", "r", t0.Add(time.Second)),
		env("a", 2, "s1", "other", t0),
	}))
	r, _ := s.GetDevice("a", "r")
	if r.KeyEpoch != 2 {
		t.Fatalf("key epoch %d", r.KeyEpoch)
	}
	list, err := s.ListEnvelopes("a", "r", 0)
	must(t, err)
	if len(list) != 3 || list[0].Sender != "s2" || list[1].Sender != "s1" || list[1].Epoch != 2 || list[2].Epoch != 1 {
		t.Fatalf("order %+v", list)
	}
	if !bytes.Equal(list[2].Ciphertext, bytes.Repeat([]byte{1}, 48)) || len(list[0].SenderProof) != 32 || !list[0].CreatedAt.Equal(t0.Add(time.Second)) {
		t.Fatalf("content %+v", list[2])
	}
	// Replacement per (epoch, sender, recipient).
	e := env("a", 2, "s1", "r", t0.Add(2*time.Second))
	e.Nonce = bytes.Repeat([]byte{9}, 12)
	must(t, s.PutEnvelopes("a", []store.Envelope{e, env("a", 1, "s1", "r", t0)}))
	list, _ = s.ListEnvelopes("a", "r", 2)
	if len(list) != 2 || list[0].Sender != "s1" || list[0].Nonce[0] != 9 {
		t.Fatalf("after replace %+v", list)
	}
	// Key epoch is never lowered; unknown recipients are fine (no device).
	r, _ = s.GetDevice("a", "r")
	if r.KeyEpoch != 2 {
		t.Fatalf("key epoch lowered to %d", r.KeyEpoch)
	}
	must(t, s.DeleteEnvelopes("a", "r"))
	list, _ = s.ListEnvelopes("a", "r", 0)
	other, _ := s.ListEnvelopes("a", "other", 0)
	if len(list) != 0 || len(other) != 1 {
		t.Fatalf("delete: %d %d", len(list), len(other))
	}
}

func clip(ns, id string, at time.Time, chunks ...[]byte) store.Clip {
	var size uint64
	for _, c := range chunks {
		size += uint64(len(c))
	}
	return store.Clip{
		ClipMeta: store.ClipMeta{
			Namespace: ns, ID: id, Epoch: 1, SenderID: "s", Kind: 1, Mime: "text/plain; charset=utf-8",
			PlaintextSize: size - 16*uint64(len(chunks)), ChunkSize: 1 << 20, ChunkCount: uint32(len(chunks)),
			NoncePrefix: []byte{1, 2, 3, 4, 5, 6, 7, 8}, CreatedAtSeconds: -5, CreatedAtNanos: 999999999,
			ReceivedAt: at, CiphertextSize: size,
		},
		Chunks: chunks,
	}
}

func chunk(n int, b byte) []byte { return bytes.Repeat([]byte{b}, n) }

func testClips(t *testing.T, s store.Store) {
	if _, err := s.LatestClip("a"); !errors.Is(err, store.ErrNotFound) {
		t.Fatalf("latest on empty: %v", err)
	}
	if _, err := s.GetClip("a", "x"); !errors.Is(err, store.ErrNotFound) {
		t.Fatalf("get missing: %v", err)
	}
	if ok, err := s.HasClip("a", "x"); ok || err != nil {
		t.Fatalf("has missing: %v %v", ok, err)
	}
	c1 := clip("a", "c1", t0, chunk(20, 1))
	c2 := clip("a", "c2", t0.Add(time.Second), chunk(30, 2), chunk(17, 3))
	for _, c := range []store.Clip{c1, c2, clip("b", "c9", t0.Add(time.Hour), chunk(17, 9))} {
		if _, err := s.PutClip(c, 10); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := s.PutClip(c1, 10); !errors.Is(err, store.ErrExists) {
		t.Fatalf("duplicate: %v", err)
	}
	if ok, err := s.HasClip("a", "c2"); !ok || err != nil {
		t.Fatalf("has: %v %v", ok, err)
	}
	if ok, _ := s.HasClip("b", "c2"); ok {
		t.Fatal("has: other namespace")
	}
	got, err := s.GetClip("a", "c2")
	must(t, err)
	if len(got.Chunks) != 2 || !bytes.Equal(got.Chunks[1], chunk(17, 3)) || got.CreatedAtSeconds != -5 ||
		got.CreatedAtNanos != 999999999 || !got.ReceivedAt.Equal(c2.ReceivedAt) || got.CiphertextSize != 47 ||
		!bytes.Equal(got.NoncePrefix, c2.NoncePrefix) || got.Mime != c2.Mime || got.SenderID != "s" {
		t.Fatalf("clip %+v", got.ClipMeta)
	}
	meta, err := s.GetClipMeta("a", "c2")
	must(t, err)
	if !reflect.DeepEqual(meta, got.ClipMeta) {
		t.Fatalf("GetClipMeta %+v != %+v", meta, got.ClipMeta)
	}
	if _, err := s.GetClipMeta("b", "c2"); !errors.Is(err, store.ErrNotFound) {
		t.Fatalf("GetClipMeta other namespace: %v", err)
	}
	if _, err := s.GetClipMeta("z", "c2"); !errors.Is(err, store.ErrNotFound) {
		t.Fatalf("GetClipMeta unknown namespace: %v", err)
	}
	latest, err := s.LatestClip("a")
	must(t, err)
	if latest.ID != "c2" || len(latest.Chunks) != 2 {
		t.Fatalf("latest %s", latest.ID)
	}
	list, err := s.ListClips("a", 0)
	must(t, err)
	if len(list) != 2 || list[0].ID != "c2" || list[1].ID != "c1" {
		t.Fatalf("list %+v", list)
	}
	list, _ = s.ListClips("a", 1)
	if len(list) != 1 || list[0].ID != "c2" {
		t.Fatalf("limit %+v", list)
	}
	if err := s.DeleteClip("a", "c2"); err != nil {
		t.Fatal(err)
	}
	if err := s.DeleteClip("a", "c2"); !errors.Is(err, store.ErrNotFound) {
		t.Fatalf("double delete: %v", err)
	}
	latest, _ = s.LatestClip("a")
	if latest.ID != "c1" {
		t.Fatalf("latest after delete %s", latest.ID)
	}
	// Same received_at: insertion order decides.
	must2(t, s, clip("a", "c3", t0, chunk(16, 1)))
	list, _ = s.ListClips("a", 0)
	if len(list) != 2 || list[0].ID != "c3" {
		t.Fatalf("tie order %+v", list)
	}
}

func must2(t *testing.T, s store.Store, c store.Clip) {
	t.Helper()
	if _, err := s.PutClip(c, 100); err != nil {
		t.Fatal(err)
	}
}

func testClipEviction(t *testing.T, s store.Store) {
	for i := 0; i < 3; i++ {
		ev, err := s.PutClip(clip("a", fmt.Sprintf("c%d", i), t0.Add(time.Duration(i)*time.Second), chunk(16, 0)), 3)
		must(t, err)
		if len(ev) != 0 {
			t.Fatalf("early eviction %v", ev)
		}
	}
	ev, err := s.PutClip(clip("a", "c3", t0.Add(10*time.Second), chunk(16, 0)), 2)
	must(t, err)
	if fmt.Sprint(ev) != "[c0 c1]" {
		t.Fatalf("evicted %v", ev)
	}
	list, _ := s.ListClips("a", 0)
	if len(list) != 2 || list[0].ID != "c3" || list[1].ID != "c2" {
		t.Fatalf("after eviction %+v", list)
	}
	if _, err := s.GetClip("a", "c0"); !errors.Is(err, store.ErrNotFound) {
		t.Fatal("evicted clip still readable")
	}
}

func testClipExpiry(t *testing.T, s store.Store) {
	for i := 0; i < 4; i++ {
		must2(t, s, clip("a", fmt.Sprintf("c%d", i), t0.Add(time.Duration(i)*time.Hour), chunk(16, 0)))
	}
	gone, err := s.ExpireClips("a", t0.Add(2*time.Hour))
	must(t, err)
	sort.Strings(gone)
	if fmt.Sprint(gone) != "[c0 c1]" {
		t.Fatalf("expired %v", gone)
	}
	list, _ := s.ListClips("a", 0)
	if len(list) != 2 {
		t.Fatalf("left %d", len(list))
	}
	gone, _ = s.ExpireClips("empty", t0)
	if len(gone) != 0 {
		t.Fatal("empty ns expired something")
	}
}

func testRefresh(t *testing.T, s store.Store) {
	if _, err := s.GetFamily("f"); !errors.Is(err, store.ErrNotFound) {
		t.Fatalf("missing family: %v", err)
	}
	if _, err := s.UseRefreshToken("h"); !errors.Is(err, store.ErrNotFound) {
		t.Fatalf("missing token: %v", err)
	}
	if err := s.RevokeFamily("nope"); !errors.Is(err, store.ErrNotFound) {
		t.Fatalf("revoke missing: %v", err)
	}
	for _, f := range []store.Family{
		{ID: "f1", Namespace: "a", DeviceID: "d", CreatedAt: t0},
		{ID: "f2", Namespace: "a", DeviceID: "d", CreatedAt: t0},
		{ID: "f3", Namespace: "a", DeviceID: "d", CreatedAt: t0},
		{ID: "f4", Namespace: "a", DeviceID: "other", CreatedAt: t0},
		{ID: "f5", Namespace: "b", DeviceID: "d", CreatedAt: t0},
	} {
		must(t, s.CreateFamily(f))
	}
	if err := s.CreateFamily(store.Family{ID: "f1"}); !errors.Is(err, store.ErrExists) {
		t.Fatalf("dup family: %v", err)
	}
	tok := store.RefreshToken{Hash: "h1", FamilyID: "f1", Namespace: "a", DeviceID: "d", Pwv: "p", CreatedAt: t0, ExpiresAt: t0.Add(time.Hour)}
	must(t, s.PutRefreshToken(tok))
	got, err := s.UseRefreshToken("h1")
	must(t, err)
	if got.Used || got.FamilyID != "f1" || got.Pwv != "p" || !got.ExpiresAt.Equal(tok.ExpiresAt) || got.DeviceID != "d" || got.Namespace != "a" {
		t.Fatalf("first use %+v", got)
	}
	got, err = s.UseRefreshToken("h1")
	must(t, err)
	if !got.Used {
		t.Fatal("second use not detected")
	}
	must(t, s.RevokeFamily("f2"))
	f2, _ := s.GetFamily("f2")
	if !f2.Revoked || f2.DeviceID != "d" || !f2.CreatedAt.Equal(t0) {
		t.Fatalf("f2 %+v", f2)
	}
	revoked, err := s.RevokeDeviceFamilies("a", "d", "f3")
	must(t, err)
	if fmt.Sprint(revoked) != "[f1]" {
		t.Fatalf("revoked %v", revoked)
	}
	for id, want := range map[string]bool{"f1": true, "f3": false, "f4": false, "f5": false} {
		f, _ := s.GetFamily(id)
		if f.Revoked != want {
			t.Fatalf("%s revoked=%v", id, f.Revoked)
		}
	}
}

func testDeleteExpired(t *testing.T, s store.Store) {
	must(t, s.CreateFamily(store.Family{ID: "f1", Namespace: "a", DeviceID: "d"}))
	must(t, s.CreateFamily(store.Family{ID: "f2", Namespace: "a", DeviceID: "d"}))
	must(t, s.PutRefreshToken(store.RefreshToken{Hash: "old", FamilyID: "f1", ExpiresAt: t0}))
	must(t, s.PutRefreshToken(store.RefreshToken{Hash: "old2", FamilyID: "f2", ExpiresAt: t0}))
	must(t, s.PutRefreshToken(store.RefreshToken{Hash: "new", FamilyID: "f2", ExpiresAt: t0.Add(time.Hour)}))
	must(t, s.DeleteExpiredTokens(t0.Add(time.Minute)))
	if _, err := s.UseRefreshToken("old"); !errors.Is(err, store.ErrNotFound) {
		t.Fatal("expired token kept")
	}
	if _, err := s.UseRefreshToken("new"); err != nil {
		t.Fatal("valid token removed")
	}
	if _, err := s.GetFamily("f1"); !errors.Is(err, store.ErrNotFound) {
		t.Fatal("empty family kept")
	}
	if _, err := s.GetFamily("f2"); err != nil {
		t.Fatal("family with live token removed")
	}
}

func testDeleteNamespace(t *testing.T, s store.Store) {
	for _, ns := range []string{"a", "b"} {
		must(t, s.PutNamespace(store.NamespaceState{Name: ns, CurrentEpoch: 0}))
		must(t, s.PutDevice(device(ns, "d", t0)))
		must(t, s.CreateEpoch(store.Epoch{Namespace: ns, Epoch: 1, CreatedBy: "d"}, []store.Envelope{env(ns, 1, "d", "d", t0)}))
		must2(t, s, clip(ns, "c", t0, chunk(16, 1)))
		must(t, s.CreateFamily(store.Family{ID: "f" + ns, Namespace: ns, DeviceID: "d"}))
		must(t, s.PutRefreshToken(store.RefreshToken{Hash: "h" + ns, FamilyID: "f" + ns, Namespace: ns, ExpiresAt: t0.Add(time.Hour)}))
	}
	must(t, s.DeleteNamespace("a"))
	if st, _ := s.GetNamespace("a"); st.CurrentEpoch != 0 {
		t.Fatal("state kept")
	}
	if l, _ := s.ListDevices("a"); len(l) != 0 {
		t.Fatal("devices kept")
	}
	if _, err := s.GetEpoch("a", 1); !errors.Is(err, store.ErrNotFound) {
		t.Fatal("epoch kept")
	}
	if l, _ := s.ListEnvelopes("a", "d", 0); len(l) != 0 {
		t.Fatal("envelopes kept")
	}
	if l, _ := s.ListClips("a", 0); len(l) != 0 {
		t.Fatal("clips kept")
	}
	if _, err := s.GetFamily("fa"); !errors.Is(err, store.ErrNotFound) {
		t.Fatal("family kept")
	}
	if _, err := s.UseRefreshToken("ha"); !errors.Is(err, store.ErrNotFound) {
		t.Fatal("token kept")
	}
	names, _ := s.ListNamespaces()
	if fmt.Sprint(names) != "[b]" {
		t.Fatalf("namespaces %v", names)
	}
	if l, _ := s.ListDevices("b"); len(l) != 1 {
		t.Fatal("other namespace affected")
	}
}

func testConcurrency(t *testing.T, s store.Store) {
	var wg sync.WaitGroup
	errs := make(chan error, 64)
	for i := 0; i < 8; i++ {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			for j := 0; j < 10; j++ {
				id := fmt.Sprintf("c%d-%d", i, j)
				if _, err := s.PutClip(clip("a", id, t0.Add(time.Duration(i*10+j)), chunk(16, 0)), 5); err != nil {
					errs <- err
				}
				if _, err := s.ListClips("a", 0); err != nil {
					errs <- err
				}
			}
		}(i)
	}
	// Racing CreateEpoch: exactly one winner.
	wins := make(chan struct{}, 8)
	for i := 0; i < 8; i++ {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			if err := s.CreateEpoch(store.Epoch{Namespace: "a", Epoch: 1, CreatedBy: fmt.Sprint(i)}, nil); err == nil {
				wins <- struct{}{}
			}
		}(i)
	}
	wg.Wait()
	close(errs)
	for err := range errs {
		t.Fatal(err)
	}
	if len(wins) != 1 {
		t.Fatalf("%d CreateEpoch winners", len(wins))
	}
	list, _ := s.ListClips("a", 0)
	if len(list) != 5 {
		t.Fatalf("history size %d", len(list))
	}
}
