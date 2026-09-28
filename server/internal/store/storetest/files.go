package storetest

import (
	"bytes"
	"errors"
	"fmt"
	"reflect"
	"sync"
	"testing"
	"time"

	"buffer/server/internal/store"
)

func fileMeta(ns, id string, at time.Time, size uint64) store.FileMeta {
	return store.FileMeta{
		Namespace: ns, ID: id, Epoch: 3, SenderID: "dev", PlaintextSize: size, ChunkSize: 1 << 20,
		ChunkCount: 1, NoncePrefix: bytes.Repeat([]byte{7}, 8), CreatedAtSeconds: 1_700_000_000,
		CreatedAtNanos: 123_456_789, MetaNonce: bytes.Repeat([]byte{9}, 12), EncryptedMeta: bytes.Repeat([]byte{5}, 40),
		ReceivedAt: at, CiphertextSize: size + 16,
	}
}

func fileIDs(fs []store.FileMeta) []string {
	out := make([]string, len(fs))
	for i, f := range fs {
		out[i] = f.ID
	}
	return out
}

func fileEqual(a, b store.FileMeta) bool {
	if !a.ReceivedAt.Equal(b.ReceivedAt) {
		return false
	}
	a.ReceivedAt, b.ReceivedAt = time.Time{}, time.Time{}
	return reflect.DeepEqual(a, b)
}

func testFiles(t *testing.T, s store.Store) {
	f := fileMeta("a", "f1", t0, 100)
	must(t, s.PutFile(f))
	if err := s.PutFile(f); !errors.Is(err, store.ErrExists) {
		t.Fatalf("duplicate: %v", err)
	}
	got, err := s.GetFile("a", "f1")
	if err != nil || !fileEqual(got, f) {
		t.Fatalf("get %+v %v", got, err)
	}
	// returned copies are independent
	got.NoncePrefix[0], got.EncryptedMeta[0], got.MetaNonce[0] = 0, 0, 0
	if again, _ := s.GetFile("a", "f1"); !fileEqual(again, f) {
		t.Fatal("store shares slices with callers")
	}
	if _, err := s.GetFile("b", "f1"); !errors.Is(err, store.ErrNotFound) {
		t.Fatalf("other namespace: %v", err)
	}
	if _, err := s.GetFile("a", "nope"); !errors.Is(err, store.ErrNotFound) {
		t.Fatalf("unknown: %v", err)
	}
	names, _ := s.ListNamespaces()
	if fmt.Sprint(names) != "[a]" {
		t.Fatalf("namespaces with only files: %v", names)
	}
	del, err := s.DeleteFile("a", "f1")
	if err != nil || !fileEqual(del, f) {
		t.Fatalf("delete %+v %v", del, err)
	}
	if _, err := s.DeleteFile("a", "f1"); !errors.Is(err, store.ErrNotFound) {
		t.Fatalf("second delete: %v", err)
	}
	if _, err := s.GetFile("a", "f1"); !errors.Is(err, store.ErrNotFound) {
		t.Fatal("deleted file still there")
	}
	if l, _ := s.ListFiles("a", store.FilePos{}, time.Time{}, 0); len(l) != 0 {
		t.Fatalf("list after delete %v", fileIDs(l))
	}
}

func testFileOrderAndPaging(t *testing.T, s store.Store) {
	// received order: f1 < f2 = f3 (same instant, tie-break id desc) < f4
	must(t, s.PutFile(fileMeta("a", "f1", t0, 1)))
	must(t, s.PutFile(fileMeta("a", "f3", t0.Add(time.Second), 3)))
	must(t, s.PutFile(fileMeta("a", "f2", t0.Add(time.Second), 2)))
	must(t, s.PutFile(fileMeta("a", "f4", t0.Add(2*time.Second), 4)))
	must(t, s.PutFile(fileMeta("b", "g1", t0.Add(3*time.Second), 50)))
	all, err := s.ListFiles("a", store.FilePos{}, time.Time{}, 0)
	if err != nil || fmt.Sprint(fileIDs(all)) != "[f4 f3 f2 f1]" {
		t.Fatalf("order %v %v", fileIDs(all), err)
	}
	var pages []string
	var pos store.FilePos
	for {
		page, err := s.ListFiles("a", pos, time.Time{}, 3)
		must(t, err)
		if len(page) == 0 {
			break
		}
		pages = append(pages, fmt.Sprint(fileIDs(page)))
		last := page[len(page)-1]
		pos = store.FilePos{ReceivedAt: last.ReceivedAt, ID: last.ID}
	}
	if fmt.Sprint(pages) != "[[f4 f3 f2] [f1]]" {
		t.Fatalf("pages %v", pages)
	}
	// a cursor between the equal-time pair
	page, _ := s.ListFiles("a", store.FilePos{ReceivedAt: t0.Add(time.Second), ID: "f3"}, time.Time{}, 0)
	if fmt.Sprint(fileIDs(page)) != "[f2 f1]" {
		t.Fatalf("after f3: %v", fileIDs(page))
	}
	// a cursor that is not an existing file
	page, _ = s.ListFiles("a", store.FilePos{ReceivedAt: t0.Add(1500 * time.Millisecond), ID: "zz"}, time.Time{}, 0)
	if fmt.Sprint(fileIDs(page)) != "[f3 f2 f1]" {
		t.Fatalf("after gap: %v", fileIDs(page))
	}
	// cutoff hides files received at or before it
	page, _ = s.ListFiles("a", store.FilePos{}, t0.Add(time.Second), 0)
	if fmt.Sprint(fileIDs(page)) != "[f4]" {
		t.Fatalf("cutoff: %v", fileIDs(page))
	}
	// tiny files are charged MinFileCost each
	n, used, err := s.FilesUsage("a", time.Time{})
	if err != nil || n != 4 || used != 4*store.MinFileCost {
		t.Fatalf("usage %d %d %v", n, used, err)
	}
	if n, used, _ := s.FilesUsage("a", t0); n != 3 || used != 3*store.MinFileCost {
		t.Fatalf("usage after cutoff %d %d", n, used)
	}
	if n, used, _ := s.FilesUsage("nothing", time.Time{}); n != 0 || used != 0 {
		t.Fatalf("usage of unknown ns %d %d", n, used)
	}
	// larger files are charged their ciphertext size
	big := fileMeta("c", "big", t0, 3<<20)
	big.ChunkCount = 3
	must(t, s.PutFile(big))
	if n, used, _ := s.FilesUsage("c", time.Time{}); n != 1 || used != 3<<20+3*16 {
		t.Fatalf("usage of big file %d %d", n, used)
	}
}

func testFileExpiry(t *testing.T, s store.Store) {
	must(t, s.PutFile(fileMeta("a", "old", t0, 1)))
	must(t, s.PutFile(fileMeta("a", "edge", t0.Add(time.Hour), 2)))
	must(t, s.PutFile(fileMeta("a", "new", t0.Add(2*time.Hour), 3)))
	must(t, s.PutFile(fileMeta("b", "other", t0, 4)))
	gone, err := s.ExpireFiles("a", t0.Add(time.Hour))
	must(t, err)
	ids := fileIDs(gone)
	if len(ids) != 2 || (ids[0] != "old" || ids[1] != "edge") && (ids[0] != "edge" || ids[1] != "old") {
		t.Fatalf("expired %v", ids)
	}
	if gone[0].PlaintextSize == 0 {
		t.Fatal("expired metadata not returned")
	}
	l, _ := s.ListFiles("a", store.FilePos{}, time.Time{}, 0)
	if fmt.Sprint(fileIDs(l)) != "[new]" {
		t.Fatalf("left %v", fileIDs(l))
	}
	if _, err := s.GetFile("b", "other"); err != nil {
		t.Fatal("other namespace expired")
	}
	if gone, _ := s.ExpireFiles("a", t0.Add(time.Hour)); len(gone) != 0 {
		t.Fatalf("second expiry %v", fileIDs(gone))
	}
	if gone, err := s.ExpireFiles("nothing", t0); err != nil || len(gone) != 0 {
		t.Fatalf("unknown ns %v %v", gone, err)
	}
}

func testFilesDeleteNamespace(t *testing.T, s store.Store) {
	must(t, s.PutFile(fileMeta("a", "f", t0, 1)))
	must(t, s.PutFile(fileMeta("b", "f", t0, 2)))
	must(t, s.DeleteNamespace("a"))
	if _, err := s.GetFile("a", "f"); !errors.Is(err, store.ErrNotFound) {
		t.Fatal("file kept")
	}
	if n, used, _ := s.FilesUsage("a", time.Time{}); n != 0 || used != 0 {
		t.Fatalf("usage kept %d %d", n, used)
	}
	if _, err := s.GetFile("b", "f"); err != nil {
		t.Fatal("other namespace affected")
	}
	// the id is free again after namespace deletion
	must(t, s.PutFile(fileMeta("a", "f", t0, 1)))
}

func testFilesConcurrency(t *testing.T, s store.Store) {
	var wg sync.WaitGroup
	var mu sync.Mutex
	wins := 0
	for i := range 8 {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for j := range 10 {
				if err := s.PutFile(fileMeta("a", fmt.Sprintf("f%d-%d", i, j), t0.Add(time.Duration(j)), 1)); err != nil {
					t.Error(err)
				}
				if _, err := s.ListFiles("a", store.FilePos{}, time.Time{}, 5); err != nil {
					t.Error(err)
				}
			}
			if s.PutFile(fileMeta("a", "dup", t0, 1)) == nil {
				mu.Lock()
				wins++
				mu.Unlock()
			}
		}()
	}
	wg.Wait()
	if wins != 1 {
		t.Fatalf("%d duplicate winners", wins)
	}
	if n, used, _ := s.FilesUsage("a", time.Time{}); n != 81 || used != 81*store.MinFileCost {
		t.Fatalf("usage %d %d", n, used)
	}
}
