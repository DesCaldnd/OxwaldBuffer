package testclient

import (
	"bytes"
	"context"
	"crypto/rand"
	"testing"
	"time"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/pkg/e2e"
)

const minChunk = 4096 // service.MinChunkSize

func TestResumableUploadAndSignature(t *testing.T) {
	conn, _ := startServer(t)
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	a, _ := New(conn, "family", "family-password-long", "A")
	resp, err := a.Login(ctx)
	if err != nil {
		t.Fatal(err)
	}
	if resp.Limits.GetUploadResumeSeconds() != 24*3600 {
		t.Fatalf("upload_resume_seconds %d", resp.Limits.GetUploadResumeSeconds())
	}
	plain := make([]byte, 3*minChunk+7)
	rand.Read(plain)
	p, err := a.PrepareFile("r.bin", "application/octet-stream", plain, minChunk)
	if err != nil {
		t.Fatal(err)
	}
	priv, _ := e2e.GenerateSigningKey(rand.Reader)
	p.Sign(priv, a.Namespace)
	if err := a.UploadPreparedBroken(ctx, p, 1); err != nil {
		t.Fatal(err)
	}
	st, err := a.GetUploadStatus(ctx, p.ID())
	if err != nil || st.State != bufferv1.UploadState_UPLOAD_STATE_PARTIAL || st.NextChunk != 1 {
		t.Fatalf("status %v %v", st, err)
	}
	if err := a.ResumePreparedBroken(ctx, p, 1, 3); err != nil {
		t.Fatal(err)
	}
	info, err := a.ResumePrepared(ctx, p, 3)
	if err != nil {
		t.Fatal(err)
	}
	if !info.Signed {
		t.Fatal("not signed")
	}
	chunks, sig, err := a.DownloadSignature(ctx, p.ID())
	if err != nil {
		t.Fatal(err)
	}
	if err := e2e.VerifyFileSignature(e2e.SigningPublicKey(priv), a.Namespace, FileHeader(info.Header), chunks, sig); err != nil {
		t.Fatal(err)
	}
	var out bytes.Buffer
	if _, err := a.DownloadFile(ctx, p.ID(), &out); err != nil || !bytes.Equal(out.Bytes(), plain) {
		t.Fatalf("download %v", err)
	}
	// unsigned upload of a prepared file
	q, _ := a.PrepareFile("q", "text/plain", []byte("q"), 0)
	if info, err := a.UploadPrepared(ctx, q); err != nil || info.Signed {
		t.Fatalf("%v %v", info, err)
	}
	if _, sig, err := a.DownloadSignature(ctx, q.ID()); err != nil || sig != nil {
		t.Fatalf("%x %v", sig, err)
	}
	if _, err := a.ResumePrepared(ctx, q, 1); Reason(err) != bufferv1.ErrorReason_ERROR_REASON_FILE_ALREADY_EXISTS {
		t.Fatalf("resume committed: %v", err)
	}
	if err := a.UploadPreparedBroken(ctx, q, 5); err == nil {
		t.Fatal("n > chunk count accepted")
	}
}
