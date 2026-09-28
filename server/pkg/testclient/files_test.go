package testclient

import (
	"bytes"
	"context"
	"crypto/rand"
	"errors"
	"testing"
	"time"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/pkg/e2e"
)

func TestFiles(t *testing.T) {
	conn, _ := startServer(t)
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	a, _ := New(conn, "family", "family-password-long", "A")
	if _, err := a.Login(ctx); err != nil {
		t.Fatal(err)
	}
	b, _ := New(conn, "family", "family-password-long", "B")
	if _, err := b.Login(ctx); err != nil {
		t.Fatal(err)
	}
	subA, _ := a.Subscribe(ctx, &bufferv1.SubscribeRequest{})
	defer subA.Close()
	subB, _ := b.Subscribe(ctx, &bufferv1.SubscribeRequest{})
	defer subB.Close()
	if err := b.WaitForKey(ctx, 1); err != nil {
		t.Fatal(err)
	}
	plain := make([]byte, 2*e2e.DefaultChunkSize+123)
	rand.Read(plain)
	info, err := a.UploadFileBytes(ctx, "photo.jpg", "image/jpeg", plain)
	if err != nil {
		t.Fatal(err)
	}
	if info.Header.ChunkCount != 3 || info.Header.PlaintextSize != uint64(len(plain)) {
		t.Fatalf("info %v", info)
	}
	files, used, err := b.ListAllFiles(ctx)
	if err != nil || len(files) != 1 || used != uint64(len(plain))+3*16 {
		t.Fatalf("list %d %d %v", len(files), used, err)
	}
	meta, err := b.FileMeta(files[0])
	if err != nil || meta.Name != "photo.jpg" || meta.Mime != "image/jpeg" {
		t.Fatalf("meta %+v %v", meta, err)
	}
	var out bytes.Buffer
	if _, err := b.DownloadFile(ctx, info.Header.FileId, &out); err != nil || !bytes.Equal(out.Bytes(), plain) {
		t.Fatalf("download %v", err)
	}
	// resume: abort after the first chunk, continue from the returned index
	out.Reset()
	stop := errors.New("killed")
	_, next, err := b.DownloadFileFrom(ctx, info.Header.FileId, 0, &out, func(i uint32) error {
		if i == 0 {
			return stop
		}
		return nil
	})
	if !errors.Is(err, stop) || next != 1 || out.Len() != e2e.DefaultChunkSize {
		t.Fatalf("aborted download: next %d len %d err %v", next, out.Len(), err)
	}
	if _, next, err = b.DownloadFileFrom(ctx, info.Header.FileId, next, &out, nil); err != nil || next != 3 {
		t.Fatalf("resume: %d %v", next, err)
	}
	if !bytes.Equal(out.Bytes(), plain) {
		t.Fatal("resumed content differs")
	}
	if err := b.DeleteFile(ctx, info.Header.FileId); err != nil {
		t.Fatal(err)
	}
	if err := b.DeleteFile(ctx, info.Header.FileId); Reason(err) != bufferv1.ErrorReason_ERROR_REASON_FILE_NOT_FOUND {
		t.Fatalf("second delete %v", err)
	}
	if files, _, _ := a.ListAllFiles(ctx); len(files) != 0 {
		t.Fatal("file still listed")
	}
	// the upload source must deliver exactly the announced size
	if _, err := a.UploadFile(ctx, "short", "", bytes.NewReader([]byte("abc")), 10); err == nil {
		t.Fatal("short source accepted")
	}
}
