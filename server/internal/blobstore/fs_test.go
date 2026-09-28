package blobstore

import (
	"bytes"
	"errors"
	"io"
	"os"
	"path/filepath"
	"runtime"
	"sort"
	"sync"
	"testing"
)

const (
	ns  = "family"
	id1 = "01890000-0000-7000-8000-000000000001"
	id2 = "01890000-0000-7000-8000-000000000002"
)

func openFS(t *testing.T) (*FS, string) {
	t.Helper()
	root := filepath.Join(t.TempDir(), "files")
	s, err := OpenFS(root)
	if err != nil {
		t.Fatal(err)
	}
	return s, root
}

func put(t *testing.T, s Store, ns, id string, data []byte) {
	t.Helper()
	u, err := s.Create(ns, id, Hint{})
	if err != nil {
		t.Fatal(err)
	}
	// write in uneven pieces to exercise streaming
	for p := data; len(p) > 0; {
		n := min(len(p), 7)
		if _, err := u.Write(p[:n]); err != nil {
			t.Fatal(err)
		}
		p = p[n:]
	}
	if u.Written() != int64(len(data)) {
		t.Fatalf("written %d", u.Written())
	}
	if err := u.Commit(); err != nil {
		t.Fatal(err)
	}
}

func read(t *testing.T, s Store, ns, id string, off int64) []byte {
	t.Helper()
	r, err := s.Open(ns, id, off)
	if err != nil {
		t.Fatal(err)
	}
	defer r.Close()
	b, err := io.ReadAll(r)
	if err != nil {
		t.Fatal(err)
	}
	return b
}

func tmpEntries(t *testing.T, root string) []string {
	t.Helper()
	es, err := os.ReadDir(filepath.Join(root, tmpDirName))
	if err != nil {
		t.Fatal(err)
	}
	var out []string
	for _, e := range es {
		out = append(out, e.Name())
	}
	return out
}

func TestPutOpenRange(t *testing.T) {
	s, root := openFS(t)
	data := []byte("0123456789abcdefghij")
	put(t, s, ns, id1, data)
	if got := read(t, s, ns, id1, 0); !bytes.Equal(got, data) {
		t.Fatalf("got %q", got)
	}
	if got := read(t, s, ns, id1, 10); !bytes.Equal(got, data[10:]) {
		t.Fatalf("range got %q", got)
	}
	if got := read(t, s, ns, id1, int64(len(data))); len(got) != 0 {
		t.Fatalf("at end got %q", got)
	}
	// layout: <root>/<ns>/<id>, mode 0600
	fi, err := os.Stat(filepath.Join(root, ns, id1))
	if err != nil {
		t.Fatal(err)
	}
	if (runtime.GOOS != "windows" && fi.Mode().Perm() != 0o600) || fi.Size() != int64(len(data)) {
		t.Fatalf("file mode %v size %d", fi.Mode(), fi.Size())
	}
	if n := tmpEntries(t, root); len(n) != 0 {
		t.Fatalf("temp left: %v", n)
	}
	if u, err := s.Usage(ns); err != nil || u != int64(len(data)) {
		t.Fatalf("usage %d %v", u, err)
	}
}

func TestOpenErrors(t *testing.T) {
	s, _ := openFS(t)
	if _, err := s.Open(ns, id1, 0); !errors.Is(err, ErrNotFound) {
		t.Fatalf("missing: %v", err)
	}
	put(t, s, ns, id1, []byte("abc"))
	if _, err := s.Open(ns, id1, 4); err == nil {
		t.Fatal("offset beyond end accepted")
	}
	if _, err := s.Open(ns, id1, -1); err == nil {
		t.Fatal("negative offset accepted")
	}
}

func TestInvalidNames(t *testing.T) {
	s, _ := openFS(t)
	for _, bad := range [][2]string{{"", id1}, {"../x", id1}, {".tmp", id1}, {ns, ""}, {ns, "../../etc"}, {ns, "a/b"}, {ns, ".."}} {
		if _, err := s.Create(bad[0], bad[1], Hint{}); err == nil {
			t.Errorf("Create(%q,%q) accepted", bad[0], bad[1])
		}
		if _, err := s.Open(bad[0], bad[1], 0); err == nil {
			t.Errorf("Open(%q,%q) accepted", bad[0], bad[1])
		}
		if err := s.Delete(bad[0], bad[1]); err == nil {
			t.Errorf("Delete(%q,%q) accepted", bad[0], bad[1])
		}
	}
}

func TestUncommittedInvisibleAndAbort(t *testing.T) {
	s, root := openFS(t)
	u, err := s.Create(ns, id1, Hint{})
	if err != nil {
		t.Fatal(err)
	}
	u.Write([]byte("partial"))
	if _, err := s.Open(ns, id1, 0); !errors.Is(err, ErrNotFound) {
		t.Fatalf("uncommitted visible: %v", err)
	}
	if ids, _ := s.List(ns); len(ids) != 0 {
		t.Fatalf("listed %v", ids)
	}
	if len(tmpEntries(t, root)) != 1 {
		t.Fatal("expected one temp file")
	}
	if err := u.Abort(); err != nil {
		t.Fatal(err)
	}
	if err := u.Abort(); err != nil {
		t.Fatalf("second abort: %v", err)
	}
	if err := u.Commit(); err == nil {
		t.Fatal("commit after abort succeeded")
	}
	if n := tmpEntries(t, root); len(n) != 0 {
		t.Fatalf("temp left: %v", n)
	}
	if _, err := u.Write([]byte("x")); err == nil {
		t.Fatal("write after abort succeeded")
	}
}

func TestCommitNoOverwrite(t *testing.T) {
	s, root := openFS(t)
	put(t, s, ns, id1, []byte("first"))
	u, err := s.Create(ns, id1, Hint{})
	if err != nil {
		t.Fatal(err)
	}
	u.Write([]byte("second"))
	if err := u.Commit(); !errors.Is(err, ErrExists) {
		t.Fatalf("commit over existing: %v", err)
	}
	if got := read(t, s, ns, id1, 0); string(got) != "first" {
		t.Fatalf("overwritten: %q", got)
	}
	u.Abort()
	if n := tmpEntries(t, root); len(n) != 0 {
		t.Fatalf("temp left: %v", n)
	}
}

func TestEmptyBlob(t *testing.T) {
	s, _ := openFS(t)
	put(t, s, ns, id1, nil)
	if got := read(t, s, ns, id1, 0); len(got) != 0 {
		t.Fatalf("got %q", got)
	}
}

func TestDeleteListNamespaces(t *testing.T) {
	s, _ := openFS(t)
	put(t, s, ns, id1, []byte("a"))
	put(t, s, ns, id2, []byte("bb"))
	put(t, s, "work", id1, []byte("ccc"))
	ids, err := s.List(ns)
	if err != nil || len(ids) != 2 || ids[0] != id1 || ids[1] != id2 {
		t.Fatalf("list %v %v", ids, err)
	}
	nss, err := s.Namespaces()
	sort.Strings(nss)
	if err != nil || len(nss) != 2 || nss[0] != ns || nss[1] != "work" {
		t.Fatalf("namespaces %v %v", nss, err)
	}
	if err := s.Delete(ns, id1); err != nil {
		t.Fatal(err)
	}
	if err := s.Delete(ns, id1); err != nil {
		t.Fatalf("delete is not idempotent: %v", err)
	}
	if _, err := s.Open(ns, id1, 0); !errors.Is(err, ErrNotFound) {
		t.Fatal("deleted blob still readable")
	}
	if got := read(t, s, "work", id1, 0); string(got) != "ccc" {
		t.Fatal("other namespace affected")
	}
	if err := s.DeleteNamespace(ns); err != nil {
		t.Fatal(err)
	}
	if ids, _ := s.List(ns); len(ids) != 0 {
		t.Fatalf("after DeleteNamespace: %v", ids)
	}
	if err := s.DeleteNamespace("nothing"); err != nil {
		t.Fatal(err)
	}
	if ids, err := s.List("nothing"); err != nil || len(ids) != 0 {
		t.Fatalf("unknown ns list %v %v", ids, err)
	}
	if u, err := s.Usage("work"); err != nil || u != 3 {
		t.Fatalf("usage %d %v", u, err)
	}
}

func TestOpenReaderSurvivesDelete(t *testing.T) {
	s, _ := openFS(t)
	put(t, s, ns, id1, []byte("stream me"))
	r, err := s.Open(ns, id1, 0)
	if err != nil {
		t.Fatal(err)
	}
	defer r.Close()
	if err := s.Delete(ns, id1); err != nil {
		t.Fatal(err)
	}
	b, err := io.ReadAll(r)
	if err != nil || string(b) != "stream me" {
		t.Fatalf("read after delete %q %v", b, err)
	}
}

func TestOrphanedTempRemovedOnOpen(t *testing.T) {
	root := filepath.Join(t.TempDir(), "files")
	s, err := OpenFS(root)
	if err != nil {
		t.Fatal(err)
	}
	u, _ := s.Create(ns, id1, Hint{})
	u.Write([]byte("crash in the middle"))
	crash(t, u)
	put(t, s, ns, id2, []byte("kept"))
	// "crash": reopen without Abort/Commit
	s2, err := OpenFS(root)
	if err != nil {
		t.Fatal(err)
	}
	if n := tmpEntries(t, root); len(n) != 0 {
		t.Fatalf("orphaned temp not removed: %v", n)
	}
	if got := read(t, s2, ns, id2, 0); string(got) != "kept" {
		t.Fatal("committed blob lost on reopen")
	}
	if ids, _ := s2.Namespaces(); len(ids) != 1 {
		t.Fatalf("temp dir listed as namespace: %v", ids)
	}
}

// crash closes u's local file without removing it, as the OS does for a
// crashed process (Windows cannot delete a file this process holds open).
func crash(t *testing.T, u Upload) {
	t.Helper()
	switch v := u.(type) {
	case *fileUpload:
		v.mu.Lock()
		defer v.mu.Unlock()
		if v.f != nil {
			_ = v.f.Close()
			v.f = nil
		}
	case *tieredUpload:
		crash(t, v.Upload)
	default:
		t.Fatalf("crash: unexpected upload %T", u)
	}
}

func TestPermissions(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("Unix permission bits: Windows reports 0666/0777 (ACLs protect the data dir)")
	}
	s, root := openFS(t)
	put(t, s, ns, id1, []byte("x"))
	for _, d := range []string{root, filepath.Join(root, tmpDirName), filepath.Join(root, ns)} {
		fi, err := os.Stat(d)
		if err != nil {
			t.Fatal(err)
		}
		if fi.Mode().Perm() != 0o700 {
			t.Errorf("%s mode %v", d, fi.Mode().Perm())
		}
	}
}

func TestConcurrentUploads(t *testing.T) {
	s, _ := openFS(t)
	var wg sync.WaitGroup
	ids := []string{
		"01890000-0000-7000-8000-000000000011", "01890000-0000-7000-8000-000000000012",
		"01890000-0000-7000-8000-000000000013", "01890000-0000-7000-8000-000000000014",
	}
	for i, id := range ids {
		wg.Add(1)
		go func() {
			defer wg.Done()
			u, err := s.Create(ns, id, Hint{})
			if err != nil {
				t.Error(err)
				return
			}
			u.Write(bytes.Repeat([]byte{byte(i)}, 1000))
			if err := u.Commit(); err != nil {
				t.Error(err)
			}
		}()
	}
	// the same id raced twice: exactly one commit wins
	var wins, lost int
	var mu sync.Mutex
	for range 2 {
		wg.Add(1)
		go func() {
			defer wg.Done()
			u, err := s.Create(ns, id1, Hint{})
			if err != nil {
				t.Error(err)
				return
			}
			u.Write([]byte("race"))
			err = u.Commit()
			mu.Lock()
			defer mu.Unlock()
			switch {
			case err == nil:
				wins++
			case errors.Is(err, ErrExists):
				lost++
				u.Abort()
			default:
				t.Error(err)
			}
		}()
	}
	wg.Wait()
	if wins != 1 || lost != 1 {
		t.Fatalf("wins %d lost %d", wins, lost)
	}
	if got, _ := s.List(ns); len(got) != 5 {
		t.Fatalf("list %v", got)
	}
}
