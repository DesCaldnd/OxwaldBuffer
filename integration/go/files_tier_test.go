package integration

import (
	"bytes"
	"crypto/sha256"
	"os"
	"path/filepath"
	"testing"
	"time"

	bufferv1 "buffer/server/gen/buffer/v1"
)

// TestFilesLargeTier: with file_storage.large_files_dir set, a ~300 MB file
// goes to the large tier (temp area on the same tier), a small one stays in
// <data>/files; both survive a restart, and delete removes the large blob.
func TestFilesLargeTier(t *testing.T) {
	if testing.Short() {
		t.Skip("300 MB upload/download; skipped with -short")
	}
	bulk := filepath.Join(t.TempDir(), "bulk")
	if err := os.Mkdir(bulk, 0o700); err != nil {
		t.Fatal(err)
	}
	cfg := baseConfig(nsPlain("family", pwFamily))
	limits := cfg["limits"].(map[string]any)
	limits["max_file_mb"], limits["files_quota_mb"] = 4096, 20480
	cfg["file_storage"] = map[string]any{"large_files_dir": bulk, "large_file_threshold_mb": 200, "min_free_disk_mb": 0}
	s := startServer(t, cfg)
	ctx := testCtx(t, 300*time.Second)
	cs, _ := group(t, s, "family", pwFamily, "Mac", "Phone")
	a, b := cs[0], cs[1]

	const size = 300_000_000
	const canary = "LARGE-TIER-CANARY-81c2 "
	want := sha(canaryReader(7, canary, size))
	start := time.Now()
	big, err := a.UploadFile(ctx, "big.iso", "application/octet-stream", canaryReader(7, canary, size), size)
	if err != nil {
		t.Fatal(err)
	}
	t.Logf("300 MB upload took %v", time.Since(start))
	small, err := a.UploadFileBytes(ctx, "small.txt", "text/plain", bytes.Repeat([]byte("s"), 1000))
	if err != nil {
		t.Fatal(err)
	}
	bigPath := filepath.Join(bulk, "family", big.Header.FileId)
	if fi, err := os.Stat(bigPath); err != nil || uint64(fi.Size()) != big.CiphertextSize {
		t.Fatalf("large blob on the large tier: %v %v", fi, err)
	}
	if _, err := os.Stat(filepath.Join(s.DataDir, "files", "family", big.Header.FileId)); !os.IsNotExist(err) {
		t.Fatalf("large blob on the primary tier: %v", err)
	}
	if _, err := os.Stat(filepath.Join(s.DataDir, "files", "family", small.Header.FileId)); err != nil {
		t.Fatalf("small blob not on the primary tier: %v", err)
	}
	if es, _ := os.ReadDir(filepath.Join(bulk, ".tmp")); len(es) != 0 {
		t.Fatalf("temp left on the large tier: %d", len(es))
	}

	// Blobs of both tiers are found after a restart (startup reconcile keeps them).
	if code := s.Stop(); code != 0 {
		t.Fatalf("exit code %d", code)
	}
	s.Start()
	b.Rebind(s.Conn(t))
	a.Rebind(s.Conn(t))
	h := sha256.New()
	start = time.Now()
	if _, err := b.DownloadFile(ctx, big.Header.FileId, h); err != nil {
		t.Fatal(err)
	}
	t.Logf("300 MB download took %v", time.Since(start))
	if !bytes.Equal(h.Sum(nil), want) {
		t.Fatal("downloaded content differs")
	}
	var sb bytes.Buffer
	if _, err := b.DownloadFile(ctx, small.Header.FileId, &sb); err != nil || sb.Len() != 1000 {
		t.Fatalf("small download %d %v", sb.Len(), err)
	}
	if err := a.DeleteFile(ctx, big.Header.FileId); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(bigPath); !os.IsNotExist(err) {
		t.Fatalf("large blob not deleted: %v", err)
	}
}

// TestFilesStorageFull: a free-space reserve larger than any disk rejects
// uploads with STORAGE_FULL (nothing left behind); lowering it applies live.
func TestFilesStorageFull(t *testing.T) {
	cfg := baseConfig(nsPlain("family", pwFamily))
	cfg["file_storage"] = map[string]any{"min_free_disk_mb": 1048576} // 1 TiB reserve
	s := startServer(t, cfg)
	ctx := testCtx(t, 60*time.Second)
	cs, _ := group(t, s, "family", pwFamily, "Mac")
	a := cs[0]
	_, err := a.UploadFileBytes(ctx, "f.txt", "text/plain", bytes.Repeat([]byte("x"), 5000))
	wantReason(t, err, bufferv1.ErrorReason_ERROR_REASON_STORAGE_FULL)
	if files, used, err := a.ListAllFiles(ctx); err != nil || len(files) != 0 || used != 0 {
		t.Fatalf("after STORAGE_FULL: %d files, used %d, %v", len(files), used, err)
	}
	if es, _ := os.ReadDir(filepath.Join(s.DataDir, "files", ".tmp")); len(es) != 0 {
		t.Fatalf("temp left: %d", len(es))
	}
	s.EditConfig(t, func(cfg map[string]any) {
		cfg["file_storage"] = map[string]any{"min_free_disk_mb": 0}
	})
	waitFor(t, 20*time.Second, "upload after lowering min_free_disk_mb", func() bool {
		_, err := a.UploadFileBytes(ctx, "f.txt", "text/plain", bytes.Repeat([]byte("x"), 5000))
		return err == nil
	})
}
