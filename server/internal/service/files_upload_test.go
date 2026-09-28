package service

import (
	"bytes"
	"context"
	"errors"
	"io/fs"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/metadata"
	"google.golang.org/protobuf/proto"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/apierr"
	"buffer/server/internal/blobstore"
	"buffer/server/internal/store"
	"buffer/server/internal/store/bolt"
	"buffer/server/pkg/e2e"
)

// assertNoUploadLeftovers checks that no temp blob, no committed blob and
// no reservation remain in ns.
func assertNoUploadLeftovers(t *testing.T, e *env, m *member, root string) {
	t.Helper()
	m.waitUsed(0)
	deadline := time.Now().Add(5 * time.Second)
	for {
		es, _ := os.ReadDir(filepath.Join(root, ".tmp"))
		if len(es) == 0 {
			break
		}
		if time.Now().After(deadline) {
			t.Fatalf("temp uploads left: %d", len(es))
		}
		time.Sleep(10 * time.Millisecond)
	}
	if ids, _ := e.blobs.List(m.ns); len(ids) != 0 {
		t.Fatalf("blobs left: %v", ids)
	}
	if r := m.mustList(); len(r.Files) != 0 {
		t.Fatalf("files visible: %v", r.Files)
	}
}

// withBlobRoot uses a filesystem blob store at root.
func withBlobRoot(t *testing.T, root string) envOpt {
	return func(o *Options) {
		b, err := blobstore.OpenFS(root)
		if err != nil {
			t.Fatal(err)
		}
		o.Blobs = b
	}
}

func TestFileHeaderValidation(t *testing.T) {
	root := filepath.Join(t.TempDir(), "files")
	e := newEnv(t, configJSON(`"limits":{"login_attempts_per_minute":1000,"max_file_mb":1}`, "family", familyPW), withBlobRoot(t, root))
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	type tc struct {
		name   string
		mut    func(h *bufferv1.FileHeader)
		code   codes.Code
		reason bufferv1.ErrorReason
		field  string
	}
	inv, hdr, meta := codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_FILE_HEADER, bufferv1.ErrorReason_ERROR_REASON_INVALID_FILE_META
	cases := []tc{
		{"bad id", func(h *bufferv1.FileHeader) { h.FileId = "not-a-uuid" }, inv, bufferv1.ErrorReason_ERROR_REASON_INVALID_ID, "file_id"},
		{"sender", func(h *bufferv1.FileHeader) { h.SenderDeviceId = newUUIDv7() }, codes.PermissionDenied, bufferv1.ErrorReason_ERROR_REASON_SENDER_MISMATCH, ""},
		{"stale epoch", func(h *bufferv1.FileHeader) { h.Epoch = 2 }, codes.FailedPrecondition, bufferv1.ErrorReason_ERROR_REASON_STALE_EPOCH, ""},
		{"too large", func(h *bufferv1.FileHeader) {
			h.PlaintextSize, h.ChunkCount = mib+1, 2
		}, codes.ResourceExhausted, bufferv1.ErrorReason_ERROR_REASON_FILE_TOO_LARGE, ""},
		{"chunk_size 0", func(h *bufferv1.FileHeader) { h.ChunkSize = 0 }, inv, hdr, "chunk_size"},
		{"chunk_size big", func(h *bufferv1.FileHeader) { h.ChunkSize = mib + 1 }, inv, hdr, "chunk_size"},
		{"chunk_size tiny", func(h *bufferv1.FileHeader) { h.PlaintextSize, h.ChunkSize, h.ChunkCount = mib, 1, mib }, inv, hdr, "chunk_size"},
		{"chunk_size small", func(h *bufferv1.FileHeader) {
			h.PlaintextSize, h.ChunkSize, h.ChunkCount = MinChunkSize, MinChunkSize/2, 2
		}, inv, hdr, "chunk_size"},
		{"chunk_count", func(h *bufferv1.FileHeader) { h.ChunkCount = 2 }, inv, hdr, "chunk_count"},
		{"chunk_count 0", func(h *bufferv1.FileHeader) { h.ChunkCount = 0 }, inv, hdr, "chunk_count"},
		{"nonce_prefix", func(h *bufferv1.FileHeader) { h.NoncePrefix = h.NoncePrefix[:7] }, inv, hdr, "nonce_prefix"},
		{"created_at nil", func(h *bufferv1.FileHeader) { h.CreatedAt = nil }, inv, hdr, "created_at"},
		{"created_at nanos", func(h *bufferv1.FileHeader) { h.CreatedAt.Nanos = 1_000_000_000 }, inv, hdr, "created_at"},
		{"meta_nonce", func(h *bufferv1.FileHeader) { h.MetaNonce = h.MetaNonce[:11] }, inv, meta, "meta_nonce"},
		{"meta short", func(h *bufferv1.FileHeader) { h.EncryptedMeta = make([]byte, 32) }, inv, meta, "encrypted_meta"},
		{"meta long", func(h *bufferv1.FileHeader) { h.EncryptedMeta = make([]byte, 4097) }, inv, meta, "encrypted_meta"},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			_, msgs := a.fileMsgs(1, "f", []byte("data"), 1024)
			c.mut(msgs[0].GetHeader())
			_, err := a.uploadMsgs(msgs)
			expectErr(t, err, c.code, c.reason)
			if c.field != "" && apierr.MetadataOf(err)["field"] != c.field {
				t.Fatalf("field %v", apierr.MetadataOf(err))
			}
		})
	}
	_, msgs := a.fileMsgs(1, "f", make([]byte, mib+1), e2e.DefaultChunkSize)
	_, err := a.uploadMsgs(msgs)
	expectErr(t, err, codes.ResourceExhausted, bufferv1.ErrorReason_ERROR_REASON_FILE_TOO_LARGE)
	if apierr.MetadataOf(err)["max_bytes"] != "1048576" {
		t.Fatal(apierr.MetadataOf(err))
	}
	// exactly max_file_bytes and the 33/4096 meta bounds are fine
	_, msgs = a.fileMsgs(1, "f", make([]byte, mib), e2e.DefaultChunkSize)
	if _, err := a.uploadMsgs(msgs); err != nil {
		t.Fatal(err)
	}
	for _, n := range []int{33, 4096} {
		_, msgs := a.fileMsgs(1, "f", []byte("x"), 1024)
		msgs[0].GetHeader().EncryptedMeta = make([]byte, n)
		if _, err := a.uploadMsgs(msgs); err != nil {
			t.Fatalf("meta %d: %v", n, err)
		}
	}
	// the first message must be the header
	_, msgs = a.fileMsgs(1, "f", []byte("x"), 1024)
	_, err = a.uploadMsgs(msgs[1:])
	expectErr(t, err, inv, hdr)
	_, err = a.uploadMsgs(nil)
	expectErr(t, err, inv, hdr)
	// no epoch yet
	e2 := newEnv(t, "")
	n := e2.member("work", workPW, "N")
	n.login()
	_, msgs = n.fileMsgs(1, "f", []byte("x"), 1024)
	_, err = n.uploadMsgs(msgs)
	expectErr(t, err, codes.FailedPrecondition, bufferv1.ErrorReason_ERROR_REASON_NO_EPOCH)
	if ids, _ := e.blobs.List("family"); len(ids) != 3 {
		t.Fatalf("blobs %v", ids)
	}
	if es, _ := os.ReadDir(filepath.Join(root, ".tmp")); len(es) != 0 {
		t.Fatalf("temp left %d", len(es))
	}
}

func TestFileChunkSequenceErrors(t *testing.T) {
	root := filepath.Join(t.TempDir(), "files")
	e := newEnv(t, "", withBlobRoot(t, root))
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	sa := a.subscribe(&bufferv1.SubscribeRequest{})
	sa.next(t)
	plain := randBytes(2*MinChunkSize + 300)
	cases := map[string]func([]*bufferv1.UploadRequest) []*bufferv1.UploadRequest{
		"missing chunk": func(m []*bufferv1.UploadRequest) []*bufferv1.UploadRequest { return m[:3] },
		"out of order":  func(m []*bufferv1.UploadRequest) []*bufferv1.UploadRequest { m[1], m[2] = m[2], m[1]; return m },
		"extra chunk":   func(m []*bufferv1.UploadRequest) []*bufferv1.UploadRequest { return append(m, m[3]) },
		"header twice":  func(m []*bufferv1.UploadRequest) []*bufferv1.UploadRequest { return append(m[:2], m...) },
		"wrong is_last": func(m []*bufferv1.UploadRequest) []*bufferv1.UploadRequest {
			m[2].GetChunk().IsLast = true
			return m
		},
		"short chunk": func(m []*bufferv1.UploadRequest) []*bufferv1.UploadRequest {
			c := m[1].GetChunk()
			c.Ciphertext = c.Ciphertext[:len(c.Ciphertext)-1]
			return m
		},
		"long last chunk": func(m []*bufferv1.UploadRequest) []*bufferv1.UploadRequest {
			c := m[3].GetChunk()
			c.Ciphertext = append(c.Ciphertext, 0)
			return m
		},
	}
	for name, mut := range cases {
		t.Run(name, func(t *testing.T) {
			_, msgs := a.fileMsgs(1, "f", plain, MinChunkSize) // 3 chunks
			_, err := a.uploadMsgs(mut(msgs))
			expectErr(t, err, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_CHUNK_SEQUENCE)
			assertNoUploadLeftovers(t, e, a, root)
		})
	}
	select {
	case ev := <-sa.events:
		if ev.GetFileAdded() != nil {
			t.Fatal("FileAdded after failed upload")
		}
	default:
	}
}

func TestFileDuplicateID(t *testing.T) {
	e := newEnv(t, "")
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	_, msgs := a.fileMsgs(1, "f", []byte("one"), 1024)
	if _, err := a.uploadMsgs(msgs); err != nil {
		t.Fatal(err)
	}
	_, err := a.uploadMsgs(msgs)
	expectErr(t, err, codes.AlreadyExists, bufferv1.ErrorReason_ERROR_REASON_FILE_ALREADY_EXISTS)
	// an id that is still being uploaded is taken as well
	_, msgs = a.fileMsgs(1, "f", []byte("two"), 1024)
	st, err := e.files.Upload(a.ctx())
	if err != nil {
		t.Fatal(err)
	}
	st.Send(msgs[0])
	a.waitUsed(2 * store.MinFileCost) // one stored, one reserved
	_, err = a.uploadMsgs(msgs)
	expectErr(t, err, codes.AlreadyExists, bufferv1.ErrorReason_ERROR_REASON_FILE_ALREADY_EXISTS)
	st.Send(msgs[1])
	if _, err := st.CloseAndRecv(); err != nil {
		t.Fatal(err)
	}
	if r := a.mustList(); len(r.Files) != 2 || r.UsedBytes != 2*store.MinFileCost {
		t.Fatalf("list %v", r)
	}
}

func TestFileQuota(t *testing.T) {
	e := newEnv(t, configJSON(`"limits":{"login_attempts_per_minute":1000,"max_file_mb":1,"files_quota_mb":1}`, "family", familyPW, "work", workPW))
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	first := a.upload("a", make([]byte, 600<<10))
	_, msgs := a.fileMsgs(1, "b", make([]byte, 600<<10), e2e.DefaultChunkSize)
	_, err := a.uploadMsgs(msgs)
	expectErr(t, err, codes.ResourceExhausted, bufferv1.ErrorReason_ERROR_REASON_FILES_QUOTA_EXCEEDED)
	md := apierr.MetadataOf(err)
	if md["quota_bytes"] != "1048576" || md["used_bytes"] != "614416" { // ciphertext: + one tag
		t.Fatalf("metadata %v", md)
	}
	// quotas are per namespace
	w := e.member("work", workPW, "W")
	w.bootstrap()
	w.upload("w", make([]byte, 600<<10))
	// deleting frees the space; the exact remainder (ciphertext) fits
	if _, err := e.files.DeleteFile(a.ctx(), &bufferv1.DeleteFileRequest{FileId: first.Header.FileId}); err != nil {
		t.Fatal(err)
	}
	if _, err := a.uploadMsgs(msgs); err != nil {
		t.Fatal(err)
	}
	a.upload("rest", make([]byte, mib-600<<10-2*16))
	_, msgs = a.fileMsgs(1, "one more", []byte{1}, 1024)
	_, err = a.uploadMsgs(msgs)
	expectErr(t, err, codes.ResourceExhausted, bufferv1.ErrorReason_ERROR_REASON_FILES_QUOTA_EXCEEDED)
	// empty files are charged MinFileCost too
	_, msgs = a.fileMsgs(1, "empty", nil, 1024)
	_, err = a.uploadMsgs(msgs)
	expectErr(t, err, codes.ResourceExhausted, bufferv1.ErrorReason_ERROR_REASON_FILES_QUOTA_EXCEEDED)
	if r := a.mustList(); r.UsedBytes != mib || r.QuotaBytes != mib {
		t.Fatalf("used %d quota %d", r.UsedBytes, r.QuotaBytes)
	}
	// lowering the quota blocks new uploads but evicts nothing
	e.srv.ApplyConfig(context.Background(), mustConfig(t, configJSON(`"limits":{"login_attempts_per_minute":1000,"max_file_mb":1,"files_quota_mb":1,"file_ttl_hours":1}`, "family", familyPW, "work", workPW)))
	if r := a.mustList(); len(r.Files) != 2 {
		t.Fatalf("files %d", len(r.Files))
	}
}

func TestFileQuotaConcurrentReservations(t *testing.T) {
	root := filepath.Join(t.TempDir(), "files")
	// resume disabled: a broken upload releases everything at once
	e := newEnv(t, configJSON(`"limits":{"login_attempts_per_minute":1000,"max_file_mb":1,"files_quota_mb":1,"upload_resume_hours":0}`, "family", familyPW), withBlobRoot(t, root))
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	// upload 1 is in flight: header + first chunk, stream kept open
	_, msgs1 := a.fileMsgs(1, "one", make([]byte, 600<<10), 100<<10)
	ctx, cancel := context.WithCancel(metadata.AppendToOutgoingContext(context.Background(), "authorization", "Bearer "+a.tokens.AccessToken))
	st, err := e.files.Upload(ctx)
	if err != nil {
		t.Fatal(err)
	}
	st.Send(msgs1[0])
	st.Send(msgs1[1])
	a.waitUsed(600<<10 + 6*16)
	// upload 2 does not fit next to the reservation
	_, msgs2 := a.fileMsgs(1, "two", make([]byte, 600<<10), e2e.DefaultChunkSize)
	_, err = a.uploadMsgs(msgs2)
	expectErr(t, err, codes.ResourceExhausted, bufferv1.ErrorReason_ERROR_REASON_FILES_QUOTA_EXCEEDED)
	if apierr.MetadataOf(err)["used_bytes"] != "614496" {
		t.Fatal(apierr.MetadataOf(err))
	}
	// the client dies: the reservation and temp blob are released
	cancel()
	assertNoUploadLeftovers(t, e, a, root)
	if _, err := a.uploadMsgs(msgs2); err != nil {
		t.Fatal(err)
	}
	// racing uploads: at most one of several 600 KiB uploads fits
	if _, err := e.files.DeleteFile(a.ctx(), &bufferv1.DeleteFileRequest{FileId: msgs2[0].GetHeader().FileId}); err != nil {
		t.Fatal(err)
	}
	errs := make(chan error, 6)
	for range 6 {
		_, msgs := a.fileMsgs(1, "race", make([]byte, 600<<10), 100<<10)
		go func() { _, err := a.uploadMsgs(msgs); errs <- err }()
	}
	ok := 0
	for range 6 {
		if err := <-errs; err == nil {
			ok++
		} else {
			expectErr(t, err, codes.ResourceExhausted, bufferv1.ErrorReason_ERROR_REASON_FILES_QUOTA_EXCEEDED)
		}
	}
	if ok != 1 {
		t.Fatalf("%d concurrent uploads succeeded", ok)
	}
	a.waitUsed(600<<10 + 6*16)
}

func TestFileUploadIdleTimeout(t *testing.T) {
	root := filepath.Join(t.TempDir(), "files")
	e := newEnv(t, configJSON(`"limits":{"login_attempts_per_minute":1000,"upload_resume_hours":0}`, "family", familyPW), withBlobRoot(t, root), func(o *Options) { o.PushIdleTimeout = 100 * time.Millisecond })
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	_, msgs := a.fileMsgs(1, "f", randBytes(2*MinChunkSize+300), MinChunkSize)
	st, err := e.files.Upload(a.ctx())
	if err != nil {
		t.Fatal(err)
	}
	st.Send(msgs[0])
	st.Send(msgs[1])
	time.Sleep(300 * time.Millisecond)
	_, err = st.CloseAndRecv()
	expectErr(t, err, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_CHUNK_SEQUENCE)
	assertNoUploadLeftovers(t, e, a, root)
}

func TestFileTTL(t *testing.T) {
	clock := newFakeClock()
	e := newEnv(t, "", func(o *Options) { o.Now = clock.Now })
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	sa := a.subscribe(&bufferv1.SubscribeRequest{})
	sa.next(t)
	old := a.upload("old", []byte("old"))
	clock.Add(time.Hour)
	fresh := a.upload("fresh", []byte("fresh"))
	clock.Add(167*time.Hour - time.Second)
	e.srv.Sweep(context.Background())
	if r := a.mustList(); len(r.Files) != 2 {
		t.Fatalf("expired too early: %d", len(r.Files))
	}
	clock.Add(time.Second) // old: expires_at == now
	r := a.mustList()
	if len(r.Files) != 1 || r.Files[0].Header.FileId != fresh.Header.FileId || r.UsedBytes != store.MinFileCost {
		t.Fatalf("expired file listed: %v", r)
	}
	_, _, err := a.download(old.Header.FileId, 0)
	expectErr(t, err, codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_FILE_NOT_FOUND)
	if ids, _ := e.blobs.List("family"); len(ids) != 2 {
		t.Fatal("blob removed before the janitor ran")
	}
	e.srv.Sweep(context.Background())
	ev := sa.waitFor(t, "ttl", func(ev *bufferv1.Event) bool { return ev.GetFileDeleted() != nil }).GetFileDeleted()
	if ev.FileId != old.Header.FileId || ev.Reason != bufferv1.FileDeletedReason_FILE_DELETED_REASON_TTL || ev.DeletedByDeviceId != "" {
		t.Fatalf("FileDeleted %v", ev)
	}
	if ids, _ := e.blobs.List("family"); len(ids) != 1 || ids[0] != fresh.Header.FileId {
		t.Fatalf("blobs %v", ids)
	}
	// expires_at follows the current config
	e.srv.ApplyConfig(context.Background(), mustConfig(t, configJSON(`"limits":{"login_attempts_per_minute":1000,"file_ttl_hours":500}`, "family", familyPW, "work", workPW)))
	f := a.mustList().Files[0]
	if f.ExpiresAt.AsTime().Sub(f.ReceivedAt.AsTime()) != 500*time.Hour {
		t.Fatalf("expires_at %v", f.ExpiresAt.AsTime())
	}
}

func TestFilesNamespaceRemoved(t *testing.T) {
	clock := newFakeClock()
	e := newEnv(t, "", func(o *Options) { o.Now = clock.Now })
	w := e.member("work", workPW, "W")
	w.bootstrap()
	w.upload("w", []byte("work file"))
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	a.upload("a", []byte("family file"))
	e.srv.ApplyConfig(context.Background(), mustConfig(t, configJSON(`"limits":{"file_ttl_hours":1000}`, "family", familyPW)))
	e.srv.Sweep(context.Background())
	clock.Add(169 * time.Hour) // clip TTL: namespace data is purged
	e.srv.Sweep(context.Background())
	if ids, _ := e.blobs.List("work"); len(ids) != 0 {
		t.Fatalf("blobs of removed namespace kept: %v", ids)
	}
	if nss, _ := e.blobs.Namespaces(); len(nss) != 1 || nss[0] != "family" {
		t.Fatalf("blob namespaces %v", nss)
	}
	if _, used, _ := e.store.FilesUsage("work", time.Time{}); used != 0 {
		t.Fatal("metadata kept")
	}
	if !strings.Contains(e.logs.String(), "NAMESPACE_REMOVED") {
		t.Fatal("namespace-removed file deletion not logged")
	}
	if r := a.mustList(); len(r.Files) != 1 {
		t.Fatal("other namespace affected")
	}
}

func TestFileRestartPersistenceAndReconcile(t *testing.T) {
	dir := t.TempDir()
	dbPath, root := filepath.Join(dir, "buffer.db"), filepath.Join(dir, "files")
	withBolt := func(o *Options) {
		s, err := bolt.Open(dbPath)
		if err != nil {
			t.Fatal(err)
		}
		o.Store = s
	}
	e := newEnv(t, "", withBolt, withBlobRoot(t, root))
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	plain := randBytes(2*mib + 5)
	f := a.upload("persist.bin", plain)
	gone := a.upload("gone.bin", []byte("blob will vanish"))
	// a crash leaves: a half-written temp upload, a committed blob without
	// metadata, and metadata whose blob vanished
	// (written directly: an upload this process still holds open could not
	// be removed on Windows, a crashed process holds none)
	os.WriteFile(filepath.Join(root, ".tmp", "upload-crashed"), []byte("half"), 0o600)
	orphan := newUUIDv7()
	u2, _ := e.blobs.Create("family", orphan, blobstore.Hint{})
	u2.Write([]byte("orphan"))
	u2.Commit()
	os.Remove(filepath.Join(root, "family", gone.Header.FileId))
	e.store.Close()

	e2 := newEnv(t, "", withBolt, withBlobRoot(t, root))
	a.e = e2
	if _, err := a.loginErr(); err != nil {
		t.Fatal(err)
	}
	r := a.mustList()
	if len(r.Files) != 1 || !proto.Equal(r.Files[0].Header, f.Header) || !r.Files[0].ReceivedAt.AsTime().Equal(f.ReceivedAt.AsTime()) {
		t.Fatalf("after restart %v", r)
	}
	if got, _ := a.decryptDownload(f.Header.FileId, 1); !bytes.Equal(got, plain[mib:]) {
		t.Fatal("content changed across restart")
	}
	if ids, _ := e2.blobs.List("family"); len(ids) != 1 {
		t.Fatalf("orphans kept: %v", ids)
	}
	if es, _ := os.ReadDir(filepath.Join(root, ".tmp")); len(es) != 0 {
		t.Fatal("temp upload kept")
	}
	e2.store.Close()
}

func TestFileNoPlaintextOnDisk(t *testing.T) {
	dir := t.TempDir()
	e := newEnv(t, "", func(o *Options) {
		s, err := bolt.Open(filepath.Join(dir, "buffer.db"))
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { s.Close() })
		o.Store = s
	}, withBlobRoot(t, filepath.Join(dir, "files")))
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	name := "quarterly-secret-report-zebra.pdf"
	content := bytes.Repeat([]byte("TOP-SECRET-CONTENT-MARKER "), 50_000)
	a.upload(name, content)
	filepath.WalkDir(dir, func(p string, d fs.DirEntry, err error) error {
		if err != nil {
			t.Fatal(err)
		}
		if strings.Contains(p, "zebra") {
			t.Fatalf("file name in path %s", p)
		}
		if d.IsDir() {
			return nil
		}
		b, err := os.ReadFile(p)
		if err != nil {
			t.Fatal(err)
		}
		if bytes.Contains(b, []byte("zebra")) || bytes.Contains(b, []byte("TOP-SECRET")) || bytes.Contains(b, []byte("application/pdf")) {
			t.Fatalf("plaintext in %s", p)
		}
		return nil
	})
}

// failingPutFile makes metadata writes fail.
type failingPutFile struct{ store.Store }

func (failingPutFile) PutFile(store.FileMeta) error { return errors.New("disk full") }

func TestFileCommitFailures(t *testing.T) {
	root := filepath.Join(t.TempDir(), "files")
	e := newEnv(t, "", withBlobRoot(t, root), func(o *Options) { o.Store = failingPutFile{o.Store} })
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	_, msgs := a.fileMsgs(1, "f", []byte("data"), 1024)
	_, err := a.uploadMsgs(msgs)
	expectErr(t, err, codes.Internal, bufferv1.ErrorReason_ERROR_REASON_INTERNAL)
	if ids, _ := e.blobs.List("family"); len(ids) != 0 {
		t.Fatalf("blob kept after failed metadata write: %v", ids)
	}
	a.waitUsed(0)
	if !strings.Contains(e.logs.String(), "disk full") {
		t.Fatal("internal error not logged")
	}
}

func TestFileCommitOverStaleBlob(t *testing.T) {
	e := newEnv(t, "")
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	_, msgs := a.fileMsgs(1, "f", []byte("data"), 1024)
	id := msgs[0].GetHeader().FileId
	u, _ := e.blobs.Create("family", id, blobstore.Hint{}) // e.g. left by a crash, not yet reconciled
	u.Write([]byte("stale"))
	u.Commit()
	_, err := a.uploadMsgs(msgs)
	expectErr(t, err, codes.AlreadyExists, bufferv1.ErrorReason_ERROR_REASON_FILE_ALREADY_EXISTS)
	a.waitUsed(0)
}

func TestFileCountLimit(t *testing.T) {
	e := newEnv(t, "")
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	now := time.Now()
	for i := range MaxFilesPerNamespace - 1 {
		m := store.FileMeta{Namespace: "family", ID: newUUIDv7() + itoa(i), ChunkCount: 1, ReceivedAt: now}
		if err := e.store.PutFile(m); err != nil {
			t.Fatal(err)
		}
	}
	h, _ := a.fileMsgs(1, "last", nil, 1024)
	u, err := e.srv.reserveFile(context.Background(), Principal{Namespace: "family", DeviceID: a.id}, h)
	if err != nil {
		t.Fatal(err)
	}
	defer e.srv.removeUpload(u)
	h, _ = a.fileMsgs(1, "one too many", nil, 1024)
	_, err = e.srv.reserveFile(context.Background(), Principal{Namespace: "family", DeviceID: a.id}, h)
	expectErr(t, err, codes.ResourceExhausted, bufferv1.ErrorReason_ERROR_REASON_FILES_QUOTA_EXCEEDED)
	if apierr.MetadataOf(err)["max_files"] != itoa(MaxFilesPerNamespace) {
		t.Fatal(apierr.MetadataOf(err))
	}
}
