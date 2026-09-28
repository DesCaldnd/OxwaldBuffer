package testclient

import (
	"bytes"
	"context"
	"io"
	"os"
	"path/filepath"
	"regexp"
	"testing"
	"time"

	"google.golang.org/grpc"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/grpcserver"
)

func startServer(t *testing.T) (*grpc.ClientConn, string) {
	t.Helper()
	dir := t.TempDir()
	cfg := filepath.Join(dir, "config.json")
	os.WriteFile(cfg, []byte(`{"limits":{"login_attempts_per_minute":100},"namespaces":[
		{"name":"family","password":"family-password-long","allow_weak_password":true,"argon2":{"memory_kib":64,"iterations":1}}]}`), 0o600)
	app, err := grpcserver.New(grpcserver.Options{ConfigPath: cfg, DataDir: filepath.Join(dir, "data"),
		LogOutput: io.Discard, ListenOverride: "127.0.0.1:0", ShutdownTimeout: time.Second})
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() { app.Run(ctx); close(done) }()
	conn, err := Dial(app.Addr().String(), app.CertSHA256())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { conn.Close(); cancel(); <-done })
	return conn, cfg
}

func TestUUIDv7(t *testing.T) {
	re := regexp.MustCompile(`^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$`)
	if a, b := NewUUIDv7(), NewUUIDv7(); !re.MatchString(a) || a == b {
		t.Fatal(a, b)
	}
}

func TestEndToEnd(t *testing.T) {
	conn, _ := startServer(t)
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	a, _ := New(conn, "family", "family-password-long", "A")
	if _, err := a.Login(ctx); err != nil {
		t.Fatal(err)
	}
	if a.CurrentEpoch() != 1 || a.Key(1) == nil {
		t.Fatal("A must create epoch 1")
	}
	subA, err := a.Subscribe(ctx, &bufferv1.SubscribeRequest{})
	if err != nil {
		t.Fatal(err)
	}
	defer subA.Close()
	b, _ := New(conn, "family", "family-password-long", "B")
	if _, err := b.Login(ctx); err != nil {
		t.Fatal(err)
	}
	subB, err := b.Subscribe(ctx, &bufferv1.SubscribeRequest{})
	if err != nil {
		t.Fatal(err)
	}
	// A serves B's KeyRequested; B unwraps the envelope.
	if err := b.WaitForKey(ctx, 1); err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(a.Key(1), b.Key(1)) {
		t.Fatal("keys differ")
	}
	info, err := a.PushText(ctx, "привет, буфер")
	if err != nil {
		t.Fatal(err)
	}
	plain, got, err := b.Fetch(ctx, "")
	if err != nil || string(plain) != "привет, буфер" || got.Header.ClipId != info.Header.ClipId {
		t.Fatalf("fetch %q %v", plain, err)
	}
	img := bytes.Repeat([]byte{0x89, 'P', 'N', 'G'}, 400_000) // 1.6 MB: two chunks
	if _, err := b.Push(ctx, bufferv1.ClipKind_CLIP_KIND_IMAGE, "image/png", img); err != nil {
		t.Fatal(err)
	}
	plain, _, err = a.Fetch(ctx, "")
	if err != nil || !bytes.Equal(plain, img) {
		t.Fatal("image round trip", err)
	}
	// Refresh keeps working.
	if err := b.Refresh(ctx); err != nil {
		t.Fatal(err)
	}
	// Revoke + rotate: B is out, A rotates to epoch 2.
	c, _ := New(conn, "family", "family-password-long", "C")
	if _, err := c.Login(ctx); err != nil {
		t.Fatal(err)
	}
	if _, err := a.Keys.RevokeDevice(a.Ctx(ctx), &bufferv1.RevokeDeviceRequest{DeviceId: b.DeviceID}); err != nil {
		t.Fatal(err)
	}
	if err := subB.Err(); Reason(err) != bufferv1.ErrorReason_ERROR_REASON_DEVICE_REVOKED {
		t.Fatalf("B stream: %v", err)
	}
	if err := a.Rotate(ctx, bufferv1.EpochReason_EPOCH_REASON_DEVICE_REVOKED); err != nil {
		t.Fatal(err)
	}
	if err := c.SyncKeys(ctx); err != nil {
		t.Fatal(err)
	}
	if c.Key(2) == nil || !bytes.Equal(c.Key(2), a.Key(2)) {
		t.Fatal("C did not get epoch 2 from the rotation envelopes")
	}
	// A saw events through its subscription.
	seen := map[string]bool{}
	timeout := time.After(5 * time.Second)
	for !(seen["clip"] && seen["rotated"]) {
		select {
		case ev := <-subA.Events:
			if ev.GetClipAdded() != nil {
				seen["clip"] = true
			}
			if ev.GetEpochRotated() != nil {
				seen["rotated"] = true
			}
		case <-timeout:
			t.Fatalf("events seen %v", seen)
		}
	}
	if Reason(nil) != bufferv1.ErrorReason_ERROR_REASON_UNSPECIFIED {
		t.Fatal("Reason(nil)")
	}
}

func TestWrongPasswordAndPin(t *testing.T) {
	conn, _ := startServer(t)
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	c, _ := New(conn, "family", "wrong-password-long", "X")
	if _, err := c.Login(ctx); Reason(err) != bufferv1.ErrorReason_ERROR_REASON_INVALID_CREDENTIALS {
		t.Fatalf("got %v", err)
	}
	c.SetPassword("family-password-long")
	// Backoff after the failure: retry until allowed.
	var err error
	for i := 0; i < 30; i++ {
		if _, err = c.Login(ctx); err == nil {
			break
		}
		time.Sleep(100 * time.Millisecond)
	}
	if err != nil {
		t.Fatal(err)
	}
	if _, err := c.Push(ctx, bufferv1.ClipKind_CLIP_KIND_TEXT, "text/plain; charset=utf-8", []byte("x")); err != nil {
		t.Fatal(err)
	}
	c.mu.Lock()
	delete(c.keys, 1)
	c.mu.Unlock()
	if _, _, err := c.Fetch(ctx, ""); err == nil {
		t.Fatal("fetch without key must fail")
	}
	if _, err := c.PushText(ctx, "x"); err == nil {
		t.Fatal("push without key must fail")
	}
	// Wrong pin.
	bad, _ := Dial(conn.Target(), make([]byte, 32))
	defer bad.Close()
	x, _ := New(bad, "family", "family-password-long", "Y")
	if _, err := x.Login(ctx); err == nil {
		t.Fatal("pin mismatch must fail")
	}
}
