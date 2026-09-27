// Package integration runs the real buffer-server binary as a subprocess and
// drives it with pkg/testclient devices (README §10.3 items 1 and 5).
//
//	cd integration/go && go test -timeout 600s ./...        (or: make it)
//
// BUFFER_SERVER_BIN may point to a prebuilt binary; otherwise TestMain builds
// ../../server/cmd/buffer-server into a temp directory.
package integration

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/json"
	"encoding/pem"
	"fmt"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"testing"
	"time"

	"google.golang.org/genproto/googleapis/rpc/errdetails"
	"google.golang.org/grpc"
	healthpb "google.golang.org/grpc/health/grpc_health_v1"
	"google.golang.org/grpc/metadata"
	"google.golang.org/grpc/status"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/pkg/testclient"
)

var serverBin string

func TestMain(m *testing.M) {
	os.Exit(runMain(m))
}

func runMain(m *testing.M) int {
	serverBin = os.Getenv("BUFFER_SERVER_BIN")
	if serverBin == "" {
		dir, err := os.MkdirTemp("", "buffer-it-bin-")
		if err != nil {
			fmt.Fprintln(os.Stderr, err)
			return 1
		}
		defer os.RemoveAll(dir)
		serverBin = filepath.Join(dir, "buffer-server")
		if runtime.GOOS == "windows" {
			serverBin += ".exe"
		}
		cmd := exec.Command("go", "build", "-o", serverBin, "./cmd/buffer-server")
		cmd.Dir = filepath.Join("..", "..", "server")
		cmd.Stdout, cmd.Stderr = os.Stderr, os.Stderr
		if err := cmd.Run(); err != nil {
			fmt.Fprintln(os.Stderr, "building buffer-server:", err)
			return 1
		}
	}
	return m.Run()
}

// Test passwords. Long and distinctive so the plaintext scans are meaningful.
const (
	pwFamily = "family-integration-passphrase-7Q2x"
	pwWork   = "work-integration-passphrase-K9m4"
)

// syncBuffer collects the server's stdout+stderr across restarts.
type syncBuffer struct {
	mu sync.Mutex
	b  bytes.Buffer
}

func (s *syncBuffer) Write(p []byte) (int, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.b.Write(p)
}

func (s *syncBuffer) String() string {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.b.String()
}

// Server is one buffer-server subprocess with its own config and data dir.
type Server struct {
	t          *testing.T
	Dir        string
	ConfigPath string
	DataDir    string
	Addr       string
	Logs       *syncBuffer
	// Fingerprint is SHA-256 of the leaf certificate DER.
	Fingerprint []byte
	// OrigConfig is the stat of config.json as written by the test.
	OrigConfig os.FileInfo

	cmd    *exec.Cmd
	exited chan struct{}
}

// nsPlain is a namespace entry with a plaintext password (cheap Argon2).
func nsPlain(name, pw string) map[string]any {
	return map[string]any{"name": name, "password": pw, "argon2": map[string]any{"memory_kib": 64, "iterations": 1, "parallelism": 1}}
}

// nsHashed is a namespace entry with a password_hash made by `hash-password`.
func nsHashed(t *testing.T, name, pw string) map[string]any {
	return map[string]any{"name": name, "password_hash": hashPassword(t, pw)}
}

func hashPassword(t *testing.T, pw string) string {
	t.Helper()
	cmd := exec.Command(serverBin, "hash-password", "--stdin", "--memory-kib", "64", "--iterations", "1")
	cmd.Stdin = strings.NewReader(pw + "\n")
	var out, errb bytes.Buffer
	cmd.Stdout, cmd.Stderr = &out, &errb
	if err := cmd.Run(); err != nil {
		t.Fatalf("hash-password: %v: %s", err, errb.String())
	}
	return strings.TrimSpace(out.String())
}

func freePort(t *testing.T) int {
	t.Helper()
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer l.Close()
	return l.Addr().(*net.TCPAddr).Port
}

// baseConfig returns a config with generous limits; tests override fields.
func baseConfig(namespaces ...map[string]any) map[string]any {
	ns := make([]any, len(namespaces))
	for i, n := range namespaces {
		ns[i] = n
	}
	return map[string]any{
		"limits":     map[string]any{"login_attempts_per_minute": 1000, "max_devices_per_namespace": 500},
		"log":        map[string]any{"level": "debug"},
		"namespaces": ns,
	}
}

// startServer writes cfg (listen/public_address are filled in) and starts the binary.
func startServer(t *testing.T, cfg map[string]any) *Server {
	t.Helper()
	dir := t.TempDir()
	port := freePort(t)
	cfg["listen"] = fmt.Sprintf("127.0.0.1:%d", port)
	cfg["public_address"] = fmt.Sprintf("localhost:%d", port)
	s := &Server{t: t, Dir: dir, ConfigPath: filepath.Join(dir, "config", "config.json"), DataDir: filepath.Join(dir, "data"),
		Addr: cfg["listen"].(string), Logs: &syncBuffer{}}
	if err := os.MkdirAll(filepath.Dir(s.ConfigPath), 0o755); err != nil {
		t.Fatal(err)
	}
	data, _ := json.MarshalIndent(cfg, "", "  ")
	if err := os.WriteFile(s.ConfigPath, data, 0o640); err != nil {
		t.Fatal(err)
	}
	os.Chmod(s.ConfigPath, 0o640) // umask-independent
	s.OrigConfig, _ = os.Stat(s.ConfigPath)
	s.Start()
	t.Cleanup(func() {
		if s.running() {
			s.cmd.Process.Kill()
			<-s.exited
		}
		if t.Failed() {
			t.Logf("server logs:\n%s", s.Logs.String())
		}
	})
	return s
}

func (s *Server) running() bool {
	if s.cmd == nil {
		return false
	}
	select {
	case <-s.exited:
		return false
	default:
		return true
	}
}

// Start launches the process and waits until gRPC health reports SERVING.
func (s *Server) Start() {
	t := s.t
	t.Helper()
	s.cmd = exec.Command(serverBin, "serve", "--config", s.ConfigPath, "--data-dir", s.DataDir)
	s.cmd.Stdout, s.cmd.Stderr = s.Logs, s.Logs
	if err := s.cmd.Start(); err != nil {
		t.Fatal(err)
	}
	s.exited = make(chan struct{})
	go func() { s.cmd.Wait(); close(s.exited) }()
	deadline := time.Now().Add(30 * time.Second)
	for {
		if !s.running() {
			t.Fatalf("server exited during startup:\n%s", s.Logs.String())
		}
		if time.Now().After(deadline) {
			t.Fatalf("server not healthy after 30 s:\n%s", s.Logs.String())
		}
		if s.healthy() {
			return
		}
		time.Sleep(50 * time.Millisecond)
	}
}

func (s *Server) healthy() bool {
	fp, err := certFingerprint(filepath.Join(s.DataDir, "tls_cert.pem"))
	if err != nil {
		return false
	}
	conn, err := testclient.Dial(s.Addr, fp)
	if err != nil {
		return false
	}
	defer conn.Close()
	ctx, cancel := context.WithTimeout(context.Background(), time.Second)
	defer cancel()
	r, err := healthpb.NewHealthClient(conn).Check(ctx, &healthpb.HealthCheckRequest{})
	if err != nil || r.Status != healthpb.HealthCheckResponse_SERVING {
		return false
	}
	s.Fingerprint = fp
	return true
}

func certFingerprint(path string) ([]byte, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	b, _ := pem.Decode(data)
	if b == nil {
		return nil, fmt.Errorf("%s: no PEM block", path)
	}
	sum := sha256.Sum256(b.Bytes)
	return sum[:], nil
}

// Stop sends SIGTERM and waits for the exit; returns the exit code.
func (s *Server) Stop() int {
	t := s.t
	t.Helper()
	if err := s.cmd.Process.Signal(syscall.SIGTERM); err != nil {
		t.Fatal(err)
	}
	select {
	case <-s.exited:
	case <-time.After(30 * time.Second):
		s.cmd.Process.Kill()
		<-s.exited
		t.Fatal("server did not exit within 30 s of SIGTERM")
	}
	return s.cmd.ProcessState.ExitCode()
}

// Conn dials the server pinning its certificate.
func (s *Server) Conn(t *testing.T) *grpc.ClientConn {
	t.Helper()
	conn, err := testclient.Dial(s.Addr, s.Fingerprint)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { conn.Close() })
	return conn
}

// Device creates a testclient on its own connection (not logged in).
func (s *Server) Device(t *testing.T, ns, pw, name string) *testclient.Client {
	t.Helper()
	c, err := testclient.New(s.Conn(t), ns, pw, name)
	if err != nil {
		t.Fatal(err)
	}
	return c
}

// LoggedIn creates a device and logs it in.
func (s *Server) LoggedIn(ctx context.Context, t *testing.T, ns, pw, name string) *testclient.Client {
	t.Helper()
	c := s.Device(t, ns, pw, name)
	if _, err := loginRetry(ctx, c); err != nil {
		t.Fatalf("login %s/%s: %v", ns, name, err)
	}
	return c
}

// ReadConfig parses the current config.json.
func (s *Server) ReadConfig(t *testing.T) map[string]any {
	t.Helper()
	data, err := os.ReadFile(s.ConfigPath)
	if err != nil {
		t.Fatal(err)
	}
	var m map[string]any
	if err := json.Unmarshal(data, &m); err != nil {
		t.Fatalf("config.json: %v\n%s", err, data)
	}
	return m
}

// EditConfig rewrites config.json in place (like an operator with an editor).
func (s *Server) EditConfig(t *testing.T, edit func(cfg map[string]any)) {
	t.Helper()
	cfg := s.ReadConfig(t)
	edit(cfg)
	data, _ := json.MarshalIndent(cfg, "", "  ")
	if err := os.WriteFile(s.ConfigPath, data, 0o640); err != nil {
		t.Fatal(err)
	}
}

// namespaceEntry returns the config entry of ns.
func namespaceEntry(t *testing.T, cfg map[string]any, ns string) map[string]any {
	t.Helper()
	for _, n := range cfg["namespaces"].([]any) {
		if m := n.(map[string]any); m["name"] == ns {
			return m
		}
	}
	t.Fatalf("namespace %q not in config", ns)
	return nil
}

func testCtx(t *testing.T, d time.Duration) context.Context {
	ctx, cancel := context.WithTimeout(context.Background(), d)
	t.Cleanup(cancel)
	return ctx
}

// waitFor polls cond until it is true or the timeout expires.
func waitFor(t *testing.T, timeout time.Duration, what string, cond func() bool) {
	t.Helper()
	deadline := time.Now().Add(timeout)
	for !cond() {
		if time.Now().After(deadline) {
			t.Fatalf("timed out after %v waiting for %s", timeout, what)
		}
		time.Sleep(20 * time.Millisecond)
	}
}

// waitEvent reads sub until pred matches (other events are skipped).
func waitEvent(t *testing.T, sub *testclient.Subscription, timeout time.Duration, what string, pred func(*bufferv1.Event) bool) *bufferv1.Event {
	t.Helper()
	timer := time.NewTimer(timeout)
	defer timer.Stop()
	for {
		select {
		case ev, ok := <-sub.Events:
			if !ok {
				t.Fatalf("stream ended while waiting for %s: %v", what, sub.Err())
			}
			if pred(ev) {
				return ev
			}
		case <-timer.C:
			t.Fatalf("timed out after %v waiting for %s", timeout, what)
		}
	}
}

func subscribe(ctx context.Context, t *testing.T, c *testclient.Client, req *bufferv1.SubscribeRequest) *testclient.Subscription {
	t.Helper()
	if req == nil {
		req = &bufferv1.SubscribeRequest{}
	}
	sub, err := c.Subscribe(ctx, req)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(sub.Close)
	waitEvent(t, sub, 10*time.Second, "Welcome", func(e *bufferv1.Event) bool { return e.GetWelcome() != nil })
	return sub
}

func wantReason(t *testing.T, err error, want bufferv1.ErrorReason) {
	t.Helper()
	if got := testclient.Reason(err); got != want {
		t.Fatalf("want %v, got %v (err %v)", want, got, err)
	}
}

// loginRetry logs c in, waiting out RATE_LIMITED (the server backs off an IP
// exponentially after failed logins, and all test clients share 127.0.0.1).
func loginRetry(ctx context.Context, c *testclient.Client) (*bufferv1.LoginResponse, error) {
	for {
		resp, err := c.Login(ctx)
		if testclient.Reason(err) != bufferv1.ErrorReason_ERROR_REASON_RATE_LIMITED {
			return resp, err
		}
		wait := time.Second
		for _, d := range status.Convert(err).Details() {
			if info, ok := d.(*errdetails.ErrorInfo); ok {
				if n, perr := strconv.Atoi(info.Metadata["retry_after_seconds"]); perr == nil && n > 0 {
					wait = time.Duration(n) * time.Second
				}
			}
		}
		select {
		case <-ctx.Done():
			return nil, err
		case <-time.After(wait + 50*time.Millisecond):
		}
	}
}

// waitLog waits until the server logs contain substr at least n times.
func (s *Server) waitLog(t *testing.T, substr string, n int, timeout time.Duration) {
	t.Helper()
	waitFor(t, timeout, "log line "+strconv.Quote(substr), func() bool { return strings.Count(s.Logs.String(), substr) >= n })
}

// bearer returns ctx carrying an explicit access token.
func bearer(ctx context.Context, access string) context.Context {
	return metadata.AppendToOutgoingContext(ctx, "authorization", "Bearer "+access)
}
