package grpcserver

import (
	"bytes"
	"context"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"google.golang.org/grpc"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/credentials"
	healthpb "google.golang.org/grpc/health/grpc_health_v1"
	"google.golang.org/grpc/status"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/config"
)

type lockedBuf struct {
	mu sync.Mutex
	b  bytes.Buffer
}

func (l *lockedBuf) Write(p []byte) (int, error) {
	l.mu.Lock()
	defer l.mu.Unlock()
	return l.b.Write(p)
}
func (l *lockedBuf) String() string { l.mu.Lock(); defer l.mu.Unlock(); return l.b.String() }

// PinnedTLS verifies only the leaf fingerprint (spec §9).
func pinnedTLS(fp []byte) credentials.TransportCredentials {
	return credentials.NewTLS(&tls.Config{
		MinVersion:         tls.VersionTLS13,
		InsecureSkipVerify: true,
		VerifyPeerCertificate: func(raw [][]byte, _ [][]*x509.Certificate) error {
			s := sha256.Sum256(raw[0])
			if !bytes.Equal(s[:], fp) {
				return errors.New("fingerprint mismatch")
			}
			return nil
		},
	})
}

func startApp(t *testing.T, cfg string) (*App, string, *lockedBuf, context.CancelFunc, chan error) {
	t.Helper()
	dir := t.TempDir()
	cfgPath := filepath.Join(dir, "config.json")
	os.WriteFile(cfgPath, []byte(cfg), 0o600)
	logs := &lockedBuf{}
	a, err := New(Options{ConfigPath: cfgPath, DataDir: filepath.Join(dir, "data"), Version: "test",
		LogOutput: logs, ListenOverride: "127.0.0.1:0", WatchInterval: 50 * time.Millisecond, ShutdownTimeout: 2 * time.Second})
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan error, 1)
	go func() { done <- a.Run(ctx) }()
	t.Cleanup(func() { cancel(); <-done })
	return a, cfgPath, logs, cancel, done
}

func TestAppEndToEnd(t *testing.T) {
	cfg := `{
  "public_address": "clip.lan:7443",
  "namespaces": [
    {"name": "family", "password": "correct horse battery staple", "argon2": {"memory_kib": 64, "iterations": 1}}
  ]
}`
	a, cfgPath, logs, cancel, done := startApp(t, cfg)
	conn, err := grpc.NewClient(a.Addr().String(), grpc.WithTransportCredentials(pinnedTLS(a.CertSHA256())))
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	ctx, stop := context.WithTimeout(context.Background(), 10*time.Second)
	defer stop()
	hc, err := healthpb.NewHealthClient(conn).Check(ctx, &healthpb.HealthCheckRequest{})
	if err != nil || hc.Status != healthpb.HealthCheckResponse_SERVING {
		t.Fatalf("health %v %v", hc, err)
	}
	authc := bufferv1.NewAuthServiceClient(conn)
	p, err := authc.GetNamespaceParams(ctx, &bufferv1.GetNamespaceParamsRequest{Namespace: "family"})
	if err != nil || p.Argon2.MemoryKib != 64 || p.ServerVersion != "test" {
		t.Fatalf("params %v %v", p, err)
	}
	onDisk, _ := os.ReadFile(cfgPath)
	if strings.Contains(string(onDisk), "correct horse") || !strings.Contains(string(onDisk), "password_hash") {
		t.Fatalf("config not rewritten: %s", onDisk)
	}
	l := logs.String()
	if !strings.Contains(l, "Buffer server test") || !strings.Contains(l, "buffer://clip.lan:7443/family#fp=") ||
		strings.Contains(l, "correct horse") {
		t.Fatalf("logs:\n%s", l)
	}
	if !strings.Contains(a.Banner(), "family (0)") {
		t.Fatal(a.Banner())
	}
	// Hot reload: add a namespace.
	updated := strings.Replace(string(onDisk), `"namespaces": [`, `"log": {"level": "debug"}, "namespaces": [{"name": "work", "password": "another long password", "argon2": {"memory_kib": 64, "iterations": 1}},`, 1)
	os.WriteFile(cfgPath, []byte(updated), 0o600)
	deadline := time.Now().Add(5 * time.Second)
	for a.Service().Config().Namespace("work") == nil {
		if time.Now().After(deadline) {
			t.Fatalf("config not reloaded; logs:\n%s", logs.String())
		}
		time.Sleep(20 * time.Millisecond)
	}
	// Open stream; shutdown ends it with UNAVAILABLE after health goes down.
	st, err := bufferv1.NewEventServiceClient(conn).Subscribe(context.Background(), &bufferv1.SubscribeRequest{})
	if err == nil {
		_, err = st.Recv()
	}
	if status.Code(err) != codes.Unauthenticated {
		t.Fatalf("subscribe without token: %v", err)
	}
	// FileService is served (and authenticated).
	if _, err := bufferv1.NewFileServiceClient(conn).ListFiles(ctx, &bufferv1.ListFilesRequest{}); status.Code(err) != codes.Unauthenticated {
		t.Fatalf("ListFiles without token: %v", err)
	}
	cancel()
	select {
	case err := <-done:
		if err != nil {
			t.Fatal(err)
		}
		done <- nil
	case <-time.After(5 * time.Second):
		t.Fatal("shutdown hung")
	}
}

func TestAppErrors(t *testing.T) {
	dir := t.TempDir()
	if _, err := New(Options{ConfigPath: filepath.Join(dir, "missing.json"), DataDir: filepath.Join(dir, "data"), LogOutput: &lockedBuf{}}); err == nil {
		t.Fatal("missing config must fail")
	}
	p := filepath.Join(dir, "c.json")
	os.WriteFile(p, []byte(`{"namespaces":[]}`), 0o600)
	a, _, _, _, _ := startApp(t, `{"namespaces":[]}`)
	if _, err := New(Options{ConfigPath: p, DataDir: filepath.Join(dir, "data2"), LogOutput: &lockedBuf{}, ListenOverride: a.Addr().String()}); err == nil {
		t.Fatal("port in use must fail")
	}
}

func TestAppFilesStartup(t *testing.T) {
	dir := t.TempDir()
	data := filepath.Join(dir, "data")
	tmp := filepath.Join(data, "files", ".tmp")
	if err := os.MkdirAll(tmp, 0o700); err != nil {
		t.Fatal(err)
	}
	orphan := filepath.Join(tmp, "upload-crashed")
	os.WriteFile(orphan, []byte("partial ciphertext"), 0o600)
	p := filepath.Join(dir, "c.json")
	os.WriteFile(p, []byte(`{"namespaces":[]}`), 0o600)
	a, err := New(Options{ConfigPath: p, DataDir: data, LogOutput: &lockedBuf{}, ListenOverride: "127.0.0.1:0"})
	if err != nil {
		t.Fatal(err)
	}
	defer func() { a.shutdown(); a.lis.Close() }()
	if _, err := os.Stat(orphan); !os.IsNotExist(err) {
		t.Fatalf("orphaned upload kept: %v", err)
	}
	if fi, err := os.Stat(filepath.Join(data, "files")); err != nil || fi.Mode().Perm() != 0o700 {
		t.Fatalf("files dir %v %v", fi, err)
	}
}

func TestParseLevel(t *testing.T) {
	if parseLevel("warn").String() != "WARN" || parseLevel("bogus").String() != "INFO" {
		t.Fatal("levels")
	}
}

func TestAppLargeFilesTier(t *testing.T) {
	dir := t.TempDir()
	bulk := filepath.Join(dir, "bulk")
	p := filepath.Join(dir, "c.json")
	cfg := func(d string) string {
		return `{"file_storage":{"large_files_dir":"` + d + `"},"namespaces":[]}`
	}
	os.WriteFile(p, []byte(cfg(bulk)), 0o600)
	// A missing mount must not silently fall back to the root disk.
	if _, err := New(Options{ConfigPath: p, DataDir: filepath.Join(dir, "d1"), LogOutput: &lockedBuf{}, ListenOverride: "127.0.0.1:0"}); err == nil ||
		!strings.Contains(err.Error(), "large files directory") {
		t.Fatalf("missing large dir: %v", err)
	}
	orphan := filepath.Join(bulk, ".tmp", "upload-crashed")
	os.MkdirAll(filepath.Dir(orphan), 0o700)
	os.WriteFile(orphan, []byte("partial"), 0o600)
	logs := &lockedBuf{}
	a, err := New(Options{ConfigPath: p, DataDir: filepath.Join(dir, "d2"), LogOutput: logs, ListenOverride: "127.0.0.1:0"})
	if err != nil {
		t.Fatal(err)
	}
	defer func() { a.shutdown(); a.lis.Close() }()
	if _, err := os.Stat(orphan); !os.IsNotExist(err) {
		t.Fatalf("orphaned large upload kept: %v", err)
	}
	if !strings.Contains(logs.String(), "tier=large") {
		t.Fatalf("tier not logged: %s", logs.String())
	}
	c, err := config.Parse("c.json", []byte(cfg(filepath.Join(dir, "other"))))
	if err != nil {
		t.Fatal(err)
	}
	a.apply(c)
	if !strings.Contains(logs.String(), "large_files_dir") {
		t.Fatalf("no restart warning: %s", logs.String())
	}
}

func TestAppTransportLimits(t *testing.T) {
	a, _, _, _, _ := startApp(t, `{"namespaces":[]}`)
	conn, err := grpc.NewClient(a.Addr().String(), grpc.WithTransportCredentials(pinnedTLS(a.CertSHA256())),
		grpc.WithDefaultCallOptions(grpc.MaxCallSendMsgSize(8<<20)))
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	ctx, stop := context.WithTimeout(context.Background(), 10*time.Second)
	defer stop()
	authc := bufferv1.NewAuthServiceClient(conn)
	// a message the size of a full chunk message passes the transport
	_, err = authc.GetNamespaceParams(ctx, &bufferv1.GetNamespaceParamsRequest{Namespace: strings.Repeat("a", 1<<20+100)})
	if status.Code(err) != codes.InvalidArgument {
		t.Fatalf("chunk-sized message: %v", err)
	}
	_, err = authc.GetNamespaceParams(ctx, &bufferv1.GetNamespaceParamsRequest{Namespace: strings.Repeat("a", MaxRecvMsgSize)})
	if status.Code(err) != codes.ResourceExhausted {
		t.Fatalf("oversized message: %v", err)
	}
}
