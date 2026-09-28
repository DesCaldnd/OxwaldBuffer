package grpcserver

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/prometheus/client_golang/prometheus/testutil"
	"google.golang.org/grpc"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/blobstore"
	"buffer/server/internal/config"
	"buffer/server/internal/metrics"
	"buffer/server/internal/store"
	"buffer/server/internal/store/memory"
)

const metricsToken = "test-metrics-token-0123456789"

const metricsCfg = `{
  "metrics": {"listen": "127.0.0.1:0", "token": "` + metricsToken + `"},
  "namespaces": [
    {"name": "family", "password": "correct horse battery staple", "argon2": {"memory_kib": 64, "iterations": 1}}
  ]
}`

func httpGet(t *testing.T, url, token string) (int, string) {
	t.Helper()
	req, _ := http.NewRequest(http.MethodGet, url, nil)
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	body, _ := io.ReadAll(resp.Body)
	return resp.StatusCode, string(body)
}

// waitFor polls cond (condition-based wait for asynchronous server work).
func waitFor(t *testing.T, what string, cond func() bool) {
	t.Helper()
	deadline := time.Now().Add(5 * time.Second)
	for !cond() {
		if time.Now().After(deadline) {
			t.Fatalf("timeout waiting for %s", what)
		}
		time.Sleep(10 * time.Millisecond)
	}
}

func TestAppMetricsEndpoints(t *testing.T) {
	a, cfgPath, _, _, _ := startApp(t, metricsCfg)
	if a.MetricsAddr() == nil {
		t.Fatal("metrics listener not started")
	}
	base := "http://" + a.MetricsAddr().String()

	if code, body := httpGet(t, base+"/healthz", ""); code != http.StatusOK || body != "ok\n" {
		t.Fatalf("healthz %d %q", code, body)
	}
	// Readiness flips to ready once Run serves.
	var ready metrics.ReadyResponse
	waitFor(t, "ready", func() bool {
		code, body := httpGet(t, base+"/readyz", "")
		ready = metrics.ReadyResponse{}
		_ = json.Unmarshal([]byte(body), &ready)
		return code == http.StatusOK
	})
	for _, c := range []string{"serving", "config", "store", "file_storage_primary"} {
		if ready.Checks[c] != "ok" {
			t.Fatalf("check %s = %q (%+v)", c, ready.Checks[c], ready)
		}
	}
	if code, _ := httpGet(t, base+"/metrics", ""); code != http.StatusUnauthorized {
		t.Fatalf("metrics without token: %d", code)
	}

	// RPCs through the real interceptor chain.
	conn, err := grpc.NewClient(a.Addr().String(), grpc.WithTransportCredentials(pinnedTLS(a.CertSHA256())))
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	ctx, stop := context.WithTimeout(context.Background(), 10*time.Second)
	defer stop()
	authc := bufferv1.NewAuthServiceClient(conn)
	if _, err := authc.GetNamespaceParams(ctx, &bufferv1.GetNamespaceParamsRequest{Namespace: "family"}); err != nil {
		t.Fatal(err)
	}
	if _, err := authc.Login(ctx, &bufferv1.LoginRequest{Namespace: "family"}); status.Code(err) == codes.OK {
		t.Fatal("empty login accepted")
	}
	// A rejected (unauthenticated) stream is counted with its code.
	if _, err := bufferv1.NewFileServiceClient(conn).ListFiles(ctx, &bufferv1.ListFilesRequest{}); status.Code(err) != codes.Unauthenticated {
		t.Fatal(err)
	}
	// The janitor ran at startup.
	waitFor(t, "janitor run", func() bool { return strings.Contains(scrapeApp(t, base), "buffer_janitor_runs_total 1") })

	// Config reloads: a broken file fails, a valid change succeeds.
	orig, _ := os.ReadFile(cfgPath)
	os.WriteFile(cfgPath, []byte(`{"namespaces": [`), 0o600)
	waitFor(t, "failed reload", func() bool {
		return strings.Contains(scrapeApp(t, base), `buffer_config_reloads_total{result="failure"} 1`)
	})
	os.WriteFile(cfgPath, []byte(strings.Replace(string(orig), `"namespaces"`, `"log": {"level": "debug"}, "namespaces"`, 1)), 0o600)
	waitFor(t, "successful reload", func() bool {
		return strings.Contains(scrapeApp(t, base), `buffer_config_reloads_total{result="success"} 1`)
	})

	body := scrapeApp(t, base)
	for _, want := range []string{
		`buffer_grpc_requests_total{code="OK",method="/buffer.v1.AuthService/GetNamespaceParams"} 1`,
		`buffer_grpc_requests_total{code="Unauthenticated",method="/buffer.v1.FileService/ListFiles"} 1`,
		`buffer_grpc_request_duration_seconds_count{code="OK",method="/buffer.v1.AuthService/GetNamespaceParams"} 1`,
		`buffer_login_attempts_total{result="failure"} 1`,
		`buffer_login_attempts_total{result="success"} 0`,
		`buffer_build_info{goversion="` + runtime.Version() + `",version="test"} 1`,
		`buffer_namespaces 1`,
		`buffer_devices{namespace="family"} 0`,
		`buffer_event_subscribers{namespace="family"} 0`,
		`buffer_online_devices{namespace="family"} 0`,
		`buffer_files_quota_bytes{namespace="family"} 2.147483648e+09`,
		`buffer_files_used_bytes{namespace="family"} 0`,
		`buffer_storage_used_bytes{tier="primary"} 0`,
		`buffer_storage_free_bytes{tier="primary"} `,
		`buffer_storage_used_bytes{tier="database"} `,
		`go_goroutines `,
	} {
		if !strings.Contains(body, want) {
			t.Errorf("missing %q", want)
		}
	}
	for _, secret := range []string{"correct horse", metricsToken, "password"} {
		if strings.Contains(body, secret) {
			t.Errorf("metrics contain %q", secret)
		}
	}
	if t.Failed() {
		t.Logf("metrics:\n%s", body)
	}
}

func scrapeApp(t *testing.T, base string) string {
	t.Helper()
	code, body := httpGet(t, base+"/metrics", metricsToken)
	if code != http.StatusOK {
		t.Fatalf("metrics: %d %s", code, body)
	}
	return body
}

func TestAppMetricsDisabledByDefault(t *testing.T) {
	a, _, _, _, _ := startApp(t, `{"namespaces":[]}`)
	if a.MetricsAddr() != nil {
		t.Fatal("metrics listener started without metrics.listen")
	}
	// Metrics are still recorded (cheap) for a later-enabled listener.
	if a.Metrics() == nil {
		t.Fatal("no registry")
	}
}

// newApp creates an App without serving it.
func newApp(t *testing.T, cfg string) *App {
	t.Helper()
	dir := t.TempDir()
	p := filepath.Join(dir, "c.json")
	os.WriteFile(p, []byte(cfg), 0o600)
	a, err := New(Options{ConfigPath: p, DataDir: filepath.Join(dir, "data"), Version: "test", LogOutput: &lockedBuf{}, ListenOverride: "127.0.0.1:0"})
	if err != nil {
		t.Fatal(err)
	}
	return a
}

func runChecks(a *App) map[string]error {
	out := map[string]error{}
	for _, c := range a.readinessChecks() {
		out[c.Name] = c.Run(context.Background())
	}
	return out
}

func TestAppReadinessFailureModes(t *testing.T) {
	a := newApp(t, `{"metrics": {"listen": "127.0.0.1:0"}, "namespaces":[]}`)
	defer a.lis.Close()

	// Not serving yet.
	res := runChecks(a)
	if res["serving"] == nil || res["config"] != nil || res["store"] != nil || res["file_storage_primary"] != nil {
		t.Fatalf("before Run: %v", res)
	}
	a.serving.Store(true)
	for name, err := range runChecks(a) {
		if err != nil {
			t.Fatalf("%s: %v", name, err)
		}
	}
	// Unwritable blob directory.
	if runtime.GOOS != "windows" && os.Geteuid() != 0 {
		dir := a.blobs.Tiers()[blobstore.TierPrimary]
		if err := os.Chmod(dir, 0o500); err != nil {
			t.Fatal(err)
		}
		res = runChecks(a)
		os.Chmod(dir, 0o700)
		if err := res["file_storage_primary"]; err == nil || !strings.Contains(err.Error(), "not writable") {
			t.Fatalf("unwritable dir: %v", err)
		}
		// The probe leaves nothing behind.
		entries, _ := os.ReadDir(dir)
		for _, e := range entries {
			if strings.HasPrefix(e.Name(), ".readyz-") {
				t.Fatalf("probe left: %s", e.Name())
			}
		}
	}
	// Closed store; shutdown clears "serving".
	a.shutdown()
	res = runChecks(a)
	if res["store"] == nil || res["serving"] == nil {
		t.Fatalf("after shutdown: %v", res)
	}
	// Shutdown released the (never served) metrics listener.
	l, err := net.Listen("tcp", a.MetricsAddr().String())
	if err != nil {
		t.Fatalf("metrics address not released: %v", err)
	}
	l.Close()
}

func TestAppMetricsStartupErrors(t *testing.T) {
	dir := t.TempDir()
	p := filepath.Join(dir, "c.json")
	os.WriteFile(p, []byte(`{"metrics": {"listen": "127.0.0.1:0", "token_file": `+strconv.Quote(filepath.Join(dir, "missing"))+`}, "namespaces":[]}`), 0o600)
	if _, err := New(Options{ConfigPath: p, DataDir: filepath.Join(dir, "d1"), LogOutput: &lockedBuf{}, ListenOverride: "127.0.0.1:0"}); err == nil ||
		!strings.Contains(err.Error(), "metrics.token_file") {
		t.Fatalf("missing token file: %v", err)
	}
	// Metrics port in use.
	busy := newApp(t, `{"metrics": {"listen": "127.0.0.1:0"}, "namespaces":[]}`)
	defer func() { busy.shutdown(); busy.lis.Close() }()
	os.WriteFile(p, []byte(`{"metrics": {"listen": "`+busy.MetricsAddr().String()+`"}, "namespaces":[]}`), 0o600)
	if _, err := New(Options{ConfigPath: p, DataDir: filepath.Join(dir, "d2"), LogOutput: &lockedBuf{}, ListenOverride: "127.0.0.1:0"}); err == nil ||
		!strings.Contains(err.Error(), "metrics listen") {
		t.Fatalf("metrics port in use: %v", err)
	}
	// gRPC port in use releases the metrics listener.
	tokFile := filepath.Join(dir, "tok")
	os.WriteFile(tokFile, []byte("file-token-0123456789\n"), 0o600)
	os.WriteFile(p, []byte(`{"metrics": {"listen": "127.0.0.1:0", "token_file": `+strconv.Quote(tokFile)+`}, "namespaces":[]}`), 0o600)
	if _, err := New(Options{ConfigPath: p, DataDir: filepath.Join(dir, "d3"), LogOutput: &lockedBuf{}, ListenOverride: busy.Addr().String()}); err == nil {
		t.Fatal("grpc port in use must fail")
	}
}

func TestAppMetricsRestartWarning(t *testing.T) {
	logs := &lockedBuf{}
	a := newApp(t, `{"namespaces":[]}`)
	defer func() { a.shutdown(); a.lis.Close() }()
	a.log = NewLogger(config.Log{}, logs, a.level)
	c, err := config.Parse("c.json", []byte(`{"metrics": {"listen": ":9464", "token": "a-secret-token-0123456789"}, "namespaces":[]}`))
	if err != nil {
		t.Fatal(err)
	}
	a.apply(c)
	if l := logs.String(); !strings.Contains(l, `changes of \"metrics\" take effect after a restart`) || strings.Contains(l, "a-secret-token") {
		t.Fatalf("logs: %s", l)
	}
}

func TestMetricsSourceTiers(t *testing.T) {
	// Per-namespace limits: family overrides the quota and the file TTL.
	a := newApp(t, `{"namespaces":[{"name": "family", "password": "correct horse battery staple", "argon2": {"memory_kib": 64, "iterations": 1},
		"limits": {"files_quota_mb": 512, "file_ttl_hours": 2}},
		{"name": "work", "password": "correct horse battery staple", "argon2": {"memory_kib": 64, "iterations": 1}}]}`)
	defer func() { a.shutdown(); a.lis.Close() }()
	now := time.Now()
	for i, f := range []store.FileMeta{
		{ID: "f1", CiphertextSize: 100, Tier: ""},
		{ID: "f2", CiphertextSize: 200, Tier: blobstore.TierPrimary},
		{ID: "f3", CiphertextSize: 5000, Tier: blobstore.TierLarge},
	} {
		f.Namespace, f.ChunkCount, f.ReceivedAt = "family", 1, now.Add(time.Duration(i)*time.Second)
		f.PlaintextSize = f.CiphertextSize - 16
		if err := a.store.PutFile(f); err != nil {
			t.Fatal(err)
		}
	}
	src := &metricsSource{a: a, now: func() time.Time { return now }, free: func(dir string) (uint64, error) {
		if dir == a.opts.DataDir {
			return 0, errors.New("statfs failed")
		}
		return 42, nil
	}}
	tiers, err := src.TierStats()
	if err != nil {
		t.Fatal(err)
	}
	got := map[string]metrics.TierStats{}
	for _, tr := range tiers {
		got[tr.Name] = tr
	}
	if p := got[blobstore.TierPrimary]; p.UsedBytes != 300 || !p.HasFree || p.FreeBytes != 42 {
		t.Fatalf("primary %+v", p)
	}
	// The large tier is not configured: its files are reported under their
	// recorded tier name only if the tier exists.
	if _, ok := got[blobstore.TierLarge]; ok {
		t.Fatalf("unconfigured tier reported: %+v", tiers)
	}
	if d := got[TierDatabase]; d.UsedBytes == 0 || d.HasFree {
		t.Fatalf("database %+v", d)
	}
	ns, err := src.NamespaceStats()
	if err != nil {
		t.Fatal(err)
	}
	// The quota charge is at least store.MinFileCost per file.
	if len(ns) != 2 || ns[0].Name != "family" || ns[0].Files != 3 || ns[0].FilesUsedBytes != 2*store.MinFileCost+5000 ||
		ns[0].FilesQuotaBytes != 512<<20 || ns[1].FilesQuotaBytes != 2048<<20 || ns[0].Uploads != 0 || ns[0].ReservedBytes != 0 {
		t.Fatalf("namespace stats %+v", ns)
	}
	// Files older than the namespace's TTL (2 h) are not counted.
	src.now = func() time.Time { return now.Add(3 * time.Hour) }
	if ns, _ := src.NamespaceStats(); ns[0].Files != 0 || ns[0].FilesUsedBytes != 0 {
		t.Fatalf("expired files counted: %+v", ns)
	}
	// Store errors surface.
	a.store.Close()
	if _, err := src.NamespaceStats(); err == nil {
		t.Fatal("closed store: no error")
	}
	if _, err := src.TierStats(); err == nil {
		t.Fatal("closed store: no error")
	}
}

func TestInstrumentedStoreCountsJanitorDeletions(t *testing.T) {
	m := metrics.New(metrics.Options{DisableRuntimeCollectors: true})
	s := instrumentedStore{Store: memory.New(), m: m}
	old := time.Now().Add(-time.Hour)
	for _, id := range []string{"c1", "c2"} {
		if _, err := s.PutClip(store.Clip{ClipMeta: store.ClipMeta{Namespace: "ns", ID: id, ReceivedAt: old}}, 10); err != nil {
			t.Fatal(err)
		}
	}
	if err := s.PutFile(store.FileMeta{Namespace: "ns", ID: "f1", ReceivedAt: old}); err != nil {
		t.Fatal(err)
	}
	if ids, err := s.ExpireClips("ns", time.Now()); err != nil || len(ids) != 2 {
		t.Fatal(ids, err)
	}
	if _, err := s.PutClip(store.Clip{ClipMeta: store.ClipMeta{Namespace: "ns", ID: "s1", ReceivedAt: time.Now(), SensitiveTTLSeconds: 10}}, 10); err != nil {
		t.Fatal(err)
	}
	if ids, err := s.ExpireSensitiveClips("ns", time.Now().Add(time.Minute)); err != nil || len(ids) != 1 {
		t.Fatal(ids, err)
	}
	if fs, err := s.ExpireFiles("ns", time.Now()); err != nil || len(fs) != 1 {
		t.Fatal(fs, err)
	}
	if err := s.DeleteNamespace("ns"); err != nil {
		t.Fatal(err)
	}
	want := `
# HELP buffer_janitor_deleted_total Items deleted by the janitor: expired clips, expired sensitive clips, expired files, expired partial uploads, data of removed namespaces.
# TYPE buffer_janitor_deleted_total counter
buffer_janitor_deleted_total{kind="clips"} 2
buffer_janitor_deleted_total{kind="files"} 1
buffer_janitor_deleted_total{kind="namespaces"} 1
buffer_janitor_deleted_total{kind="partial_uploads"} 0
buffer_janitor_deleted_total{kind="sensitive_clips"} 1
`
	if err := testutil.GatherAndCompare(m.Registry(), strings.NewReader(want), "buffer_janitor_deleted_total"); err != nil {
		t.Fatal(err)
	}
}
