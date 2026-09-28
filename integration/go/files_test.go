package integration

import (
	"bytes"
	"crypto/sha256"
	"errors"
	"io"
	"io/fs"
	"math/rand/v2"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/pkg/e2e"
	"buffer/server/pkg/testclient"
)

// canaryReader yields size pseudo-random bytes that start with a plaintext
// canary (so the no-plaintext-on-disk scan is meaningful).
func canaryReader(seed uint64, canary string, size int64) io.Reader {
	var s [32]byte
	s[0] = byte(seed)
	return io.LimitReader(io.MultiReader(strings.NewReader(canary), rand.NewChaCha8(s)), size)
}

func sha(r io.Reader) []byte {
	h := sha256.New()
	io.Copy(h, r)
	return h.Sum(nil)
}

func fileAdded(id string) func(*bufferv1.Event) bool {
	return func(e *bufferv1.Event) bool { return e.GetFileAdded().GetFile().GetHeader().GetFileId() == id }
}

// TestFilesLargeUploadDownloadResume: a 50 MB file from one Go device, a
// second device downloads it, a third one's download is killed mid-stream,
// the server restarts, and the download resumes from the next chunk.
func TestFilesLargeUploadDownloadResume(t *testing.T) {
	s := startServer(t, baseConfig(nsPlain("family", pwFamily)))
	ctx := testCtx(t, 300*time.Second)
	cs, subs := group(t, s, "family", pwFamily, "Mac", "Phone", "Laptop")
	a, b, c := cs[0], cs[1], cs[2]
	const size = 50_000_000
	const canary = "FILE-CONTENT-CANARY-5d1e "
	const name = "holiday-video-canary-3f8a.mp4"
	want := sha(canaryReader(1, canary, size))

	start := time.Now()
	info, err := a.UploadFile(ctx, name, "video/mp4", canaryReader(1, canary, size), size)
	if err != nil {
		t.Fatal(err)
	}
	t.Logf("50 MB upload took %v", time.Since(start))
	if info.Header.ChunkCount != 48 || info.CiphertextSize != size+48*16 {
		t.Fatalf("header %v", info.Header)
	}
	for _, sub := range subs {
		waitEvent(t, sub, 10*time.Second, "FileAdded", fileAdded(info.Header.FileId))
	}
	files, used, err := b.ListAllFiles(ctx)
	if err != nil || len(files) != 1 || used != size+48*16 { // quota counts ciphertext
		t.Fatalf("list %d %d %v", len(files), used, err)
	}
	if meta, err := b.FileMeta(files[0]); err != nil || meta.Name != name || meta.Mime != "video/mp4" {
		t.Fatalf("meta %+v %v", meta, err)
	}

	h := sha256.New()
	start = time.Now()
	if _, err := b.DownloadFile(ctx, info.Header.FileId, h); err != nil {
		t.Fatal(err)
	}
	t.Logf("50 MB download took %v", time.Since(start))
	if !bytes.Equal(h.Sum(nil), want) {
		t.Fatal("downloaded content differs")
	}

	// Laptop's download dies after 20 chunks (stream cancelled).
	part := filepath.Join(t.TempDir(), ".download.buffer-part")
	f, err := os.Create(part)
	if err != nil {
		t.Fatal(err)
	}
	killed := errors.New("connection killed")
	_, next, err := c.DownloadFileFrom(ctx, info.Header.FileId, 0, f, func(i uint32) error {
		if i == 19 {
			return killed
		}
		return nil
	})
	if !errors.Is(err, killed) || next != 20 {
		t.Fatalf("killed download: next %d err %v", next, err)
	}
	// The server restarts in between; data and tokens survive.
	if code := s.Stop(); code != 0 {
		t.Fatalf("exit code %d", code)
	}
	s.Start()
	c.Rebind(s.Conn(t))
	// Resume per spec §13.5: from = floor(len / chunk_size), truncate to it.
	fi, _ := f.Stat()
	from := e2e.ResumeChunk(testclient.FileHeader(info.Header), uint64(fi.Size()))
	if from != 20 {
		t.Fatalf("resume chunk %d", from)
	}
	f.Truncate(int64(from) * e2e.DefaultChunkSize)
	f.Seek(0, io.SeekEnd)
	info2, next, err := c.DownloadFileFrom(ctx, info.Header.FileId, from, f, nil)
	if err != nil || next != 48 {
		t.Fatalf("resume: next %d err %v", next, err)
	}
	if !bytes.Equal(info2.Header.EncryptedMeta, info.Header.EncryptedMeta) || info2.Header.FileId != info.Header.FileId {
		t.Fatal("FileInfo changed across resume")
	}
	f.Seek(0, io.SeekStart)
	if !bytes.Equal(sha(f), want) {
		t.Fatal("resumed content differs")
	}
	f.Close()

	// Neither the name nor the content is on the server's disk or in its logs.
	logs := s.Logs.String()
	for _, sec := range []string{name, canary, "holiday"} {
		if strings.Contains(logs, sec) {
			t.Errorf("%q in server logs", sec)
		}
	}
	filepath.WalkDir(s.DataDir, func(p string, d fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if strings.Contains(p, "holiday") {
			t.Errorf("file name in path %s", p)
		}
		if d.IsDir() {
			return nil
		}
		data, err := os.ReadFile(p)
		if err != nil {
			t.Fatal(err)
		}
		for _, sec := range []string{name, canary, "video/mp4"} {
			if bytes.Contains(data, []byte(sec)) {
				t.Errorf("%q found in %s", sec, p)
			}
		}
		return nil
	})
}

// TestFilesLimitsQuotaDelete: limits are served, oversize and over-quota
// uploads are refused, delete frees quota and notifies the other device.
func TestFilesLimitsQuotaDelete(t *testing.T) {
	cfg := baseConfig(nsPlain("family", pwFamily), nsPlain("work", pwWork))
	limits := cfg["limits"].(map[string]any)
	limits["max_file_mb"], limits["files_quota_mb"], limits["file_ttl_hours"] = 1, 2, 24
	s := startServer(t, cfg)
	ctx := testCtx(t, 120*time.Second)

	cs, subs := group(t, s, "family", pwFamily, "A", "B")
	a, b := cs[0], cs[1]
	resp, err := loginRetry(ctx, s.Device(t, "family", pwFamily, "Probe"))
	if err != nil {
		t.Fatal(err)
	}
	if l := resp.Limits; l.MaxFileBytes != 1<<20 || l.FilesQuotaBytes != 2<<20 || l.FileTtlSeconds != 24*3600 {
		t.Fatalf("limits %v", l)
	}

	_, err = a.UploadFileBytes(ctx, "big", "", make([]byte, 1<<20+1))
	wantReason(t, err, bufferv1.ErrorReason_ERROR_REASON_FILE_TOO_LARGE)

	var ids []string
	for i := range 2 {
		info, err := a.UploadFileBytes(ctx, "part", "", bytes.Repeat([]byte{byte(i)}, 900<<10))
		if err != nil {
			t.Fatal(err)
		}
		ids = append(ids, info.Header.FileId)
	}
	_, err = b.UploadFileBytes(ctx, "third", "", make([]byte, 900<<10))
	wantReason(t, err, bufferv1.ErrorReason_ERROR_REASON_FILES_QUOTA_EXCEEDED)

	// another namespace has its own quota
	w := s.LoggedIn(ctx, t, "work", pwWork, "W")
	if err := w.WaitForKey(ctx, 1); err != nil {
		t.Fatal(err)
	}
	if _, err := w.UploadFileBytes(ctx, "w", "", make([]byte, 900<<10)); err != nil {
		t.Fatal(err)
	}
	if files, _, _ := w.ListAllFiles(ctx); len(files) != 1 {
		t.Fatalf("work sees %d files", len(files))
	}

	if err := b.DeleteFile(ctx, ids[0]); err != nil {
		t.Fatal(err)
	}
	ev := waitEvent(t, subs[0], 10*time.Second, "FileDeleted", func(e *bufferv1.Event) bool { return e.GetFileDeleted() != nil })
	if d := ev.GetFileDeleted(); d.FileId != ids[0] || d.Reason != bufferv1.FileDeletedReason_FILE_DELETED_REASON_USER || d.DeletedByDeviceId != b.DeviceID {
		t.Fatalf("FileDeleted %v", d)
	}
	if _, err := b.UploadFileBytes(ctx, "third", "", make([]byte, 900<<10)); err != nil {
		t.Fatal(err)
	}
	files, used, err := a.ListAllFiles(ctx)
	if err != nil || len(files) != 2 || used != 2*(900<<10+16) { // quota counts ciphertext
		t.Fatalf("list %d %d %v", len(files), used, err)
	}
	var out bytes.Buffer
	if _, err := a.DownloadFile(ctx, ids[1], &out); err != nil || !bytes.Equal(out.Bytes(), bytes.Repeat([]byte{1}, 900<<10)) {
		t.Fatalf("download %v", err)
	}
	_, err = a.DownloadFile(ctx, ids[0], io.Discard)
	wantReason(t, err, bufferv1.ErrorReason_ERROR_REASON_FILE_NOT_FOUND)
}
