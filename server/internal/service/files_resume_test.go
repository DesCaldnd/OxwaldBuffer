package service

import (
	"bytes"
	"context"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/metadata"
	"google.golang.org/grpc/status"
	"google.golang.org/protobuf/proto"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/apierr"
	"buffer/server/internal/blobstore"
	"buffer/server/internal/store"
	"buffer/server/internal/store/bolt"
	"buffer/server/pkg/e2e"
)

// Resumable uploads (CONTRACT.md §13.8) and file signatures (§13.3).

const resumeChunk = MinChunkSize

// resumeFile is a 4-chunk test file.
func (m *member) resumeFile(name string) (*bufferv1.FileHeader, []*bufferv1.UploadRequest, []byte) {
	m.t.Helper()
	plain := randBytes(3*resumeChunk + 100)
	ns, _ := m.e.store.GetNamespace(m.ns)
	h, msgs := m.fileMsgs(ns.CurrentEpoch, name, plain, resumeChunk)
	return h, msgs, plain
}

// breakUpload sends msgs over an upload stream and then cancels it without
// half-close (a broken stream), waiting until the server has suspended the
// partial upload with next chunks.
func (m *member) breakUpload(msgs []*bufferv1.UploadRequest, id string, next uint32) {
	m.t.Helper()
	ctx, cancel := context.WithCancel(metadata.AppendToOutgoingContext(context.Background(), "authorization", "Bearer "+m.tokens.AccessToken))
	st, err := m.e.files.Upload(ctx)
	if err != nil {
		m.t.Fatal(err)
	}
	for _, msg := range msgs {
		if err := st.Send(msg); err != nil {
			m.t.Fatal(err)
		}
	}
	m.e.waitUpload(m.ns, id, func(u *upload) bool { return u.active && u.next == next })
	cancel()
	m.e.waitUpload(m.ns, id, func(u *upload) bool { return !u.active })
	if u := m.e.uploadState(m.ns, id); u == nil || u.next != next {
		m.t.Fatalf("partial upload %+v, want next %d", u, next)
	}
}

// uploadState snapshots the upload entry of (ns, id) (nil if none).
func (e *env) uploadState(ns, id string) *upload {
	e.srv.mu.Lock()
	defer e.srv.mu.Unlock()
	u := e.srv.uploads[uploadKey(ns, id)]
	if u == nil {
		return nil
	}
	c := *u
	return &c
}

// waitUpload polls until the upload entry of (ns, id) satisfies cond.
func (e *env) waitUpload(ns, id string, cond func(*upload) bool) {
	e.t.Helper()
	deadline := time.Now().Add(5 * time.Second)
	for {
		if u := e.uploadState(ns, id); u != nil && cond(u) {
			return
		}
		if time.Now().After(deadline) {
			e.t.Fatalf("upload %s: condition not reached (%+v)", id, e.uploadState(ns, id))
		}
		time.Sleep(5 * time.Millisecond)
	}
}

func resumeMsg(id string, from uint32) *bufferv1.UploadRequest {
	return &bufferv1.UploadRequest{Msg: &bufferv1.UploadRequest_Resume{Resume: &bufferv1.UploadResume{FileId: id, FromChunk: from}}}
}

func uploadSigMsg(sig []byte) *bufferv1.UploadRequest {
	return &bufferv1.UploadRequest{Msg: &bufferv1.UploadRequest_Signature{Signature: &bufferv1.ContentSignature{Signature: sig}}}
}

func (m *member) uploadStatus(id string) (*bufferv1.GetUploadStatusResponse, error) {
	return m.e.files.GetUploadStatus(m.ctx(), &bufferv1.GetUploadStatusRequest{FileId: id})
}

func resumeCfg(extra string) string {
	return configJSON(`"limits":{"login_attempts_per_minute":1000`+extra+`}`, "family", familyPW, "work", workPW)
}

func TestCancelActiveUploadDoesNotDeleteCommittedFile(t *testing.T) {
	e := newEnv(t, resumeCfg(""), withBlobRoot(t, filepath.Join(t.TempDir(), "files")))
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	h, msgs, _ := a.resumeFile("cancel.bin")
	stream, err := e.files.Upload(a.ctx())
	if err != nil {
		t.Fatal(err)
	}
	for _, message := range msgs[:2] {
		if err := stream.Send(message); err != nil {
			t.Fatal(err)
		}
	}
	e.waitUpload(a.ns, h.FileId, func(u *upload) bool { return u.active && u.next == 1 })
	request := &bufferv1.DeleteFileRequest{FileId: h.FileId, PartialUploadOnly: true}
	if _, err := e.files.DeleteFile(a.ctx(), request); err != nil {
		t.Fatal(err)
	}
	if _, err := stream.CloseAndRecv(); status.Code(err) != codes.Canceled {
		t.Fatalf("canceled upload returned %v", err)
	}
	a.waitUsed(0)
	if _, err := a.uploadMsgs(msgs); err != nil {
		t.Fatal(err)
	}
	if _, err := e.files.DeleteFile(a.ctx(), request); err != nil {
		t.Fatal(err)
	}
	if r := a.mustList(); len(r.Files) != 1 || r.Files[0].GetHeader().GetFileId() != h.FileId {
		t.Fatalf("partial cancellation removed a committed file: %+v", r)
	}
}

func TestFileResumeAfterBrokenStream(t *testing.T) {
	clock := newFakeClock()
	root := filepath.Join(t.TempDir(), "files")
	e := newEnv(t, resumeCfg(""), withBlobRoot(t, root), func(o *Options) { o.Now = clock.Now })
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	sa := a.subscribe(&bufferv1.SubscribeRequest{})
	sa.next(t)
	h, msgs, plain := a.resumeFile("resume.bin")
	id := h.FileId
	cost := store.FileCost(h.PlaintextSize, h.ChunkCount)

	// header + 2 chunks, then the connection breaks
	a.breakUpload(msgs[:3], id, 2)
	a.waitUsed(cost) // the partial keeps its full reservation
	if r := a.mustList(); len(r.Files) != 0 {
		t.Fatal("partial upload listed")
	}
	st, err := a.uploadStatus(id)
	if err != nil {
		t.Fatal(err)
	}
	if st.State != bufferv1.UploadState_UPLOAD_STATE_PARTIAL || st.NextChunk != 2 || !proto.Equal(st.Header, h) || st.File != nil ||
		!st.ExpiresAt.AsTime().Equal(clock.Now().Add(24*time.Hour)) {
		t.Fatalf("status %v", st)
	}
	// the durable partial holds exactly the 2 complete chunks
	p, err := e.blobs.(blobstore.Resumable).StatPartial("family", id)
	if err != nil || p.Size != 2*(resumeChunk+e2e.TagSize) {
		t.Fatalf("partial %+v %v", p, err)
	}

	// wrong offset
	_, err = a.uploadMsgs(append([]*bufferv1.UploadRequest{resumeMsg(id, 1)}, msgs[2:]...))
	expectErr(t, err, codes.FailedPrecondition, bufferv1.ErrorReason_ERROR_REASON_UPLOAD_OFFSET_MISMATCH)
	if apierr.MetadataOf(err)["next_chunk"] != "2" {
		t.Fatal(apierr.MetadataOf(err))
	}
	// a rejected resume leaves the partial intact
	if st, _ := a.uploadStatus(id); st.GetNextChunk() != 2 {
		t.Fatalf("status after mismatch %v", st)
	}

	// resume continues, activity refreshes the window
	clock.Add(time.Hour)
	a.breakUpload([]*bufferv1.UploadRequest{resumeMsg(id, 2), msgs[3]}, id, 3)
	if st, _ := a.uploadStatus(id); !st.ExpiresAt.AsTime().Equal(clock.Now().Add(24 * time.Hour)) {
		t.Fatalf("expires_at not refreshed: %v", st.ExpiresAt.AsTime())
	}
	resp, err := a.uploadMsgs([]*bufferv1.UploadRequest{resumeMsg(id, 3), msgs[4]})
	if err != nil {
		t.Fatal(err)
	}
	if !proto.Equal(resp.File.Header, h) || resp.File.Signed {
		t.Fatalf("file %v", resp.File)
	}
	if ev := sa.next(t); ev.GetFileAdded().GetFile().GetHeader().GetFileId() != id {
		t.Fatalf("event %v", ev)
	}
	if got, _ := a.decryptDownload(id, 0); !bytes.Equal(got, plain) {
		t.Fatal("content differs")
	}
	a.waitUsed(cost)
	if e.uploadState("family", id) != nil {
		t.Fatal("upload entry kept after commit")
	}
	if ps, _ := e.blobs.(blobstore.Resumable).Partials(); len(ps) != 0 {
		t.Fatalf("partials left: %v", ps)
	}

	// status of a committed upload (lost UploadResponse)
	st, err = a.uploadStatus(id)
	if err != nil || st.State != bufferv1.UploadState_UPLOAD_STATE_COMMITTED || st.NextChunk != h.ChunkCount ||
		st.File.GetHeader().GetFileId() != id || !proto.Equal(st.Header, h) {
		t.Fatalf("committed status %v %v", st, err)
	}
	_, err = a.uploadMsgs([]*bufferv1.UploadRequest{resumeMsg(id, 4)})
	expectErr(t, err, codes.AlreadyExists, bufferv1.ErrorReason_ERROR_REASON_FILE_ALREADY_EXISTS)
}

func TestFileResumeNotFound(t *testing.T) {
	e := newEnv(t, resumeCfg(""))
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	b := e.member("family", familyPW, "B")
	b.login()
	w := e.member("work", workPW, "W")
	w.bootstrap()
	h, msgs, _ := a.resumeFile("x")
	a.breakUpload(msgs[:2], h.FileId, 1)

	_, err := a.uploadStatus("bad")
	expectErr(t, err, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_ID)
	_, err = a.uploadMsgs([]*bufferv1.UploadRequest{resumeMsg("bad", 0)})
	expectErr(t, err, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_ID)
	for _, tc := range []struct {
		m  *member
		id string
	}{{a, newUUIDv7()}, {b, h.FileId}, {w, h.FileId}} {
		_, err := tc.m.uploadStatus(tc.id)
		expectErr(t, err, codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_UPLOAD_NOT_FOUND)
		_, err = tc.m.uploadMsgs([]*bufferv1.UploadRequest{resumeMsg(tc.id, 1), msgs[2]})
		expectErr(t, err, codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_UPLOAD_NOT_FOUND)
	}
	// someone else's committed file: not the caller's upload
	f := b.upload("b", []byte("b"))
	_, err = a.uploadStatus(f.Header.FileId)
	expectErr(t, err, codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_UPLOAD_NOT_FOUND)
	// a new upload cannot reuse the id of a kept partial
	_, err = a.uploadMsgs(msgs)
	expectErr(t, err, codes.AlreadyExists, bufferv1.ErrorReason_ERROR_REASON_FILE_ALREADY_EXISTS)
	// the first message must be a header or a resume
	_, err = a.uploadMsgs(msgs[1:])
	expectErr(t, err, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_FILE_HEADER)
}

func TestFileResumeConcurrentStream(t *testing.T) {
	e := newEnv(t, resumeCfg(""))
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	h, msgs, _ := a.resumeFile("x")
	id := h.FileId
	a.breakUpload(msgs[:2], id, 1)
	// first resume stream is open (active)
	st, err := e.files.Upload(a.ctx())
	if err != nil {
		t.Fatal(err)
	}
	if err := st.Send(resumeMsg(id, 1)); err != nil {
		t.Fatal(err)
	}
	e.waitUpload("family", id, func(u *upload) bool { return u.active })
	// the second one is rejected, also while the first is active
	_, err = a.uploadMsgs([]*bufferv1.UploadRequest{resumeMsg(id, 1)})
	expectErr(t, err, codes.FailedPrecondition, bufferv1.ErrorReason_ERROR_REASON_UPLOAD_OFFSET_MISMATCH)
	// and a status query shows the active upload's progress
	if s, err := a.uploadStatus(id); err != nil || s.State != bufferv1.UploadState_UPLOAD_STATE_PARTIAL {
		t.Fatalf("%v %v", s, err)
	}
	for _, m := range msgs[2:] {
		if err := st.Send(m); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := st.CloseAndRecv(); err != nil {
		t.Fatal(err)
	}
}

func TestFileResumeStaleEpoch(t *testing.T) {
	e := newEnv(t, resumeCfg(""))
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	h, msgs, _ := a.resumeFile("x")
	id := h.FileId
	a.breakUpload(msgs[:2], id, 1)
	// the key rotates while the partial is kept
	if _, err := e.keys.CreateEpoch(a.ctx(), &bufferv1.CreateEpochRequest{Epoch: 2, Reason: bufferv1.EpochReason_EPOCH_REASON_MANUAL}); err != nil {
		t.Fatal(err)
	}
	_, err := a.uploadMsgs(append([]*bufferv1.UploadRequest{resumeMsg(id, 1)}, msgs[2:]...))
	expectErr(t, err, codes.FailedPrecondition, bufferv1.ErrorReason_ERROR_REASON_STALE_EPOCH)
	_, err = a.uploadStatus(id)
	expectErr(t, err, codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_UPLOAD_NOT_FOUND)
	a.waitUsed(0)
	if ps, _ := e.blobs.(blobstore.Resumable).Partials(); len(ps) != 0 {
		t.Fatalf("partials left: %v", ps)
	}

	// rotation during an active resumed stream: rejected at commit
	h2, msgs2 := a.fileMsgs(2, "y", randBytes(2*resumeChunk), resumeChunk)
	a.breakUpload(msgs2[:2], h2.FileId, 1)
	st, err := e.files.Upload(a.ctx())
	if err != nil {
		t.Fatal(err)
	}
	for _, m := range append([]*bufferv1.UploadRequest{resumeMsg(h2.FileId, 1)}, msgs2[2:]...) {
		if err := st.Send(m); err != nil {
			t.Fatal(err)
		}
	}
	e.waitUpload("family", h2.FileId, func(u *upload) bool { return u.next == 2 })
	if _, err := e.keys.CreateEpoch(a.ctx(), &bufferv1.CreateEpochRequest{Epoch: 3, Reason: bufferv1.EpochReason_EPOCH_REASON_MANUAL}); err != nil {
		t.Fatal(err)
	}
	_, err = st.CloseAndRecv()
	expectErr(t, err, codes.FailedPrecondition, bufferv1.ErrorReason_ERROR_REASON_STALE_EPOCH)
	a.waitUsed(0)
	if ids, _ := e.blobs.List("family"); len(ids) != 0 {
		t.Fatalf("blobs left: %v", ids)
	}
}

func TestFileResumeValidationErrorDiscards(t *testing.T) {
	e := newEnv(t, resumeCfg(""))
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	h, msgs, _ := a.resumeFile("x")
	a.breakUpload(msgs[:2], h.FileId, 1)
	// chunk 3 instead of 1 → sequence error discards the partial
	_, err := a.uploadMsgs([]*bufferv1.UploadRequest{resumeMsg(h.FileId, 1), msgs[3]})
	expectErr(t, err, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_CHUNK_SEQUENCE)
	_, err = a.uploadStatus(h.FileId)
	expectErr(t, err, codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_UPLOAD_NOT_FOUND)
	a.waitUsed(0)
	// a clean half-close with missing chunks discards too (no partial)
	h2, msgs2, _ := a.resumeFile("y")
	_, err = a.uploadMsgs(msgs2[:2])
	expectErr(t, err, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_CHUNK_SEQUENCE)
	_, err = a.uploadStatus(h2.FileId)
	expectErr(t, err, codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_UPLOAD_NOT_FOUND)
	a.waitUsed(0)
}

func TestFileResumeExpiryAndDisable(t *testing.T) {
	clock := newFakeClock()
	var swept atomic.Int64
	e := newEnv(t, resumeCfg(`,"upload_resume_hours":2`), func(o *Options) {
		o.Now = clock.Now
		o.PartialUploadsSwept = func(n int) { swept.Add(int64(n)) }
	})
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	if r := a.login(); r.Limits.GetUploadResumeSeconds() != 7200 {
		t.Fatalf("upload_resume_seconds %d", r.Limits.GetUploadResumeSeconds())
	}
	h, msgs, _ := a.resumeFile("x")
	a.breakUpload(msgs[:2], h.FileId, 1)
	clock.Add(2*time.Hour - time.Second)
	e.srv.Sweep(context.Background())
	if _, err := a.uploadStatus(h.FileId); err != nil {
		t.Fatal(err)
	}
	clock.Add(time.Second)
	// expired but not yet swept: already unusable
	_, err := a.uploadStatus(h.FileId)
	expectErr(t, err, codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_UPLOAD_NOT_FOUND)
	a.waitUsed(0)
	e.srv.Sweep(context.Background())
	if ps, _ := e.blobs.(blobstore.Resumable).Partials(); len(ps) != 0 {
		t.Fatalf("partials left: %v", ps)
	}

	// the janitor removes expired partials
	h2, msgs2, _ := a.resumeFile("y")
	a.breakUpload(msgs2[:2], h2.FileId, 1)
	clock.Add(3 * time.Hour)
	e.srv.Sweep(context.Background())
	if e.uploadState("family", h2.FileId) != nil {
		t.Fatal("expired partial kept")
	}
	// the first one was already dropped when GetUploadStatus found it expired
	if n := swept.Load(); n != 1 {
		t.Fatalf("PartialUploadsSwept reported %d, want 1", n)
	}
	if ps, _ := e.blobs.(blobstore.Resumable).Partials(); len(ps) != 0 {
		t.Fatalf("partials left: %v", ps)
	}
	a.waitUsed(0)

	// setting upload_resume_hours to 0 disables resume and deletes partials
	h3, msgs3, _ := a.resumeFile("z")
	a.breakUpload(msgs3[:2], h3.FileId, 1)
	e.srv.ApplyConfig(context.Background(), mustConfig(t, resumeCfg(`,"upload_resume_hours":0`)))
	if r := a.login(); r.Limits.GetUploadResumeSeconds() != 0 {
		t.Fatalf("upload_resume_seconds %d", r.Limits.GetUploadResumeSeconds())
	}
	_, err = a.uploadMsgs([]*bufferv1.UploadRequest{resumeMsg(h3.FileId, 1)})
	expectErr(t, err, codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_UPLOAD_NOT_FOUND)
	e.srv.Sweep(context.Background())
	if ps, _ := e.blobs.(blobstore.Resumable).Partials(); len(ps) != 0 {
		t.Fatalf("partials left: %v", ps)
	}
	a.waitUsed(0)
	// with resume disabled a broken upload is discarded
	h4, msgs4, _ := a.resumeFile("w")
	ctx, cancel := context.WithCancel(metadata.AppendToOutgoingContext(context.Background(), "authorization", "Bearer "+a.tokens.AccessToken))
	st, _ := e.files.Upload(ctx)
	st.Send(msgs4[0])
	e.waitUpload("family", h4.FileId, func(u *upload) bool { return !u.resumable })
	cancel()
	a.waitUsed(0)
	if ps, _ := e.blobs.(blobstore.Resumable).Partials(); len(ps) != 0 {
		t.Fatalf("partials kept with resume disabled: %v", ps)
	}
}

func TestFileResumeRevokeAndNamespaceRemoval(t *testing.T) {
	e := newEnv(t, resumeCfg(""))
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	b := e.member("family", familyPW, "B")
	b.login()
	w := e.member("work", workPW, "W")
	w.bootstrap()
	hb, msgsB := b.fileMsgs(1, "b", randBytes(2*resumeChunk), resumeChunk)
	b.breakUpload(msgsB[:2], hb.FileId, 1)
	ha, msgsA, _ := a.resumeFile("a")
	a.breakUpload(msgsA[:2], ha.FileId, 1)
	if _, err := e.keys.RevokeDevice(a.ctx(), &bufferv1.RevokeDeviceRequest{DeviceId: b.id}); err != nil {
		t.Fatal(err)
	}
	if e.uploadState("family", hb.FileId) != nil {
		t.Fatal("revoked device's partial kept")
	}
	if e.uploadState("family", ha.FileId) == nil {
		t.Fatal("other device's partial removed")
	}
	a.waitUsed(store.FileCost(ha.PlaintextSize, ha.ChunkCount))

	hw, msgsW, _ := w.resumeFile("w")
	w.breakUpload(msgsW[:2], hw.FileId, 1)
	e.srv.ApplyConfig(context.Background(), mustConfig(t, configJSON(`"limits":{"login_attempts_per_minute":1000}`, "family", familyPW)))
	e.srv.Sweep(context.Background())
	if e.uploadState("work", hw.FileId) != nil {
		t.Fatal("removed namespace's partial kept")
	}
	ps, _ := e.blobs.(blobstore.Resumable).Partials()
	if len(ps) != 1 || ps[0].ID != ha.FileId {
		t.Fatalf("partials %v", ps)
	}
}

func TestFileResumeRevokedWhileActive(t *testing.T) {
	e := newEnv(t, resumeCfg(""))
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	b := e.member("family", familyPW, "B")
	b.login()
	h, msgs := b.fileMsgs(1, "b", randBytes(3*resumeChunk), resumeChunk)
	ctx, cancel := context.WithCancel(metadata.AppendToOutgoingContext(context.Background(), "authorization", "Bearer "+b.tokens.AccessToken))
	defer cancel()
	st, _ := e.files.Upload(ctx)
	st.Send(msgs[0])
	st.Send(msgs[1])
	e.waitUpload("family", h.FileId, func(u *upload) bool { return u.next == 1 })
	if _, err := e.keys.RevokeDevice(a.ctx(), &bufferv1.RevokeDeviceRequest{DeviceId: b.id}); err != nil {
		t.Fatal(err)
	}
	if _, err := st.CloseAndRecv(); status.Code(err) != codes.PermissionDenied {
		t.Fatalf("revoked upload returned %v", err)
	}
	a.waitUsed(0)
	if ps, _ := e.blobs.(blobstore.Resumable).Partials(); len(ps) != 0 {
		t.Fatalf("partials left: %v", ps)
	}
}

func TestFileResumeAcrossRestart(t *testing.T) {
	dir := t.TempDir()
	dbPath, root := filepath.Join(dir, "buffer.db"), filepath.Join(dir, "files")
	withBolt := func(o *Options) {
		s, err := bolt.Open(dbPath)
		if err != nil {
			t.Fatal(err)
		}
		o.Store = s
	}
	e := newEnv(t, resumeCfg(""), withBolt, withBlobRoot(t, root))
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	h, msgs, plain := a.resumeFile("restart.bin")
	a.breakUpload(msgs[:3], h.FileId, 2)
	h2, msgs2, _ := a.resumeFile("expired.bin")
	a.breakUpload(msgs2[:2], h2.FileId, 1)
	// a crash in the middle of chunk 2 leaves a partly written chunk
	f, err := os.OpenFile(filepath.Join(root, ".partial", "family", h.FileId), os.O_WRONLY|os.O_APPEND, 0)
	if err != nil {
		t.Fatal(err)
	}
	f.Write([]byte("torn chunk"))
	f.Close()
	e.store.Close()

	clock := newFakeClock()
	e2 := newEnv(t, resumeCfg(""), withBolt, withBlobRoot(t, root), func(o *Options) { o.Now = clock.Now })
	a.e = e2
	a.login()
	a.waitUsed(store.FileCost(h.PlaintextSize, h.ChunkCount) + store.FileCost(h2.PlaintextSize, h2.ChunkCount))
	st, err := a.uploadStatus(h.FileId)
	if err != nil || st.NextChunk != 2 || !proto.Equal(st.Header, h) {
		t.Fatalf("status after restart %v %v", st, err)
	}
	if p, _ := e2.blobs.(blobstore.Resumable).StatPartial("family", h.FileId); p.Size != 2*(resumeChunk+e2e.TagSize) {
		t.Fatalf("partial not truncated: %d", p.Size)
	}
	if _, err := a.uploadMsgs(append([]*bufferv1.UploadRequest{resumeMsg(h.FileId, 2)}, msgs[3:]...)); err != nil {
		t.Fatal(err)
	}
	if got, _ := a.decryptDownload(h.FileId, 0); !bytes.Equal(got, plain) {
		t.Fatal("content differs")
	}
	e2.store.Close()

	// a restart after the window removes the partial
	clock.Add(25 * time.Hour)
	e3 := newEnv(t, resumeCfg(""), withBolt, withBlobRoot(t, root), func(o *Options) { o.Now = clock.Now })
	a.e = e3
	a.login()
	_, err = a.uploadStatus(h2.FileId)
	expectErr(t, err, codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_UPLOAD_NOT_FOUND)
	if ps, _ := e3.blobs.(blobstore.Resumable).Partials(); len(ps) != 0 {
		t.Fatalf("partials left: %v", ps)
	}
	a.waitUsed(store.FileCost(h.PlaintextSize, h.ChunkCount))
	e3.store.Close()
}

func TestFileResumeStorageFullKeepsPartial(t *testing.T) {
	primary := filepath.Join(t.TempDir(), "primary")
	ff := &tierFree{free: map[string]uint64{}}
	ff.set(primary, 1<<40)
	e := newEnv(t, resumeCfg(""), withTiers(t, primary, filepath.Join(t.TempDir(), "bulk"), ff))
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	h, msgs, _ := a.resumeFile("x")
	a.breakUpload(msgs[:2], h.FileId, 1)
	ff.set(primary, 0)
	_, err := a.uploadMsgs(append([]*bufferv1.UploadRequest{resumeMsg(h.FileId, 1)}, msgs[2:]...))
	expectErr(t, err, codes.ResourceExhausted, bufferv1.ErrorReason_ERROR_REASON_STORAGE_FULL)
	ff.set(primary, 1<<40)
	if _, err := a.uploadMsgs(append([]*bufferv1.UploadRequest{resumeMsg(h.FileId, 1)}, msgs[2:]...)); err != nil {
		t.Fatal(err)
	}
}

func TestFileSignature(t *testing.T) {
	e := newEnv(t, "")
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	sig := bytes.Repeat([]byte{7}, e2e.SignatureSize)
	h, msgs, plain := a.resumeFile("signed")
	resp, err := a.uploadMsgs(append(msgs, uploadSigMsg(sig)))
	if err != nil {
		t.Fatal(err)
	}
	if !resp.File.Signed {
		t.Fatal("not signed")
	}
	if r := a.mustList(); !r.Files[0].Signed {
		t.Fatal("list: not signed")
	}
	download := func(include bool, from uint32) (got []byte, trailer []byte) {
		st, err := e.files.Download(a.ctx(), &bufferv1.DownloadRequest{FileId: h.FileId, FromChunk: from, IncludeSignature: include})
		if err != nil {
			t.Fatal(err)
		}
		for {
			r, err := st.Recv()
			if err != nil {
				return got, trailer
			}
			switch {
			case r.GetSignature() != nil:
				trailer = r.GetSignature().Signature
			case r.GetChunk() != nil:
				if trailer != nil {
					t.Fatal("chunk after signature")
				}
				got = append(got, r.GetChunk().Ciphertext...)
			}
		}
	}
	if ct, tr := download(true, 0); !bytes.Equal(tr, sig) || len(ct) != int(ciphertextSize(uint64(len(plain)), h.ChunkCount)) {
		t.Fatalf("signature %x", tr)
	}
	if _, tr := download(false, 0); tr != nil {
		t.Fatal("signature sent without include_signature")
	}
	if _, tr := download(true, 3); !bytes.Equal(tr, sig) {
		t.Fatal("signature missing on resumed download")
	}
	// unsigned file: no trailer
	u := a.upload("plain", []byte("x"))
	if u.Signed {
		t.Fatal("unsigned file marked signed")
	}

	_, msgs = a.fileMsgs(1, "bad", randBytes(10), resumeChunk)
	_, err = a.uploadMsgs(append(msgs, uploadSigMsg(sig[:63])))
	expectErr(t, err, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_SIGNATURE)
	if apierr.MetadataOf(err)["field"] != "signature" {
		t.Fatal(apierr.MetadataOf(err))
	}
	_, msgs, _ = a.resumeFile("early")
	_, err = a.uploadMsgs(append([]*bufferv1.UploadRequest{msgs[0], msgs[1], uploadSigMsg(sig)}, msgs[2:]...))
	expectErr(t, err, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_CHUNK_SEQUENCE)
	_, msgs = a.fileMsgs(1, "twice", randBytes(10), resumeChunk)
	_, err = a.uploadMsgs(append(msgs, uploadSigMsg(sig), uploadSigMsg(sig)))
	expectErr(t, err, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_CHUNK_SEQUENCE)
	a.waitUsed(store.FileCost(h.PlaintextSize, h.ChunkCount) + store.FileCost(1, 1))
}

func TestFileSignatureOnResume(t *testing.T) {
	e := newEnv(t, resumeCfg(""))
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	sig := bytes.Repeat([]byte{9}, e2e.SignatureSize)
	h, msgs, _ := a.resumeFile("x")
	// all chunks sent, but the stream broke before half-close
	a.breakUpload(msgs, h.FileId, h.ChunkCount)
	resp, err := a.uploadMsgs([]*bufferv1.UploadRequest{resumeMsg(h.FileId, h.ChunkCount), uploadSigMsg(sig)})
	if err != nil {
		t.Fatal(err)
	}
	if !resp.File.Signed {
		t.Fatal("not signed")
	}
	m, _ := e.store.GetFile("family", h.FileId)
	if !bytes.Equal(m.Signature, sig) {
		t.Fatal("signature not stored")
	}
}

func TestFileResumeReloadCleanup(t *testing.T) {
	dir := t.TempDir()
	dbPath, root := filepath.Join(dir, "buffer.db"), filepath.Join(dir, "files")
	withBolt := func(o *Options) {
		s, err := bolt.Open(dbPath)
		if err != nil {
			t.Fatal(err)
		}
		o.Store = s
	}
	e := newEnv(t, resumeCfg(""), withBolt, withBlobRoot(t, root))
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	b := e.member("family", familyPW, "B")
	b.login()
	w := e.member("work", workPW, "W")
	w.bootstrap()
	keep, msgsK, _ := a.resumeFile("keep")
	a.breakUpload(msgsK[:2], keep.FileId, 1)
	hb, msgsB := b.fileMsgs(1, "b", randBytes(2*resumeChunk), resumeChunk)
	b.breakUpload(msgsB[:2], hb.FileId, 1)
	hw, msgsW, _ := w.resumeFile("w")
	w.breakUpload(msgsW[:2], hw.FileId, 1)
	// b is revoked while the server is down (store updated directly)
	d, _ := e.store.GetDevice("family", b.id)
	d.Revoked = true
	if err := e.store.PutDevice(d); err != nil {
		t.Fatal(err)
	}
	// unreadable and inconsistent partial state
	rs := e.blobs.(blobstore.Resumable)
	junk := newUUIDv7()
	if u, err := rs.CreatePartial("family", junk, blobstore.Hint{}, []byte("not json")); err != nil {
		t.Fatal(err)
	} else if err := u.Suspend(0, nil); err != nil {
		t.Fatal(err)
	}
	other := newUUIDv7()
	meta, _ := encodePartialMeta(&upload{device: a.id, header: keep}, time.Now())
	if u, err := rs.CreatePartial("family", other, blobstore.Hint{}, meta); err != nil {
		t.Fatal(err)
	} else if err := u.Suspend(0, nil); err != nil {
		t.Fatal(err)
	}
	e.store.Close()

	// restart without the "work" namespace
	e2 := newEnv(t, configJSON(`"limits":{"login_attempts_per_minute":1000}`, "family", familyPW), withBolt, withBlobRoot(t, root))
	ps, _ := e2.blobs.(blobstore.Resumable).Partials()
	if len(ps) != 1 || ps[0].ID != keep.FileId {
		t.Fatalf("partials after reload: %v", ps)
	}
	for _, reason := range []string{"unreadable state", "inconsistent state", "namespace removed", "device revoked"} {
		if !strings.Contains(e2.logs.String(), reason) {
			t.Errorf("no %q removal logged", reason)
		}
	}
	e2.store.Close()
}

// The resume window comes from the namespace's effective limits
// (namespaces[i].limits.upload_resume_hours overrides the global value).
func TestFileResumePerNamespaceWindow(t *testing.T) {
	clock := newFakeClock()
	src := `{"limits":{"login_attempts_per_minute":1000,"upload_resume_hours":2},"namespaces":[` +
		fmt.Sprintf(`{"name":"family","password_hash":%q,"limits":{"upload_resume_hours":5}},`, hashFor(familyPW)) +
		fmt.Sprintf(`{"name":"work","password_hash":%q}]}`, hashFor(workPW))
	e := newEnv(t, src, func(o *Options) { o.Now = clock.Now })
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	w := e.member("work", workPW, "W")
	w.bootstrap()
	if r := a.login(); r.Limits.GetUploadResumeSeconds() != 5*3600 {
		t.Fatalf("family upload_resume_seconds %d", r.Limits.GetUploadResumeSeconds())
	}
	if r := w.login(); r.Limits.GetUploadResumeSeconds() != 2*3600 {
		t.Fatalf("work upload_resume_seconds %d", r.Limits.GetUploadResumeSeconds())
	}
	ha, msgsA, _ := a.resumeFile("a")
	a.breakUpload(msgsA[:2], ha.FileId, 1)
	hw, msgsW, _ := w.resumeFile("w")
	w.breakUpload(msgsW[:2], hw.FileId, 1)
	clock.Add(3 * time.Hour)
	e.srv.Sweep(context.Background())
	if e.uploadState("work", hw.FileId) != nil {
		t.Fatal("work partial kept past its 2 h window")
	}
	if e.uploadState("family", ha.FileId) == nil {
		t.Fatal("family partial removed within its 5 h window")
	}
	if _, err := a.uploadStatus(ha.FileId); err != nil {
		t.Fatal(err)
	}
	if b, n := e.srv.UploadReservations("family"); n != 1 || b != store.FileCost(ha.PlaintextSize, ha.ChunkCount) {
		t.Fatalf("family reservations %d bytes, %d uploads", b, n)
	}
	if b, n := e.srv.UploadReservations("work"); n != 0 || b != 0 {
		t.Fatalf("work reservations %d bytes, %d uploads", b, n)
	}
}

// A torn partial is cut to its last complete chunk at startup even when the
// disk is below min_free_disk_mb (truncating only frees space), instead of
// being deleted by the free-space guard.
func TestFileResumeReloadTruncatesWhenDiskFull(t *testing.T) {
	dir := t.TempDir()
	dbPath, primary, bulk := filepath.Join(dir, "buffer.db"), filepath.Join(dir, "files"), filepath.Join(dir, "bulk")
	withBolt := func(o *Options) {
		s, err := bolt.Open(dbPath)
		if err != nil {
			t.Fatal(err)
		}
		o.Store = s
	}
	ff := &tierFree{free: map[string]uint64{}}
	e := newEnv(t, resumeCfg(""), withBolt, withTiers(t, primary, bulk, ff))
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	h, msgs, plain := a.resumeFile("torn.bin")
	a.breakUpload(msgs[:3], h.FileId, 2)
	f, err := os.OpenFile(filepath.Join(primary, ".partial", "family", h.FileId), os.O_WRONLY|os.O_APPEND, 0)
	if err != nil {
		t.Fatal(err)
	}
	f.Write([]byte("torn chunk"))
	f.Close()
	e.store.Close()

	ff.set(primary, 0) // below min_free_disk_mb (default 2048)
	e2 := newEnv(t, resumeCfg(""), withBolt, withTiers(t, primary, bulk, ff))
	if strings.Contains(e2.logs.String(), "removing partial upload") {
		t.Fatalf("partial removed: %s", e2.logs.String())
	}
	if p, err := e2.blobs.(blobstore.Resumable).StatPartial("family", h.FileId); err != nil || p.Size != 2*(resumeChunk+e2e.TagSize) {
		t.Fatalf("partial not truncated: %+v %v", p, err)
	}
	ff.set(primary, 1<<40)
	a.e = e2
	a.login()
	if _, err := a.uploadMsgs(append([]*bufferv1.UploadRequest{resumeMsg(h.FileId, 2)}, msgs[3:]...)); err != nil {
		t.Fatal(err)
	}
	if got, _ := a.decryptDownload(h.FileId, 0); !bytes.Equal(got, plain) {
		t.Fatal("content differs")
	}
	e2.store.Close()
}

// After a kill -9 during a long upload the partial meta still holds the
// activity of its creation; the data's mtime (last chunk written) keeps it
// alive at restart.
func TestFileResumeReloadUsesDataMtime(t *testing.T) {
	dir := t.TempDir()
	dbPath, root := filepath.Join(dir, "buffer.db"), filepath.Join(dir, "files")
	withBolt := func(o *Options) {
		s, err := bolt.Open(dbPath)
		if err != nil {
			t.Fatal(err)
		}
		o.Store = s
	}
	e := newEnv(t, resumeCfg(""), withBolt, withBlobRoot(t, root))
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	live, msgsL, _ := a.resumeFile("live.bin")
	a.breakUpload(msgsL[:2], live.FileId, 1)
	stale, msgsS, _ := a.resumeFile("stale.bin")
	a.breakUpload(msgsS[:2], stale.FileId, 1)
	// meta written 30 h ago (upload started then, never suspended)
	longAgo := time.Now().Add(-30 * time.Hour)
	for _, id := range []string{live.FileId, stale.FileId} {
		h := live
		if id == stale.FileId {
			h = stale
		}
		meta, err := encodePartialMeta(&upload{device: a.id, header: h}, longAgo)
		if err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(root, ".partial", "family", id+".meta"), meta, 0o600); err != nil {
			t.Fatal(err)
		}
	}
	// stale.bin's data was last written 26 h ago too; live.bin's just now
	if err := os.Chtimes(filepath.Join(root, ".partial", "family", stale.FileId), longAgo, time.Now().Add(-26*time.Hour)); err != nil {
		t.Fatal(err)
	}
	e.store.Close()

	e2 := newEnv(t, resumeCfg(""), withBolt, withBlobRoot(t, root))
	a.e = e2
	a.login()
	if st, err := a.uploadStatus(live.FileId); err != nil || st.NextChunk != 1 {
		t.Fatalf("live partial after restart: %v %v", st, err)
	}
	_, err := a.uploadStatus(stale.FileId)
	expectErr(t, err, codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_UPLOAD_NOT_FOUND)
	e2.store.Close()
}
