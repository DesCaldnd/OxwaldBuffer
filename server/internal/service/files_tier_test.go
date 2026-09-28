package service

import (
	"bytes"
	"context"
	"os"
	"path/filepath"
	"sync"
	"syscall"
	"testing"

	"google.golang.org/grpc/codes"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/blobstore"
	"buffer/server/pkg/e2e"
)

// tierFree is a fake statfs per directory (unset = plenty).
type tierFree struct {
	mu   sync.Mutex
	free map[string]uint64
}

func (f *tierFree) fn(dir string) (uint64, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if v, ok := f.free[dir]; ok {
		return v, nil
	}
	return 1 << 50, nil
}

func (f *tierFree) set(dir string, v uint64) { f.mu.Lock(); f.free[dir] = v; f.mu.Unlock() }

// withTiers uses a two-tier blob store with a fake statfs.
func withTiers(t *testing.T, primary, bulk string, ff *tierFree) envOpt {
	return func(o *Options) {
		if err := os.MkdirAll(bulk, 0o700); err != nil {
			t.Fatal(err)
		}
		b, err := blobstore.OpenTiered(blobstore.TieredOptions{PrimaryDir: primary, LargeDir: bulk, FreeSpace: ff.fn})
		if err != nil {
			t.Fatal(err)
		}
		o.Blobs = b
	}
}

func tierCfg(fileStorage string) string {
	return configJSON(`"limits":{"login_attempts_per_minute":1000,"max_file_mb":4,"files_quota_mb":8},"file_storage":`+fileStorage,
		"family", familyPW)
}

func TestFileTiers(t *testing.T) {
	base := t.TempDir()
	primary, bulk := filepath.Join(base, "files"), filepath.Join(base, "bulk")
	ff := &tierFree{free: map[string]uint64{}}
	e := newEnv(t, tierCfg(`{"large_file_threshold_mb":1,"min_free_disk_mb":0}`), withTiers(t, primary, bulk, ff))
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	small := randBytes(mib)      // == threshold: primary
	large := randBytes(mib + 10) // > threshold: large tier
	fs := a.upload("small", small)
	fl := a.upload("large", large)
	if _, err := os.Stat(filepath.Join(primary, "family", fs.Header.FileId)); err != nil {
		t.Fatal("small file not on the primary tier")
	}
	if _, err := os.Stat(filepath.Join(bulk, "family", fl.Header.FileId)); err != nil {
		t.Fatal("large file not on the large tier")
	}
	for id, want := range map[string]string{fs.Header.FileId: blobstore.TierPrimary, fl.Header.FileId: blobstore.TierLarge} {
		m, err := e.store.GetFile("family", id)
		if err != nil || m.Tier != want {
			t.Fatalf("tier of %s: %q %v", id, m.Tier, err)
		}
	}
	if got, _ := a.decryptDownload(fl.Header.FileId, 0); !bytes.Equal(got, large) {
		t.Fatal("large download differs")
	}
	if got, _ := a.decryptDownload(fs.Header.FileId, 0); !bytes.Equal(got, small) {
		t.Fatal("small download differs")
	}
	// Threshold changes apply live.
	e.srv.ApplyConfig(context.Background(), mustConfig(t, tierCfg(`{"large_file_threshold_mb":2,"min_free_disk_mb":0}`)))
	f2 := a.upload("now small", randBytes(mib+10))
	if _, err := os.Stat(filepath.Join(primary, "family", f2.Header.FileId)); err != nil {
		t.Fatal("threshold change not applied")
	}
	if _, err := e.files.DeleteFile(a.ctx(), &bufferv1.DeleteFileRequest{FileId: fl.Header.FileId}); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(filepath.Join(bulk, "family", fl.Header.FileId)); !os.IsNotExist(err) {
		t.Fatalf("large blob not deleted: %v", err)
	}
	if es, _ := os.ReadDir(filepath.Join(bulk, ".tmp")); len(es) != 0 {
		t.Fatalf("temp left on the large tier: %d", len(es))
	}
}

func TestFileStorageFull(t *testing.T) {
	base := t.TempDir()
	primary, bulk := filepath.Join(base, "files"), filepath.Join(base, "bulk")
	ff := &tierFree{free: map[string]uint64{}}
	e := newEnv(t, tierCfg(`{"large_file_threshold_mb":1,"min_free_disk_mb":2}`), withTiers(t, primary, bulk, ff))
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	ff.set(bulk, 3*mib)
	// 2 MiB + min_free 2 MiB > 3 MiB free on the large tier.
	_, msgs := a.fileMsgs(1, "big", make([]byte, 2*mib), e2e.DefaultChunkSize)
	_, err := a.uploadMsgs(msgs)
	expectErr(t, err, codes.ResourceExhausted, bufferv1.ErrorReason_ERROR_REASON_STORAGE_FULL)
	assertNoUploadLeftovers(t, e, a, bulk)
	// The small tier is unaffected.
	a.upload("small", make([]byte, 1000))
	// The quota is checked first.
	_, msgs = a.fileMsgs(1, "huge", make([]byte, 4*mib), e2e.DefaultChunkSize)
	e.srv.ApplyConfig(context.Background(), mustConfig(t, configJSON(`"limits":{"login_attempts_per_minute":1000,"max_file_mb":4,"files_quota_mb":1},"file_storage":{"large_file_threshold_mb":1,"min_free_disk_mb":2}`, "family", familyPW)))
	_, err = a.uploadMsgs(msgs)
	expectErr(t, err, codes.ResourceExhausted, bufferv1.ErrorReason_ERROR_REASON_FILES_QUOTA_EXCEEDED)
	// min_free_disk_mb applies live.
	e.srv.ApplyConfig(context.Background(), mustConfig(t, tierCfg(`{"large_file_threshold_mb":1,"min_free_disk_mb":0}`)))
	_, msgs = a.fileMsgs(1, "big", make([]byte, 2*mib), e2e.DefaultChunkSize)
	if _, err := a.uploadMsgs(msgs); err != nil {
		t.Fatal(err)
	}
}

// enospcBlobs fails uploads with ENOSPC after limit bytes (disk filled up by
// someone else during the upload).
type enospcBlobs struct {
	blobstore.Store
	limit int64
}

type enospcUpload struct {
	blobstore.Upload
	limit int64
}

func (b *enospcBlobs) Create(ns, id string, h blobstore.Hint) (blobstore.Upload, error) {
	u, err := b.Store.Create(ns, id, h)
	if err != nil {
		return nil, err
	}
	return &enospcUpload{Upload: u, limit: b.limit}, nil
}

func (u *enospcUpload) Write(p []byte) (int, error) {
	if u.Written()+int64(len(p)) > u.limit {
		return 0, &os.PathError{Op: "write", Path: "upload", Err: syscall.ENOSPC}
	}
	return u.Upload.Write(p)
}

func TestFileENOSPCDuringUpload(t *testing.T) {
	root := filepath.Join(t.TempDir(), "files")
	e := newEnv(t, configJSON(`"limits":{"login_attempts_per_minute":1000,"max_file_mb":4}`, "family", familyPW), func(o *Options) {
		fsb, err := blobstore.OpenFS(root)
		if err != nil {
			t.Fatal(err)
		}
		o.Blobs = &enospcBlobs{Store: fsb, limit: mib + 100}
	})
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	_, msgs := a.fileMsgs(1, "f", make([]byte, 3*mib), e2e.DefaultChunkSize)
	_, err := a.uploadMsgs(msgs)
	expectErr(t, err, codes.ResourceExhausted, bufferv1.ErrorReason_ERROR_REASON_STORAGE_FULL)
	assertNoUploadLeftovers(t, e, a, root)
	a.upload("fits", make([]byte, 1000))
}

// TestFile4GiBArithmetic checks the 4 GiB / 20 GiB production limits at the
// protocol level: u64 sizes, 4096 chunks, byte-exact quota reservations.
func TestFile4GiBArithmetic(t *testing.T) {
	const gib = uint64(1) << 30
	e := newEnv(t, configJSON(`"limits":{"login_attempts_per_minute":1000,"max_file_mb":4096,"files_quota_mb":20480}`, "family", familyPW))
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	if c := e.srv.Config(); c.MaxFileBytes() != 4*gib || c.FilesQuotaBytes() != 20*gib {
		t.Fatalf("limits %d %d", c.MaxFileBytes(), c.FilesQuotaBytes())
	}
	hdr := func(size uint64) *bufferv1.FileHeader {
		h, _ := a.fileMsgs(1, "big", nil, e2e.DefaultChunkSize)
		h.FileId = newUUIDv7()
		h.PlaintextSize = size
		h.ChunkCount = uint32(e2e.ChunkCount(size, e2e.DefaultChunkSize))
		return h
	}
	h := hdr(4 * gib)
	if h.ChunkCount != 4096 {
		t.Fatalf("chunk count %d", h.ChunkCount)
	}
	p := Principal{Namespace: "family", DeviceID: a.id}
	if err := e.srv.validateFileHeader(p, h); err != nil {
		t.Fatalf("4 GiB header rejected: %v", err)
	}
	if err := e.srv.validateFileHeader(p, hdr(4*gib+1)); err == nil {
		t.Fatal("4 GiB + 1 accepted")
	}
	if got := ciphertextSize(h.PlaintextSize, h.ChunkCount); got != 4*gib+4096*16 {
		t.Fatalf("ciphertext size %d", got)
	}
	if n := fileChunkLen(h.PlaintextSize, h.ChunkSize, h.ChunkCount, 4095); n != mib+16 {
		t.Fatalf("last chunk %d", n)
	}
	if off := int64(4095) * (int64(h.ChunkSize) + e2e.TagSize); off != 4095*(mib+16) || off <= 1<<31 {
		t.Fatalf("resume offset %d", off)
	}
	// Quota is charged in ciphertext: five files of 4 GiB minus their 4096
	// tags fill the 20 GiB quota exactly; a sixth (minimum cost) file fails.
	if h := hdr(4*gib - 4096*16); h.ChunkCount != 4096 {
		t.Fatalf("chunk count %d", h.ChunkCount)
	}
	var releases []func()
	for range 5 {
		u, err := e.srv.reserveFile(context.Background(), Principal{Namespace: "family", DeviceID: a.id}, hdr(4*gib-4096*16))
		if err != nil {
			t.Fatal(err)
		}
		releases = append(releases, func() { e.srv.removeUpload(u) })
	}
	if r := a.mustList(); r.UsedBytes != 20*gib || r.QuotaBytes != 20*gib {
		t.Fatalf("used %d quota %d", r.UsedBytes, r.QuotaBytes)
	}
	_, err := e.srv.reserveFile(context.Background(), Principal{Namespace: "family", DeviceID: a.id}, hdr(1))
	expectErr(t, err, codes.ResourceExhausted, bufferv1.ErrorReason_ERROR_REASON_FILES_QUOTA_EXCEEDED)
	for _, rel := range releases {
		rel()
	}
	a.waitUsed(0)
}
