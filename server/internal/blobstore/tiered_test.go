package blobstore

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"syscall"
	"testing"
	"time"
)

// fakeFree reports a configurable amount of free space per directory.
type fakeFree struct {
	mu   sync.Mutex
	free map[string]uint64
	err  error
}

func (f *fakeFree) fn(dir string) (uint64, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.err != nil {
		return 0, f.err
	}
	v, ok := f.free[dir]
	if !ok {
		return 1 << 50, nil
	}
	return v, nil
}

func (f *fakeFree) set(dir string, v uint64) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.free[dir] = v
}

func openTiered(t *testing.T, large bool) (*Tiered, string, string, *fakeFree) {
	t.Helper()
	base := t.TempDir()
	primary := filepath.Join(base, "files")
	var bulk string
	if large {
		bulk = filepath.Join(base, "bulk")
		if err := os.Mkdir(bulk, 0o755); err != nil {
			t.Fatal(err)
		}
	}
	ff := &fakeFree{free: map[string]uint64{}}
	s, err := OpenTiered(TieredOptions{PrimaryDir: primary, LargeDir: bulk, FreeSpace: ff.fn})
	if err != nil {
		t.Fatal(err)
	}
	s.SetLimits(Limits{LargeThreshold: 100, MinFree: 10})
	return s, primary, bulk, ff
}

func putSized(t *testing.T, s Store, ns, id string, data []byte) Upload {
	t.Helper()
	u, err := s.Create(ns, id, Hint{PlaintextSize: uint64(len(data)), Size: uint64(len(data))})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := u.Write(data); err != nil {
		t.Fatal(err)
	}
	if err := u.Commit(); err != nil {
		t.Fatal(err)
	}
	return u
}

func exists(p string) bool { _, err := os.Stat(p); return err == nil }

func TestTieredPlacement(t *testing.T) {
	s, primary, bulk, _ := openTiered(t, true)
	small := make([]byte, 100) // == threshold: primary
	big := make([]byte, 101)   // > threshold: large
	if u := putSized(t, s, ns, id1, small); u.Tier() != TierPrimary {
		t.Fatalf("small tier %q", u.Tier())
	}
	if u := putSized(t, s, ns, id2, big); u.Tier() != TierLarge {
		t.Fatalf("big tier %q", u.Tier())
	}
	if !exists(filepath.Join(primary, ns, id1)) || !exists(filepath.Join(bulk, ns, id2)) {
		t.Fatal("blobs not in their tier directories")
	}
	if exists(filepath.Join(primary, ns, id2)) || exists(filepath.Join(bulk, ns, id1)) {
		t.Fatal("blob in the wrong tier")
	}
	if got := read(t, s, ns, id2, 1); len(got) != 100 {
		t.Fatalf("read large %d", len(got))
	}
	if got := read(t, s, ns, id1, 0); len(got) != 100 {
		t.Fatalf("read small %d", len(got))
	}
	if ids, _ := s.List(ns); len(ids) != 2 || ids[0] != id1 || ids[1] != id2 {
		t.Fatalf("list %v", ids)
	}
	if nss, _ := s.Namespaces(); len(nss) != 1 || nss[0] != ns {
		t.Fatalf("namespaces %v", nss)
	}
	if n, _ := s.Usage(ns); n != 201 {
		t.Fatalf("usage %d", n)
	}
	// Threshold changes apply live.
	s.SetLimits(Limits{LargeThreshold: 1000, MinFree: 10})
	id3 := "01890000-0000-7000-8000-000000000003"
	if u := putSized(t, s, ns, id3, big); u.Tier() != TierPrimary {
		t.Fatalf("after threshold change tier %q", u.Tier())
	}
	if err := s.Delete(ns, id2); err != nil || exists(filepath.Join(bulk, ns, id2)) {
		t.Fatalf("delete large %v", err)
	}
	if _, err := s.Open(ns, id2, 0); !errors.Is(err, ErrNotFound) {
		t.Fatalf("open deleted %v", err)
	}
	if err := s.DeleteNamespace(ns); err != nil {
		t.Fatal(err)
	}
	if ids, _ := s.List(ns); len(ids) != 0 {
		t.Fatalf("list after DeleteNamespace %v", ids)
	}
}

func TestTieredTempOnSameFilesystem(t *testing.T) {
	s, primary, bulk, _ := openTiered(t, true)
	u, err := s.Create(ns, id1, Hint{PlaintextSize: 1000, Size: 1000})
	if err != nil {
		t.Fatal(err)
	}
	defer u.Abort()
	if n := tmpEntries(t, bulk); len(n) != 1 {
		t.Fatalf("large temp not under the large tier: %v", n)
	}
	if n := tmpEntries(t, primary); len(n) != 0 {
		t.Fatalf("large temp under the primary tier: %v", n)
	}
}

func TestTieredSingleTier(t *testing.T) {
	s, primary, _, _ := openTiered(t, false)
	if u := putSized(t, s, ns, id1, make([]byte, 5000)); u.Tier() != TierPrimary {
		t.Fatalf("tier %q", u.Tier())
	}
	if !exists(filepath.Join(primary, ns, id1)) {
		t.Fatal("not in primary")
	}
}

func TestTieredExistingBlobsKeepWorking(t *testing.T) {
	// A blob committed by the previous single-tier layout (<data>/files).
	base := t.TempDir()
	old, err := OpenFS(filepath.Join(base, "files"))
	if err != nil {
		t.Fatal(err)
	}
	put(t, old, ns, id1, []byte("legacy"))
	bulk := filepath.Join(base, "bulk")
	os.Mkdir(bulk, 0o700)
	s, err := OpenTiered(TieredOptions{PrimaryDir: filepath.Join(base, "files"), LargeDir: bulk})
	if err != nil {
		t.Fatal(err)
	}
	if got := read(t, s, ns, id1, 0); string(got) != "legacy" {
		t.Fatalf("%q", got)
	}
	// The same id cannot be committed again in another tier.
	s.SetLimits(Limits{LargeThreshold: 0})
	u, err := s.Create(ns, id1, Hint{PlaintextSize: 10, Size: 3})
	if err != nil {
		t.Fatal(err)
	}
	u.Write([]byte("dup"))
	if err := u.Commit(); !errors.Is(err, ErrExists) {
		t.Fatalf("commit duplicate across tiers: %v", err)
	}
	u.Abort()
	if n := tmpEntries(t, bulk); len(n) != 0 {
		t.Fatalf("temp left: %v", n)
	}
}

func TestTieredLargeDirMustExist(t *testing.T) {
	base := t.TempDir()
	_, err := OpenTiered(TieredOptions{PrimaryDir: filepath.Join(base, "files"), LargeDir: filepath.Join(base, "missing")})
	if err == nil {
		t.Fatal("missing large dir accepted")
	}
	f := filepath.Join(base, "file")
	os.WriteFile(f, nil, 0o600)
	if _, err := OpenTiered(TieredOptions{PrimaryDir: filepath.Join(base, "files"), LargeDir: f}); err == nil {
		t.Fatal("large dir that is a file accepted")
	}
}

func TestTieredStartupCleanupBothTiers(t *testing.T) {
	s, primary, bulk, _ := openTiered(t, true)
	u1, _ := s.Create(ns, id1, Hint{PlaintextSize: 1, Size: 1})
	u2, _ := s.Create(ns, id2, Hint{PlaintextSize: 1000, Size: 1000})
	u1.Write([]byte("x"))
	u2.Write([]byte("y"))
	crash(t, u1)
	crash(t, u2)
	if len(tmpEntries(t, primary)) != 1 || len(tmpEntries(t, bulk)) != 1 {
		t.Fatal("setup")
	}
	if _, err := OpenTiered(TieredOptions{PrimaryDir: primary, LargeDir: bulk}); err != nil {
		t.Fatal(err)
	}
	if len(tmpEntries(t, primary)) != 0 || len(tmpEntries(t, bulk)) != 0 {
		t.Fatal("orphaned temps not removed on both tiers")
	}
}

func TestTieredFreeSpaceGuard(t *testing.T) {
	s, primary, bulk, ff := openTiered(t, true)
	// MinFree 10; large tier has 1010 free: a 1000-byte file fits exactly.
	ff.set(bulk, 1010)
	u, err := s.Create(ns, id1, Hint{PlaintextSize: 1000, Size: 1000})
	if err != nil {
		t.Fatalf("fits exactly: %v", err)
	}
	// The in-flight reservation counts: a second upload does not fit.
	if _, err := s.Create(ns, id2, Hint{PlaintextSize: 500, Size: 500}); !errors.Is(err, ErrNoSpace) {
		t.Fatalf("reservation ignored: %v", err)
	}
	// Other tiers are independent.
	ff.set(primary, 20)
	if u2, err := s.Create(ns, id2, Hint{PlaintextSize: 10, Size: 10}); err != nil {
		t.Fatalf("primary: %v", err)
	} else {
		u2.Abort()
	}
	if _, err := s.Create(ns, id2, Hint{PlaintextSize: 11, Size: 11}); !errors.Is(err, ErrNoSpace) {
		t.Fatalf("primary full: %v", err)
	}
	// Written bytes already consumed disk space; the reservation shrinks.
	u.Write(make([]byte, 600))
	ff.set(bulk, 1010-600)
	if _, err := s.Create(ns, id2, Hint{PlaintextSize: 101, Size: 1}); !errors.Is(err, ErrNoSpace) {
		t.Fatalf("remaining reservation ignored: %v", err)
	}
	u.Abort() // releases the reservation
	u3, err := s.Create(ns, id2, Hint{PlaintextSize: 101, Size: 400})
	if err != nil {
		t.Fatalf("after abort: %v", err)
	}
	if err := u3.Commit(); err != nil {
		t.Fatal(err)
	}
	// min_free applies live.
	s.SetLimits(Limits{LargeThreshold: 100, MinFree: 0})
	ff.set(primary, 20)
	if u4, err := s.Create(ns, "01890000-0000-7000-8000-000000000009", Hint{PlaintextSize: 20, Size: 20}); err != nil {
		t.Fatalf("min_free 0: %v", err)
	} else {
		u4.Abort()
	}
	// A statfs failure is not ENOSPC: it is reported as an error.
	ff.mu.Lock()
	ff.err = fmt.Errorf("boom")
	ff.mu.Unlock()
	if _, err := s.Create(ns, id1, Hint{Size: 1}); err == nil || errors.Is(err, ErrNoSpace) {
		t.Fatalf("statfs error: %v", err)
	}
}

// enospcStore wraps a Store whose uploads fail with ENOSPC after limit bytes.
type enospcStore struct {
	Store
	limit    int64
	onCommit bool
}

type enospcUpload struct {
	Upload
	s *enospcStore
}

func (e *enospcStore) Create(ns, id string, h Hint) (Upload, error) {
	u, err := e.Store.Create(ns, id, h)
	if err != nil {
		return nil, err
	}
	return &enospcUpload{Upload: u, s: e}, nil
}

func (u *enospcUpload) Write(p []byte) (int, error) {
	if u.Written()+int64(len(p)) > u.s.limit {
		return 0, &os.PathError{Op: "write", Path: "x", Err: syscall.ENOSPC}
	}
	return u.Upload.Write(p)
}

func (u *enospcUpload) Commit() error {
	if u.s.onCommit {
		return fmt.Errorf("fsync: %w", syscall.ENOSPC)
	}
	return u.Upload.Commit()
}

func TestTieredENOSPC(t *testing.T) {
	root := filepath.Join(t.TempDir(), "files")
	inner, err := OpenFS(root)
	if err != nil {
		t.Fatal(err)
	}
	es := &enospcStore{Store: inner, limit: 5}
	s := newTiered([]*tier{{name: TierPrimary, dir: root, s: es}}, func(string) (uint64, error) { return 1 << 40, nil })
	u, err := s.Create(ns, id1, Hint{Size: 10})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := u.Write(make([]byte, 10)); !errors.Is(err, ErrNoSpace) {
		t.Fatalf("write ENOSPC: %v", err)
	}
	if err := u.Abort(); err != nil {
		t.Fatal(err)
	}
	if n := tmpEntries(t, root); len(n) != 0 {
		t.Fatalf("temp left after ENOSPC: %v", n)
	}
	es.limit, es.onCommit = 100, true
	u, _ = s.Create(ns, id1, Hint{Size: 10})
	u.Write(make([]byte, 10))
	if err := u.Commit(); !errors.Is(err, ErrNoSpace) {
		t.Fatalf("commit ENOSPC: %v", err)
	}
	u.Abort()
	if n := tmpEntries(t, root); len(n) != 0 {
		t.Fatalf("temp left after commit ENOSPC: %v", n)
	}
}

func TestStatfsFree(t *testing.T) {
	n, err := StatfsFree(t.TempDir())
	if err != nil || n == 0 {
		t.Fatalf("free %d %v", n, err)
	}
	if _, err := StatfsFree(filepath.Join(t.TempDir(), "missing")); err == nil {
		t.Fatal("missing dir")
	}
}

// Local commits and deletes must not depend on the S3 tier (review: an S3
// outage failed every primary-tier commit and stalled the janitor).
func TestTieredLocalOpsDuringS3Outage(t *testing.T) {
	f := newFakeS3(t)
	s3 := openS3(t, f.opts(t))
	ff := &fakeFree{free: map[string]uint64{}}
	tr, err := OpenTiered(TieredOptions{PrimaryDir: filepath.Join(t.TempDir(), "files"), S3: s3, S3AppliesTo: S3AppliesToLarge, FreeSpace: ff.fn})
	if err != nil {
		t.Fatal(err)
	}
	tr.SetLimits(Limits{LargeThreshold: 100})
	f.srv.Close() // S3 unreachable from now on
	start := time.Now()
	u := putSized(t, tr, ns, id1, make([]byte, 50))
	if u.Tier() != TierPrimary {
		t.Fatalf("tier %s", u.Tier())
	}
	if err := tr.DeleteOnTier(TierPrimary, ns, id1); err != nil {
		t.Fatal(err)
	}
	if d := time.Since(start); d > 3*time.Second {
		t.Fatalf("local operations waited on S3 for %v", d)
	}
	if _, err := tr.primary.s.Open(ns, id1, 0); err == nil {
		t.Fatal("blob not deleted")
	}
}

func TestTieredRejectsSharedRoots(t *testing.T) {
	base := t.TempDir()
	primary, bulk := filepath.Join(base, "files"), filepath.Join(base, "bulk")
	if err := os.MkdirAll(bulk, 0o700); err != nil {
		t.Fatal(err)
	}
	if _, err := OpenTiered(TieredOptions{PrimaryDir: primary, LargeDir: primary + "/"}); err == nil {
		t.Fatal("large == primary accepted")
	}
	link := filepath.Join(base, "link")
	if err := os.Symlink(bulk, link); err != nil {
		if runtime.GOOS == "windows" {
			t.Skipf("directory symlinks need a privilege on Windows: %v", err)
		}
		t.Fatal(err)
	}
	if !SameDir(bulk, link) || SameDir(bulk, primary) {
		t.Fatal("SameDir")
	}
	f := newFakeS3(t)
	o := f.opts(t)
	o.StagingDir = bulk
	s3 := openS3(t, o)
	if _, err := OpenTiered(TieredOptions{PrimaryDir: primary, LargeDir: link, S3: s3, S3AppliesTo: S3AppliesToAll}); err == nil ||
		!strings.Contains(err.Error(), "share") {
		t.Fatalf("staging == large accepted: %v", err)
	}
}
