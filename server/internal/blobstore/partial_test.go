package blobstore

import (
	"bytes"
	"errors"
	"log/slog"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"
)

func partialEntries(t *testing.T, root, ns string) []string {
	t.Helper()
	es, err := os.ReadDir(filepath.Join(root, partialDirName, ns))
	if errors.Is(err, os.ErrNotExist) {
		return nil
	} else if err != nil {
		t.Fatal(err)
	}
	var out []string
	for _, e := range es {
		out = append(out, e.Name())
	}
	return out
}

func TestPartialSuspendResumeCommit(t *testing.T) {
	s, root := openFS(t)
	u, err := s.CreatePartial(ns, id1, Hint{Size: 30}, []byte("meta-1"))
	if err != nil {
		t.Fatal(err)
	}
	if _, err := s.CreatePartial(ns, id1, Hint{}, []byte("x")); !errors.Is(err, ErrExists) {
		t.Fatalf("duplicate partial: %v", err)
	}
	u.Write([]byte("0123456789abc")) // 13 bytes, keep 10
	if err := u.Suspend(10, []byte("meta-2")); err != nil {
		t.Fatal(err)
	}
	if err := u.Abort(); err != nil { // no-op after Suspend
		t.Fatal(err)
	}
	if err := u.Commit(); !errors.Is(err, ErrClosed) {
		t.Fatalf("commit after suspend: %v", err)
	}
	if err := u.Suspend(0, nil); !errors.Is(err, ErrClosed) {
		t.Fatalf("suspend twice: %v", err)
	}
	// invisible as a blob, visible as a partial, survives a reopen
	if _, err := s.Open(ns, id1, 0); !errors.Is(err, ErrNotFound) {
		t.Fatalf("partial visible: %v", err)
	}
	s, err = OpenFS(root)
	if err != nil {
		t.Fatal(err)
	}
	ps, err := s.Partials()
	if err != nil || len(ps) != 1 || ps[0].NS != ns || ps[0].ID != id1 || ps[0].Size != 10 || string(ps[0].Meta) != "meta-2" {
		t.Fatalf("partials %+v %v", ps, err)
	}
	u, err = s.ResumePartial(ns, id1, Hint{Size: 30})
	if err != nil {
		t.Fatal(err)
	}
	if u.Written() != 10 {
		t.Fatalf("written %d", u.Written())
	}
	u.Write([]byte("ABCDEFGHIJ"))
	if err := u.Suspend(20, nil); err != nil { // nil keeps the meta
		t.Fatal(err)
	}
	p, err := s.StatPartial(ns, id1)
	if err != nil || p.Size != 20 || string(p.Meta) != "meta-2" {
		t.Fatalf("stat %+v %v", p, err)
	}
	u, _ = s.ResumePartial(ns, id1, Hint{})
	u.Write([]byte("klmnopqrst"))
	if err := u.Commit(); err != nil {
		t.Fatal(err)
	}
	if got := read(t, s, ns, id1, 0); string(got) != "0123456789ABCDEFGHIJklmnopqrst" {
		t.Fatalf("content %q", got)
	}
	if es := partialEntries(t, root, ns); len(es) != 0 {
		t.Fatalf("partial left after commit: %v", es)
	}
	if _, err := s.ResumePartial(ns, id1, Hint{}); !errors.Is(err, ErrNotFound) {
		t.Fatalf("resume after commit: %v", err)
	}
	if _, err := s.StatPartial(ns, id1); !errors.Is(err, ErrNotFound) {
		t.Fatalf("stat after commit: %v", err)
	}
}

func TestPartialAbortDeleteAndErrors(t *testing.T) {
	s, root := openFS(t)
	u, _ := s.CreatePartial(ns, id1, Hint{}, []byte("m"))
	u.Write([]byte("abc"))
	if err := u.Suspend(4, nil); err == nil {
		t.Fatal("suspend beyond written")
	}
	u, _ = s.ResumePartial(ns, id1, Hint{})
	if err := u.Abort(); err != nil {
		t.Fatal(err)
	}
	if es := partialEntries(t, root, ns); len(es) != 0 {
		t.Fatalf("abort left %v", es)
	}
	// suspend of a plain temporary upload is refused
	tu, _ := s.create(ns, id2)
	if err := tu.Suspend(0, nil); err == nil {
		t.Fatal("suspend of temp upload")
	}
	tu.Abort()
	// DeletePartial is idempotent; DeleteNamespace removes partials
	u, _ = s.CreatePartial(ns, id1, Hint{}, []byte("m"))
	u.Suspend(0, nil)
	if err := s.DeletePartial(ns, id1); err != nil {
		t.Fatal(err)
	}
	if err := s.DeletePartial(ns, id1); err != nil {
		t.Fatal(err)
	}
	u, _ = s.CreatePartial(ns, id2, Hint{}, []byte("m"))
	u.Suspend(0, nil)
	if err := s.DeleteNamespace(ns); err != nil {
		t.Fatal(err)
	}
	if ps, _ := s.Partials(); len(ps) != 0 {
		t.Fatalf("partials after namespace delete: %v", ps)
	}
	for _, f := range []func() error{
		func() error { _, err := s.CreatePartial("../x", id1, Hint{}, nil); return err },
		func() error { _, err := s.ResumePartial(ns, ".x", Hint{}); return err },
		func() error { _, err := s.StatPartial(ns, "a/b"); return err },
		func() error { return s.DeletePartial("", id1) },
		func() error { return s.deleteNamespacePartials(".x") },
	} {
		if err := f(); !errors.Is(err, ErrInvalidName) {
			t.Fatalf("invalid name: %v", err)
		}
	}
}

func TestPartialStartupCleanup(t *testing.T) {
	s, root := openFS(t)
	u, _ := s.CreatePartial(ns, id1, Hint{}, []byte("keep"))
	u.Write([]byte("data"))
	u.Suspend(4, nil)
	dir := filepath.Join(root, partialDirName, ns)
	// leftovers of crashes: data without meta, meta without data, an
	// interrupted meta write, a stray directory and file
	os.WriteFile(filepath.Join(dir, id2), []byte("x"), 0o600)
	os.WriteFile(filepath.Join(dir, "01890000-0000-7000-8000-000000000003"+metaSuffix), []byte("x"), 0o600)
	os.WriteFile(filepath.Join(dir, id1+metaSuffix+writingSuffix), []byte("x"), 0o600)
	os.Mkdir(filepath.Join(dir, "sub"), 0o700)
	os.WriteFile(filepath.Join(root, partialDirName, "stray"), []byte("x"), 0o600)
	s, err := OpenFS(root)
	if err != nil {
		t.Fatal(err)
	}
	es := partialEntries(t, root, ns)
	if len(es) != 2 || es[0] != id1 || es[1] != id1+metaSuffix {
		t.Fatalf("after cleanup: %v", es)
	}
	if _, err := os.Stat(filepath.Join(root, partialDirName, "stray")); !os.IsNotExist(err) {
		t.Fatal("stray file kept")
	}
	ps, _ := s.Partials()
	if len(ps) != 1 || string(ps[0].Meta) != "keep" || ps[0].Size != 4 {
		t.Fatalf("%+v", ps)
	}
}

func TestPartialCommitNoOverwrite(t *testing.T) {
	s, root := openFS(t)
	put(t, s, ns, id1, []byte("committed"))
	u, _ := s.CreatePartial(ns, id1, Hint{}, []byte("m"))
	u.Write([]byte("other"))
	if err := u.Commit(); !errors.Is(err, ErrExists) {
		t.Fatalf("overwrite: %v", err)
	}
	u.Abort()
	if got := read(t, s, ns, id1, 0); !bytes.Equal(got, []byte("committed")) {
		t.Fatal("overwritten")
	}
	if es := partialEntries(t, root, ns); len(es) != 0 {
		t.Fatalf("left %v", es)
	}
}

func TestTieredPartials(t *testing.T) {
	s, primary, bulk, ff := openTiered(t, true)
	big, small := make([]byte, 200), make([]byte, 50)
	ub, err := s.CreatePartial(ns, id1, Hint{PlaintextSize: 200, Size: 200}, []byte("big"))
	if err != nil {
		t.Fatal(err)
	}
	if ub.Tier() != TierLarge {
		t.Fatalf("tier %s", ub.Tier())
	}
	us, _ := s.CreatePartial(ns, id2, Hint{PlaintextSize: 50, Size: 50}, []byte("small"))
	ub.Write(big[:120])
	us.Write(small[:10])
	// the in-flight partial counts for the free-space guard
	ff.set(bulk, 10+80+100)
	if _, err := s.Create(ns, "01890000-0000-7000-8000-000000000003", Hint{PlaintextSize: 101, Size: 101}); !errors.Is(err, ErrNoSpace) {
		t.Fatalf("guard ignores partial: %v", err)
	}
	ub.Suspend(100, nil)
	us.Suspend(10, nil)
	if es := partialEntries(t, bulk, ns); len(es) != 2 {
		t.Fatalf("large partial not on large tier: %v", es)
	}
	if es := partialEntries(t, primary, ns); len(es) != 2 {
		t.Fatalf("small partial not on primary tier: %v", es)
	}
	ps, err := s.Partials()
	if err != nil || len(ps) != 2 || ps[0].ID != id1 || ps[0].Tier != TierLarge || ps[1].Tier != TierPrimary {
		t.Fatalf("partials %+v %v", ps, err)
	}
	if p, err := s.StatPartial(ns, id1); err != nil || p.Tier != TierLarge || p.Size != 100 {
		t.Fatalf("stat %+v %v", p, err)
	}
	// resuming checks only the rest (100 bytes) against free space
	ff.set(bulk, 10+99)
	if _, err := s.ResumePartial(ns, id1, Hint{PlaintextSize: 200, Size: 200}); !errors.Is(err, ErrNoSpace) {
		t.Fatalf("resume guard: %v", err)
	}
	ff.set(bulk, 10+100)
	ub, err = s.ResumePartial(ns, id1, Hint{PlaintextSize: 200, Size: 200})
	if err != nil {
		t.Fatal(err)
	}
	// a threshold change does not move the partial
	s.SetLimits(Limits{LargeThreshold: 1000, MinFree: 10})
	ub.Write(big[100:])
	if err := ub.Commit(); err != nil {
		t.Fatal(err)
	}
	if !exists(filepath.Join(bulk, ns, id1)) {
		t.Fatal("committed partial not on its tier")
	}
	if _, err := s.ResumePartial(ns, "01890000-0000-7000-8000-000000000003", Hint{}); !errors.Is(err, ErrNotFound) {
		t.Fatalf("unknown partial: %v", err)
	}
	if err := s.DeletePartial(ns, id2); err != nil {
		t.Fatal(err)
	}
	if ps, _ := s.Partials(); len(ps) != 0 {
		t.Fatalf("left %v", ps)
	}
	// a tier without Resumable support
	plain := newTiered([]*tier{{name: TierPrimary, dir: primary, s: &enospcStore{Store: s.primary.s, limit: 1 << 20}}}, ff.fn)
	if _, err := plain.CreatePartial(ns, id2, Hint{}, nil); err == nil {
		t.Fatal("partial on non-resumable tier")
	}
	if ps, err := plain.Partials(); err != nil || len(ps) != 0 {
		t.Fatalf("%v %v", ps, err)
	}
	if _, err := plain.StatPartial(ns, id2); !errors.Is(err, ErrNotFound) {
		t.Fatal(err)
	}
}

// TruncatePartial shrinks a kept partial without an upload, keeps its meta
// and ModTime, and (on a Tiered store) bypasses the free-space guard.
func TestTruncatePartial(t *testing.T) {
	s, primary, _, ff := openTiered(t, true)
	u, err := s.CreatePartial(ns, id1, Hint{PlaintextSize: 50, Size: 50}, []byte("m"))
	if err != nil {
		t.Fatal(err)
	}
	u.Write([]byte("0123456789torn"))
	if err := u.Suspend(14, nil); err != nil {
		t.Fatal(err)
	}
	old := time.Now().Add(-time.Hour).Truncate(time.Second)
	if err := os.Chtimes(filepath.Join(primary, partialDirName, ns, id1), old, old); err != nil {
		t.Fatal(err)
	}
	// no free space at all, MinFree set: ResumePartial is refused...
	s.SetLimits(Limits{LargeThreshold: 100, MinFree: 1 << 30})
	ff.set(primary, 0)
	if _, err := s.ResumePartial(ns, id1, Hint{}); !errors.Is(err, ErrNoSpace) {
		t.Fatalf("resume guard: %v", err)
	}
	// ...but truncating (it only frees space) is not
	if err := s.TruncatePartial(ns, id1, 10); err != nil {
		t.Fatal(err)
	}
	p, err := s.StatPartial(ns, id1)
	if err != nil || p.Size != 10 || string(p.Meta) != "m" || !p.ModTime.Equal(old) {
		t.Fatalf("after truncate %+v %v", p, err)
	}
	if err := s.TruncatePartial(ns, id1, 11); err == nil {
		t.Fatal("truncate beyond size")
	}
	if err := s.TruncatePartial(ns, id2, 0); !errors.Is(err, ErrNotFound) {
		t.Fatalf("missing partial: %v", err)
	}
}

// Once the blob is published, a failure to remove the local partial must
// not fail the commit (the caller would abort a blob that now exists).
func TestPartialCommitCleanupFailureSucceeds(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("a read-only directory does not prevent deleting its files on Windows")
	}
	if os.Geteuid() == 0 {
		t.Skip("root ignores directory permissions")
	}
	s, root := openFS(t)
	var logs bytes.Buffer
	s.SetLogger(slog.New(slog.NewTextHandler(&logs, nil)))
	u, err := s.CreatePartial(ns, id1, Hint{}, []byte("m"))
	if err != nil {
		t.Fatal(err)
	}
	u.Write([]byte("content"))
	dir := filepath.Join(root, partialDirName, ns)
	if err := os.Chmod(dir, 0o500); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = os.Chmod(dir, 0o700) })
	if err := u.Commit(); err != nil {
		t.Fatalf("commit after publish: %v", err)
	}
	if got := read(t, s, ns, id1, 0); !bytes.Equal(got, []byte("content")) {
		t.Fatal("blob not published")
	}
	if !strings.Contains(logs.String(), "committed upload") {
		t.Fatalf("cleanup failure not logged: %q", logs.String())
	}
}
