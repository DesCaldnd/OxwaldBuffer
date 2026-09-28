package service

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/metadata"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/blobstore"
	"buffer/server/internal/store"
)

func TestClientVersionAtLeast(t *testing.T) {
	for v, want := range map[string]bool{
		"1.4.0": true, "1.4.0+5": true, "v1.4.1": true, "1.10.0": true, "2.0.0": true,
		"1.3.9": false, "1.4.0-beta.1": false, "": false, "testclient": false, "1.4": false, "01.4.0": false,
	} {
		if got := clientVersionAtLeast(v, resumeMinVersion); got != want {
			t.Errorf("%q: %v", v, got)
		}
	}
}

// A client older than 1.4.0 cannot resume (it retries with a new file_id):
// its broken upload must not keep a partial holding the full quota.
func TestFileOldClientBrokenUploadNotKept(t *testing.T) {
	e := newEnv(t, resumeCfg(""))
	a := e.member("family", familyPW, "A")
	a.clientVersion = "1.3.0"
	a.bootstrap()
	h, msgs, _ := a.resumeFile("old.bin")
	ctx, cancel := context.WithCancel(metadata.AppendToOutgoingContext(context.Background(), "authorization", "Bearer "+a.tokens.AccessToken))
	st, err := e.files.Upload(ctx)
	if err != nil {
		t.Fatal(err)
	}
	for _, m := range msgs[:3] {
		if err := st.Send(m); err != nil {
			t.Fatal(err)
		}
	}
	e.waitUpload("family", h.FileId, func(u *upload) bool { return u.next == 2 })
	if u := e.uploadState("family", h.FileId); u.resumable {
		t.Fatal("old client's upload is resumable")
	}
	cancel()
	waitNoUpload(t, e, "family", h.FileId)
	a.waitUsed(0)
	if ps, _ := e.blobs.(blobstore.Resumable).Partials(); len(ps) != 0 {
		t.Fatalf("partials kept: %v", ps)
	}
	_, err = a.uploadStatus(h.FileId)
	expectErr(t, err, codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_UPLOAD_NOT_FOUND)
}

func waitNoUpload(t *testing.T, e *env, ns, id string) {
	t.Helper()
	deadline := time.Now().Add(5 * time.Second)
	for e.uploadState(ns, id) != nil {
		if time.Now().After(deadline) {
			t.Fatalf("upload %s still registered: %+v", id, e.uploadState(ns, id))
		}
		time.Sleep(5 * time.Millisecond)
	}
}

// A 1.4 client that cancels an upload releases the kept partial (and its
// reservation) with DeleteFile; other devices cannot.
func TestFileAbortPartialWithDeleteFile(t *testing.T) {
	e := newEnv(t, resumeCfg(""))
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	b := e.member("family", familyPW, "B")
	b.login()
	h, msgs, _ := a.resumeFile("cancel.bin")
	a.breakUpload(msgs[:3], h.FileId, 2)
	a.waitUsed(store.FileCost(h.PlaintextSize, h.ChunkCount))

	_, err := e.files.DeleteFile(b.ctx(), &bufferv1.DeleteFileRequest{FileId: h.FileId})
	expectErr(t, err, codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_FILE_NOT_FOUND)
	if e.uploadState("family", h.FileId) == nil {
		t.Fatal("another device aborted the partial")
	}
	_, err = e.files.DeleteFile(a.ctx(), &bufferv1.DeleteFileRequest{FileId: h.FileId})
	expectErr(t, err, codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_FILE_NOT_FOUND)
	waitNoUpload(t, e, "family", h.FileId)
	a.waitUsed(0)
	if ps, _ := e.blobs.(blobstore.Resumable).Partials(); len(ps) != 0 {
		t.Fatalf("partials kept: %v", ps)
	}
}

// commitFailBlobs makes the next blob commits fail (e.g. S3 unreachable).
type commitFailBlobs struct {
	*blobstore.FS
	fail atomic.Int32
}

type commitFailUpload struct {
	blobstore.PartialUpload
	b *commitFailBlobs
}

func (u commitFailUpload) Commit() error {
	if u.b.fail.Add(-1) >= 0 {
		return errors.New("s3 put: connection refused")
	}
	return u.PartialUpload.Commit()
}

func (b *commitFailBlobs) CreatePartial(ns, id string, h blobstore.Hint, meta []byte) (blobstore.PartialUpload, error) {
	up, err := b.FS.CreatePartial(ns, id, h, meta)
	if err != nil {
		return nil, err
	}
	return commitFailUpload{up, b}, nil
}

func (b *commitFailBlobs) ResumePartial(ns, id string, h blobstore.Hint) (blobstore.PartialUpload, error) {
	up, err := b.FS.ResumePartial(ns, id, h)
	if err != nil {
		return nil, err
	}
	return commitFailUpload{up, b}, nil
}

// A transient blob commit failure keeps a fully uploaded resumable upload:
// resuming at next_chunk == chunk_count only retries the commit.
func TestFileCommitFailureKeepsPartial(t *testing.T) {
	fb := &commitFailBlobs{}
	e := newEnv(t, resumeCfg(""), func(o *Options) {
		fs, err := blobstore.OpenFS(filepath.Join(t.TempDir(), "files"))
		if err != nil {
			t.Fatal(err)
		}
		fb.FS = fs
		o.Blobs = fb
	})
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	h, msgs, plain := a.resumeFile("commit.bin")
	fb.fail.Store(1)
	_, err := a.uploadMsgs(msgs)
	expectErr(t, err, codes.Internal, bufferv1.ErrorReason_ERROR_REASON_INTERNAL)
	st, err := a.uploadStatus(h.FileId)
	if err != nil || st.State != bufferv1.UploadState_UPLOAD_STATE_PARTIAL || st.NextChunk != h.ChunkCount {
		t.Fatalf("status %v %v", st, err)
	}
	if _, err := a.uploadMsgs([]*bufferv1.UploadRequest{resumeMsg(h.FileId, h.ChunkCount)}); err != nil {
		t.Fatal(err)
	}
	if got, _ := a.decryptDownload(h.FileId, 0); string(got) != string(plain) {
		t.Fatal("content differs")
	}
}

// deleteProbe records whether blob deletions ran while the namespace lock
// was held.
type deleteProbe struct {
	*blobstore.FS
	srv    *Server
	mu     sync.Mutex
	locked []bool
}

func (d *deleteProbe) Delete(ns, id string) error {
	d.srv.locksMu.Lock()
	m := d.srv.locks[ns]
	d.srv.locksMu.Unlock()
	held := m != nil && !m.TryLock()
	if m != nil && !held {
		m.Unlock()
	}
	d.mu.Lock()
	d.locked = append(d.locked, held)
	d.mu.Unlock()
	return d.FS.Delete(ns, id)
}

// The janitor deletes expired blobs after releasing the namespace lock (a
// slow tier must not block pushes and uploads).
func TestSweepDeletesBlobsOutsideNamespaceLock(t *testing.T) {
	clock := newFakeClock()
	dp := &deleteProbe{}
	e := newEnv(t, "", func(o *Options) {
		o.Now = clock.Now
		fs, err := blobstore.OpenFS(filepath.Join(t.TempDir(), "files"))
		if err != nil {
			t.Fatal(err)
		}
		dp.FS = fs
		o.Blobs = dp
	})
	dp.srv = e.srv
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	a.upload("old", []byte("old"))
	clock.Add(200 * time.Hour)
	e.srv.Sweep(context.Background())
	dp.mu.Lock()
	defer dp.mu.Unlock()
	if len(dp.locked) != 1 || dp.locked[0] {
		t.Fatalf("deletes under the namespace lock: %v", dp.locked)
	}
}

// Startup reconciliation only removes names the server could have written:
// foreign objects in a shared bucket (or directory) survive.
func TestReconcileKeepsForeignBlobs(t *testing.T) {
	root := filepath.Join(t.TempDir(), "files")
	e := newEnv(t, "", withBlobRoot(t, root))
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	orphan := newUUIDv7()
	u, _ := e.blobs.Create("family", orphan, blobstore.Hint{})
	u.Write([]byte("orphan"))
	u.Commit()
	foreign := []string{filepath.Join(root, "backups", newUUIDv7()), filepath.Join(root, "family", "notes")}
	for _, p := range foreign {
		if err := os.MkdirAll(filepath.Dir(p), 0o700); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(p, []byte("not ours"), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	if err := e.srv.ReconcileFiles(context.Background()); err != nil {
		t.Fatal(err)
	}
	for _, p := range foreign {
		if _, err := os.Stat(p); err != nil {
			t.Fatalf("foreign object %s deleted", p)
		}
	}
	if _, err := os.Stat(filepath.Join(root, "family", orphan)); err == nil {
		t.Fatal("orphaned blob kept")
	}
}
