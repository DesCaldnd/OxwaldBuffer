package integration

import (
	"bytes"
	"context"
	"crypto/rand"
	"os"
	"path/filepath"
	"testing"
	"time"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/pkg/e2e"
	"buffer/server/pkg/testclient"
)

// TestFilesResumableUpload (CONTRACT.md §13.8, §13.3) against the real
// binary: a broken upload is kept as a partial across a graceful restart and
// across a SIGKILL in the middle of a resumed stream (restart truncates to
// the last complete chunk), keeps its quota reservation, is resumed with
// the exact same ciphertext and committed with a signature trailer that a
// second device verifies.
func TestFilesResumableUpload(t *testing.T) {
	cfg := baseConfig(nsPlain("family", pwFamily))
	s := startServer(t, cfg)
	ctx := testCtx(t, 120*time.Second)
	cs, _ := group(t, s, "family", pwFamily, "Mac", "Phone")
	a, b := cs[0], cs[1]
	if r, err := a.Login(ctx); err != nil || r.Limits.GetUploadResumeSeconds() != 24*3600 {
		t.Fatalf("upload_resume_seconds %d %v", r.GetLimits().GetUploadResumeSeconds(), err)
	}
	plain := make([]byte, 6*e2e.DefaultChunkSize+123)
	rand.Read(plain)
	p, err := a.PrepareFile("resume.bin", "application/octet-stream", plain, 0)
	if err != nil {
		t.Fatal(err)
	}
	priv, _ := e2e.GenerateSigningKey(rand.Reader)
	p.Sign(priv, "family")
	cost := uint64(len(plain)) + uint64(len(p.Chunks))*e2e.TagSize

	if err := a.UploadPreparedBroken(ctx, p, 2); err != nil {
		t.Fatal(err)
	}
	if _, used, _ := a.ListAllFiles(ctx); used != cost {
		t.Fatalf("used_bytes %d, want the full reservation %d", used, cost)
	}
	// graceful restart: the partial survives
	if code := s.Stop(); code != 0 {
		t.Fatalf("exit code %d", code)
	}
	s.Start()
	a.Rebind(s.Conn(t))
	b.Rebind(s.Conn(t))
	st, err := a.GetUploadStatus(ctx, p.ID())
	if err != nil || st.State != bufferv1.UploadState_UPLOAD_STATE_PARTIAL || st.NextChunk != 2 {
		t.Fatalf("status after restart %v %v", st, err)
	}
	// another device cannot see or resume it
	if _, err := b.GetUploadStatus(ctx, p.ID()); testclient.Reason(err) != bufferv1.ErrorReason_ERROR_REASON_UPLOAD_NOT_FOUND {
		t.Fatalf("other device: %v", err)
	}

	// resume, send chunks 2 and 3, then the server is killed mid-stream
	sctx, cancel := context.WithCancel(ctx)
	defer cancel()
	up, err := a.Files.Upload(a.Ctx(sctx))
	if err != nil {
		t.Fatal(err)
	}
	up.Send(&bufferv1.UploadRequest{Msg: &bufferv1.UploadRequest_Resume{Resume: &bufferv1.UploadResume{FileId: p.ID(), FromChunk: 2}}})
	for _, ch := range p.Chunks[2:4] {
		up.Send(&bufferv1.UploadRequest{Msg: &bufferv1.UploadRequest_Chunk{Chunk: ch}})
	}
	waitFor(t, 30*time.Second, "chunks 2-3 received", func() bool {
		st, err := a.GetUploadStatus(ctx, p.ID())
		return err == nil && st.NextChunk == 4
	})
	partial := filepath.Join(s.DataDir, "files", ".partial", "family", p.ID())
	s.cmd.Process.Kill()
	<-s.exited
	cancel()
	// simulate a torn write of chunk 4
	f, err := os.OpenFile(partial, os.O_WRONLY|os.O_APPEND, 0)
	if err != nil {
		t.Fatal(err)
	}
	f.Write(p.Chunks[4].Ciphertext[:1000])
	f.Close()
	s.Start()
	a.Rebind(s.Conn(t))
	b.Rebind(s.Conn(t))
	st, err = a.GetUploadStatus(ctx, p.ID())
	if err != nil || st.NextChunk != 4 {
		t.Fatalf("status after kill %v %v", st, err)
	}
	if fi, err := os.Stat(partial); err != nil || fi.Size() != 4*(e2e.DefaultChunkSize+e2e.TagSize) {
		t.Fatalf("partial not truncated to 4 chunks: %v %v", fi.Size(), err)
	}
	sub := subscribe(ctx, t, b, nil)
	info, err := a.ResumePrepared(ctx, p, st.NextChunk)
	if err != nil {
		t.Fatal(err)
	}
	if !info.Signed {
		t.Fatal("not signed")
	}
	waitEvent(t, sub, 30*time.Second, "FileAdded", fileAdded(p.ID()))
	chunks, sig, err := b.DownloadSignature(ctx, p.ID())
	if err != nil {
		t.Fatal(err)
	}
	if err := e2e.VerifyFileSignature(e2e.SigningPublicKey(priv), "family", testclient.FileHeader(info.Header), chunks, sig); err != nil {
		t.Fatalf("signature: %v", err)
	}
	var out bytes.Buffer
	if _, err := b.DownloadFile(ctx, p.ID(), &out); err != nil || !bytes.Equal(out.Bytes(), plain) {
		t.Fatalf("download: %v", err)
	}
	if st, err := a.GetUploadStatus(ctx, p.ID()); err != nil || st.State != bufferv1.UploadState_UPLOAD_STATE_COMMITTED {
		t.Fatalf("committed status %v %v", st, err)
	}
	if _, err := os.Stat(partial); !os.IsNotExist(err) {
		t.Fatalf("partial kept after commit: %v", err)
	}

	// revoking the device deletes its partial uploads
	q, _ := a.PrepareFile("q.bin", "application/octet-stream", plain[:3*e2e.DefaultChunkSize], 0)
	if err := a.UploadPreparedBroken(ctx, q, 1); err != nil {
		t.Fatal(err)
	}
	if _, err := b.Keys.RevokeDevice(b.Ctx(ctx), &bufferv1.RevokeDeviceRequest{DeviceId: a.DeviceID}); err != nil {
		t.Fatal(err)
	}
	waitFor(t, 10*time.Second, "partial of the revoked device removed", func() bool {
		_, err := os.Stat(filepath.Join(s.DataDir, "files", ".partial", "family", q.ID()))
		return os.IsNotExist(err)
	})
	if _, used, _ := b.ListAllFiles(ctx); used != cost {
		t.Fatalf("used_bytes %d after revoke, want %d", used, cost)
	}
}
