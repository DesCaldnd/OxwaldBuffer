package metrics

import (
	"context"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/prometheus/client_golang/prometheus/testutil"
	"google.golang.org/grpc"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/metadata"
	"google.golang.org/grpc/status"
	"google.golang.org/protobuf/proto"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/apierr"
)

func newTest(nsLabels bool) *Metrics {
	return New(Options{Version: "1.2.3", NamespaceLabels: nsLabels, DisableRuntimeCollectors: true})
}

// --- interceptors ---

func TestUnaryInterceptorCountsCodes(t *testing.T) {
	m := newTest(true)
	ic := m.UnaryInterceptor()
	const method = "/buffer.v1.ClipService/ListHistory"
	info := &grpc.UnaryServerInfo{FullMethod: method}
	ok := func(context.Context, any) (any, error) { return "resp", nil }
	bad := func(context.Context, any) (any, error) { return nil, status.Error(codes.NotFound, "x") }
	for range 2 {
		if resp, err := ic(context.Background(), nil, info, ok); resp != "resp" || err != nil {
			t.Fatal(resp, err)
		}
	}
	if _, err := ic(context.Background(), nil, info, bad); status.Code(err) != codes.NotFound {
		t.Fatal(err)
	}
	if v := testutil.ToFloat64(m.rpcTotal.WithLabelValues(method, "OK")); v != 2 {
		t.Fatalf("OK = %v", v)
	}
	if v := testutil.ToFloat64(m.rpcTotal.WithLabelValues(method, "NotFound")); v != 1 {
		t.Fatalf("NotFound = %v", v)
	}
	if n := testutil.CollectAndCount(m.rpcDuration); n != 2 {
		t.Fatalf("histogram series = %d", n)
	}
	// Other RPCs are not login attempts.
	for _, r := range []string{LoginSuccess, LoginFailure, LoginRateLimited} {
		if v := testutil.ToFloat64(m.logins.WithLabelValues(r)); v != 0 {
			t.Fatalf("%s = %v", r, v)
		}
	}
}

func TestUnaryInterceptorLoginResults(t *testing.T) {
	m := newTest(true)
	ic := m.UnaryInterceptor()
	info := &grpc.UnaryServerInfo{FullMethod: bufferv1.AuthService_Login_FullMethodName}
	for _, err := range []error{
		nil,
		apierr.New(codes.Unauthenticated, bufferv1.ErrorReason_ERROR_REASON_INVALID_CREDENTIALS, "bad"),
		status.Error(codes.InvalidArgument, "malformed"),
		apierr.RateLimited(3),
		apierr.RateLimited(5),
		nil,
		nil,
	} {
		_, _ = ic(context.Background(), nil, info, func(context.Context, any) (any, error) { return nil, err })
	}
	want := map[string]float64{LoginSuccess: 3, LoginFailure: 2, LoginRateLimited: 2}
	for r, w := range want {
		if v := testutil.ToFloat64(m.logins.WithLabelValues(r)); v != w {
			t.Errorf("%s = %v, want %v", r, v, w)
		}
	}
}

// fakeStream feeds recv messages and records sent ones.
type fakeStream struct {
	recv []any
	sent int
}

func (f *fakeStream) SetHeader(metadata.MD) error  { return nil }
func (f *fakeStream) SendHeader(metadata.MD) error { return nil }
func (f *fakeStream) SetTrailer(metadata.MD)       {}
func (f *fakeStream) Context() context.Context     { return context.Background() }
func (f *fakeStream) SendMsg(any) error            { f.sent++; return nil }
func (f *fakeStream) RecvMsg(m any) error {
	if len(f.recv) == 0 {
		return io.EOF
	}
	next := f.recv[0]
	f.recv = f.recv[1:]
	proto.Reset(m.(proto.Message))
	proto.Merge(m.(proto.Message), next.(proto.Message))
	return nil
}

func chunk(n int) *bufferv1.EncryptedChunk {
	return &bufferv1.EncryptedChunk{Ciphertext: make([]byte, n)}
}

func TestStreamInterceptorPush(t *testing.T) {
	m := newTest(true)
	ic := m.StreamInterceptor()
	info := &grpc.StreamServerInfo{FullMethod: bufferv1.ClipService_Push_FullMethodName, IsClientStream: true}
	push := func(fail bool) error {
		ss := &fakeStream{recv: []any{
			&bufferv1.PushRequest{Msg: &bufferv1.PushRequest_Header{Header: &bufferv1.ClipHeader{}}},
			&bufferv1.PushRequest{Msg: &bufferv1.PushRequest_Chunk{Chunk: chunk(100)}},
			&bufferv1.PushRequest{Msg: &bufferv1.PushRequest_Chunk{Chunk: chunk(28)}},
		}}
		return ic(nil, ss, info, func(_ any, s grpc.ServerStream) error {
			for {
				var req bufferv1.PushRequest
				if err := s.RecvMsg(&req); err != nil {
					break
				}
			}
			if fail {
				return status.Error(codes.InvalidArgument, "bad")
			}
			return s.SendMsg(&bufferv1.PushResponse{})
		})
	}
	if err := push(false); err != nil {
		t.Fatal(err)
	}
	if err := push(true); status.Code(err) != codes.InvalidArgument {
		t.Fatal(err)
	}
	if v := testutil.ToFloat64(m.clipsPushed); v != 1 {
		t.Fatalf("pushed = %v", v)
	}
	if v := testutil.ToFloat64(m.clipsPushedBytes); v != 256 {
		t.Fatalf("pushed bytes = %v", v)
	}
	if v := testutil.ToFloat64(m.rpcTotal.WithLabelValues(info.FullMethod, "InvalidArgument")); v != 1 {
		t.Fatalf("rpc = %v", v)
	}
}

func TestStreamInterceptorSendSide(t *testing.T) {
	cases := []struct {
		method string
		msg    func(n int) any
		count  func(*Metrics) float64
		bytes  func(*Metrics) float64
	}{
		{bufferv1.ClipService_Fetch_FullMethodName,
			func(n int) any { return &bufferv1.FetchResponse{Msg: &bufferv1.FetchResponse_Chunk{Chunk: chunk(n)}} },
			func(m *Metrics) float64 { return testutil.ToFloat64(m.clipsFetched) },
			func(m *Metrics) float64 { return testutil.ToFloat64(m.clipsFetchedBytes) }},
		{bufferv1.FileService_Download_FullMethodName,
			func(n int) any {
				return &bufferv1.DownloadResponse{Msg: &bufferv1.DownloadResponse_Chunk{Chunk: chunk(n)}}
			},
			func(m *Metrics) float64 { return testutil.ToFloat64(m.filesDownloaded) },
			func(m *Metrics) float64 { return testutil.ToFloat64(m.filesDownloadedBytes) }},
	}
	for _, tc := range cases {
		m := newTest(true)
		ic := m.StreamInterceptor()
		info := &grpc.StreamServerInfo{FullMethod: tc.method, IsServerStream: true}
		ss := &fakeStream{}
		err := ic(nil, ss, info, func(_ any, s grpc.ServerStream) error {
			_ = s.SendMsg(&bufferv1.FetchResponse{Msg: &bufferv1.FetchResponse_Info{Info: &bufferv1.ClipInfo{}}})
			_ = s.SendMsg(tc.msg(1000))
			return s.SendMsg(tc.msg(16))
		})
		if err != nil || ss.sent != 3 {
			t.Fatal(err, ss.sent)
		}
		// An interrupted transfer adds bytes but no count.
		_ = ic(nil, ss, info, func(_ any, s grpc.ServerStream) error {
			_ = s.SendMsg(tc.msg(500))
			return status.Error(codes.Canceled, "gone")
		})
		if c, b := tc.count(m), tc.bytes(m); c != 1 || b != 1516 {
			t.Errorf("%s: count %v bytes %v", tc.method, c, b)
		}
	}
}

func TestStreamInterceptorUpload(t *testing.T) {
	m := newTest(true)
	ic := m.StreamInterceptor()
	info := &grpc.StreamServerInfo{FullMethod: bufferv1.FileService_Upload_FullMethodName, IsClientStream: true}
	ss := &fakeStream{recv: []any{
		&bufferv1.UploadRequest{Msg: &bufferv1.UploadRequest_Header{Header: &bufferv1.FileHeader{}}},
		&bufferv1.UploadRequest{Msg: &bufferv1.UploadRequest_Chunk{Chunk: chunk(4096)}},
	}}
	err := ic(nil, ss, info, func(_ any, s grpc.ServerStream) error {
		var r bufferv1.UploadRequest
		for s.RecvMsg(&r) == nil {
		}
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	if c, b := testutil.ToFloat64(m.filesUploaded), testutil.ToFloat64(m.filesUploadedBytes); c != 1 || b != 4096 {
		t.Fatalf("count %v bytes %v", c, b)
	}
}

func TestStreamInterceptorOtherMethodNotWrapped(t *testing.T) {
	m := newTest(true)
	ic := m.StreamInterceptor()
	ss := &fakeStream{}
	info := &grpc.StreamServerInfo{FullMethod: bufferv1.EventService_Subscribe_FullMethodName, IsServerStream: true}
	err := ic(nil, ss, info, func(_ any, s grpc.ServerStream) error {
		if s != grpc.ServerStream(ss) {
			t.Error("stream wrapped")
		}
		return status.Error(codes.Unavailable, "bye")
	})
	if status.Code(err) != codes.Unavailable {
		t.Fatal(err)
	}
	if v := testutil.ToFloat64(m.rpcTotal.WithLabelValues(info.FullMethod, "Unavailable")); v != 1 {
		t.Fatalf("rpc = %v", v)
	}
}

// --- event counters ---

func TestEventCountersAndNil(t *testing.T) {
	var nilM *Metrics
	nilM.ConfigReload(true)
	nilM.JanitorRun(time.Second, time.Now())
	nilM.JanitorDeleted(DeletedClips, 1)

	m := newTest(true)
	m.ConfigReload(true)
	m.ConfigReload(false)
	m.ConfigReload(false)
	m.JanitorRun(250*time.Millisecond, time.Unix(1700000000, 0))
	m.JanitorDeleted(DeletedClips, 3)
	m.JanitorDeleted(DeletedFiles, 0)
	m.JanitorDeleted(DeletedNamespaces, 1)
	want := `
# HELP buffer_config_reloads_total Config file reloads by result (failure: the previous config stays in effect).
# TYPE buffer_config_reloads_total counter
buffer_config_reloads_total{result="failure"} 2
buffer_config_reloads_total{result="success"} 1
# HELP buffer_janitor_deleted_total Items deleted by the janitor: expired clips, expired sensitive clips, expired files, expired partial uploads, data of removed namespaces.
# TYPE buffer_janitor_deleted_total counter
buffer_janitor_deleted_total{kind="clips"} 3
buffer_janitor_deleted_total{kind="files"} 0
buffer_janitor_deleted_total{kind="namespaces"} 1
buffer_janitor_deleted_total{kind="partial_uploads"} 0
buffer_janitor_deleted_total{kind="sensitive_clips"} 0
# HELP buffer_janitor_last_run_timestamp_seconds Unix time of the end of the last janitor sweep.
# TYPE buffer_janitor_last_run_timestamp_seconds gauge
buffer_janitor_last_run_timestamp_seconds 1.7e+09
# HELP buffer_janitor_runs_total Janitor sweeps (expiry of clips, files, tokens and removed namespaces).
# TYPE buffer_janitor_runs_total counter
buffer_janitor_runs_total 1
# HELP buffer_login_attempts_total Login RPCs by result: success, failure (bad credentials, invalid request, device limit, ...) or rate_limited.
# TYPE buffer_login_attempts_total counter
buffer_login_attempts_total{result="failure"} 0
buffer_login_attempts_total{result="rate_limited"} 0
buffer_login_attempts_total{result="success"} 0
`
	if err := testutil.GatherAndCompare(m.Registry(), strings.NewReader(want),
		"buffer_config_reloads_total", "buffer_janitor_deleted_total", "buffer_janitor_last_run_timestamp_seconds",
		"buffer_janitor_runs_total", "buffer_login_attempts_total"); err != nil {
		t.Fatal(err)
	}
	if n := testutil.CollectAndCount(m.janitorDuration); n != 1 {
		t.Fatal(n)
	}
}

func TestBuildInfoAndRuntimeCollectors(t *testing.T) {
	m := New(Options{})
	mfs, err := m.Registry().Gather()
	if err != nil {
		t.Fatal(err)
	}
	names := map[string]bool{}
	for _, mf := range mfs {
		names[mf.GetName()] = true
		if mf.GetName() == "buffer_build_info" {
			l := mf.GetMetric()[0].GetLabel()
			if l[1].GetName() != "version" || l[1].GetValue() != "dev" || !strings.HasPrefix(l[0].GetValue(), "go") {
				t.Fatalf("build info labels %v", l)
			}
		}
	}
	for _, n := range []string{"buffer_build_info", "go_goroutines", "process_start_time_seconds"} {
		if !names[n] {
			t.Errorf("missing %s", n)
		}
	}
}

// --- collector ---

type fakeSource struct {
	ns     []NamespaceStats
	tiers  []TierStats
	nsErr  error
	tierEr error
}

func (f *fakeSource) NamespaceStats() ([]NamespaceStats, error) { return f.ns, f.nsErr }
func (f *fakeSource) TierStats() ([]TierStats, error)           { return f.tiers, f.tierEr }

func sampleSource() *fakeSource {
	return &fakeSource{
		ns: []NamespaceStats{
			{Name: "family", Subscribers: 3, OnlineDevices: 2, Devices: 4, Files: 5, FilesUsedBytes: 1000, FilesQuotaBytes: 2048, Uploads: 2, ReservedBytes: 300},
			{Name: "work", Subscribers: 1, OnlineDevices: 1, Devices: 1, FilesQuotaBytes: 2048},
		},
		tiers: []TierStats{
			{Name: "database", UsedBytes: 32768, FreeBytes: 1 << 30, HasFree: true},
			{Name: "large", UsedBytes: 0},
			{Name: "primary", UsedBytes: 1000, FreeBytes: 1 << 30, HasFree: true},
		},
	}
}

const gaugeNames = "buffer_namespaces buffer_event_subscribers buffer_online_devices buffer_devices buffer_files " +
	"buffer_files_used_bytes buffer_files_quota_bytes buffer_file_uploads buffer_files_reserved_bytes buffer_storage_used_bytes buffer_storage_free_bytes"

const tierText = `
# HELP buffer_storage_free_bytes Free bytes on the filesystem of each storage tier.
# TYPE buffer_storage_free_bytes gauge
buffer_storage_free_bytes{tier="database"} 1.073741824e+09
buffer_storage_free_bytes{tier="primary"} 1.073741824e+09
# HELP buffer_storage_used_bytes Bytes stored by the server per storage tier (file ciphertext; database file size).
# TYPE buffer_storage_used_bytes gauge
buffer_storage_used_bytes{tier="database"} 32768
buffer_storage_used_bytes{tier="large"} 0
buffer_storage_used_bytes{tier="primary"} 1000
`

func TestCollectorWithNamespaceLabels(t *testing.T) {
	m := newTest(true)
	if err := m.RegisterSource(sampleSource()); err != nil {
		t.Fatal(err)
	}
	want := `
# HELP buffer_devices Registered, non-revoked devices.
# TYPE buffer_devices gauge
buffer_devices{namespace="family"} 4
buffer_devices{namespace="work"} 1
# HELP buffer_event_subscribers Open event (Subscribe) streams.
# TYPE buffer_event_subscribers gauge
buffer_event_subscribers{namespace="family"} 3
buffer_event_subscribers{namespace="work"} 1
# HELP buffer_files Live files of the files feed.
# TYPE buffer_files gauge
buffer_files{namespace="family"} 5
buffer_files{namespace="work"} 0
# HELP buffer_file_uploads Uploads in progress and resumable partial uploads holding a quota reservation.
# TYPE buffer_file_uploads gauge
buffer_file_uploads{namespace="family"} 2
buffer_file_uploads{namespace="work"} 0
# HELP buffer_files_quota_bytes Files quota (effective limits.files_quota_mb of the namespace).
# TYPE buffer_files_quota_bytes gauge
buffer_files_quota_bytes{namespace="family"} 2048
buffer_files_quota_bytes{namespace="work"} 2048
# HELP buffer_files_used_bytes Files quota used (sum of file quota charges).
# TYPE buffer_files_used_bytes gauge
buffer_files_used_bytes{namespace="family"} 1000
buffer_files_used_bytes{namespace="work"} 0
# HELP buffer_files_reserved_bytes Files quota reserved by uploads in progress and resumable partial uploads (not in files_used_bytes).
# TYPE buffer_files_reserved_bytes gauge
buffer_files_reserved_bytes{namespace="family"} 300
buffer_files_reserved_bytes{namespace="work"} 0
# HELP buffer_namespaces Configured namespaces.
# TYPE buffer_namespaces gauge
buffer_namespaces 2
# HELP buffer_online_devices Devices with at least one open event stream.
# TYPE buffer_online_devices gauge
buffer_online_devices{namespace="family"} 2
buffer_online_devices{namespace="work"} 1
` + tierText
	if err := testutil.GatherAndCompare(m.Registry(), strings.NewReader(want), strings.Fields(gaugeNames)...); err != nil {
		t.Fatal(err)
	}
}

func TestCollectorWithoutNamespaceLabels(t *testing.T) {
	m := newTest(false)
	if err := m.RegisterSource(sampleSource()); err != nil {
		t.Fatal(err)
	}
	if m.NamespaceLabels() {
		t.Fatal("labels on")
	}
	want := `
# HELP buffer_devices Registered, non-revoked devices.
# TYPE buffer_devices gauge
buffer_devices 5
# HELP buffer_event_subscribers Open event (Subscribe) streams.
# TYPE buffer_event_subscribers gauge
buffer_event_subscribers 4
# HELP buffer_files Live files of the files feed.
# TYPE buffer_files gauge
buffer_files 5
# HELP buffer_file_uploads Uploads in progress and resumable partial uploads holding a quota reservation.
# TYPE buffer_file_uploads gauge
buffer_file_uploads 2
# HELP buffer_files_quota_bytes Files quota (effective limits.files_quota_mb of the namespace).
# TYPE buffer_files_quota_bytes gauge
buffer_files_quota_bytes 4096
# HELP buffer_files_used_bytes Files quota used (sum of file quota charges).
# TYPE buffer_files_used_bytes gauge
buffer_files_used_bytes 1000
# HELP buffer_files_reserved_bytes Files quota reserved by uploads in progress and resumable partial uploads (not in files_used_bytes).
# TYPE buffer_files_reserved_bytes gauge
buffer_files_reserved_bytes 300
# HELP buffer_namespaces Configured namespaces.
# TYPE buffer_namespaces gauge
buffer_namespaces 2
# HELP buffer_online_devices Devices with at least one open event stream.
# TYPE buffer_online_devices gauge
buffer_online_devices 3
` + tierText
	if err := testutil.GatherAndCompare(m.Registry(), strings.NewReader(want), strings.Fields(gaugeNames)...); err != nil {
		t.Fatal(err)
	}
	// No namespace name anywhere in the output.
	body := scrape(t, NewHandler(HandlerOptions{Gatherer: m.Registry()}), "")
	if strings.Contains(body, "family") || strings.Contains(body, "namespace=") {
		t.Fatalf("namespace leaked:\n%s", body)
	}
}

func TestCollectorSourceErrors(t *testing.T) {
	m := newTest(true)
	src := sampleSource()
	src.nsErr = errors.New("store closed")
	if err := m.RegisterSource(src); err != nil {
		t.Fatal(err)
	}
	if _, err := m.Registry().Gather(); err == nil || !strings.Contains(err.Error(), "store closed") {
		t.Fatalf("gather error = %v", err)
	}
	// The handler still serves the rest (ContinueOnError).
	body := scrape(t, NewHandler(HandlerOptions{Gatherer: m.Registry()}), "")
	if strings.Contains(body, "buffer_devices") || !strings.Contains(body, `buffer_storage_used_bytes{tier="primary"} 1000`) {
		t.Fatalf("body:\n%s", body)
	}
	src.nsErr, src.tierEr = nil, errors.New("disk gone")
	body = scrape(t, NewHandler(HandlerOptions{Gatherer: m.Registry()}), "")
	if strings.Contains(body, "buffer_storage_used_bytes") || !strings.Contains(body, `buffer_devices{namespace="work"} 1`) {
		t.Fatalf("body:\n%s", body)
	}
}

// --- HTTP ---

func get(t *testing.T, h http.Handler, method, path, auth string) *httptest.ResponseRecorder {
	t.Helper()
	req := httptest.NewRequest(method, path, nil)
	if auth != "" {
		req.Header.Set("Authorization", auth)
	}
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec
}

func scrape(t *testing.T, h http.Handler, auth string) string {
	t.Helper()
	rec := get(t, h, http.MethodGet, "/metrics", auth)
	if rec.Code != http.StatusOK {
		t.Fatalf("/metrics: %d %s", rec.Code, rec.Body)
	}
	return rec.Body.String()
}

func TestHealthz(t *testing.T) {
	h := NewHandler(HandlerOptions{Gatherer: newTest(true).Registry(), Token: "0123456789abcdef",
		Checks: []Check{{Name: "x", Run: func(context.Context) error { return errors.New("down") }}}})
	// Liveness needs no token and ignores readiness.
	rec := get(t, h, http.MethodGet, "/healthz", "")
	if rec.Code != http.StatusOK || rec.Body.String() != "ok\n" {
		t.Fatalf("%d %q", rec.Code, rec.Body)
	}
	if rec := get(t, h, http.MethodHead, "/healthz", ""); rec.Code != http.StatusOK {
		t.Fatalf("HEAD %d", rec.Code)
	}
	if rec := get(t, h, http.MethodPost, "/healthz", ""); rec.Code != http.StatusMethodNotAllowed {
		t.Fatalf("POST %d", rec.Code)
	}
	if rec := get(t, h, http.MethodGet, "/", ""); rec.Code != http.StatusNotFound {
		t.Fatalf("/ %d", rec.Code)
	}
}

func TestReadyz(t *testing.T) {
	var storeErr error
	h := NewHandler(HandlerOptions{Gatherer: newTest(true).Registry(), Token: "0123456789abcdef", Checks: []Check{
		{Name: "config", Run: func(context.Context) error { return nil }},
		{Name: "store", Run: func(context.Context) error { return storeErr }},
	}})
	rec := get(t, h, http.MethodGet, "/readyz", "")
	if rec.Code != http.StatusOK || rec.Header().Get("Content-Type") != "application/json" {
		t.Fatalf("%d %s", rec.Code, rec.Body)
	}
	if got := strings.TrimSpace(rec.Body.String()); got != `{"status":"ready","checks":{"config":"ok","store":"ok"}}` {
		t.Fatal(got)
	}
	storeErr = errors.New("database not open")
	rec = get(t, h, http.MethodGet, "/readyz", "")
	if rec.Code != http.StatusServiceUnavailable {
		t.Fatalf("%d", rec.Code)
	}
	if got := strings.TrimSpace(rec.Body.String()); got != `{"status":"not ready","checks":{"config":"ok","store":"database not open"}}` {
		t.Fatal(got)
	}
}

func TestReadyzTimeout(t *testing.T) {
	h := NewHandler(HandlerOptions{Gatherer: newTest(true).Registry(), CheckTimeout: time.Millisecond, Checks: []Check{
		{Name: "slow", Run: func(ctx context.Context) error { <-ctx.Done(); return nil }},
		{Name: "after", Run: func(context.Context) error { return nil }},
	}})
	rec := get(t, h, http.MethodGet, "/readyz", "")
	if rec.Code != http.StatusServiceUnavailable || !strings.Contains(rec.Body.String(), `"slow":"context deadline exceeded"`) ||
		!strings.Contains(rec.Body.String(), `"after":"context deadline exceeded"`) {
		t.Fatalf("%d %s", rec.Code, rec.Body)
	}
}

func TestMetricsToken(t *testing.T) {
	const tok = "0123456789abcdef-secret"
	m := newTest(true)
	h := NewHandler(HandlerOptions{Gatherer: m.Registry(), Token: tok})
	for _, auth := range []string{"", "Bearer", "Bearer ", "Bearer wrong-token-xxxxxxxxx", "Basic " + tok, "bearer " + tok, "Bearer " + tok + "x"} {
		rec := get(t, h, http.MethodGet, "/metrics", auth)
		if rec.Code != http.StatusUnauthorized || rec.Header().Get("WWW-Authenticate") == "" {
			t.Errorf("auth %q: %d", auth, rec.Code)
		}
		if strings.Contains(rec.Body.String(), "buffer_") {
			t.Errorf("auth %q: metrics leaked", auth)
		}
	}
	body := scrape(t, h, "Bearer "+tok)
	if !strings.Contains(body, `buffer_build_info{goversion=`) || !strings.Contains(body, `version="1.2.3"`) {
		t.Fatalf("body:\n%s", body)
	}
	// Without a token /metrics is open.
	scrape(t, NewHandler(HandlerOptions{Gatherer: m.Registry()}), "")
}

func TestServerLifecycle(t *testing.T) {
	s, err := Listen("127.0.0.1:0", NewHandler(HandlerOptions{Gatherer: newTest(true).Registry()}))
	if err != nil {
		t.Fatal(err)
	}
	done := make(chan error, 1)
	go func() { done <- s.Serve() }()
	resp, err := http.Get("http://" + s.Addr().String() + "/healthz")
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatal(resp.Status)
	}
	if err := s.Shutdown(context.Background()); err != nil {
		t.Fatal(err)
	}
	if err := <-done; err != nil {
		t.Fatalf("Serve after Shutdown: %v", err)
	}
	// A listener that never served is released by Close.
	s2, err := Listen("127.0.0.1:0", http.NotFoundHandler())
	if err != nil {
		t.Fatal(err)
	}
	addr := s2.Addr().String()
	if err := s2.Close(); err != nil {
		t.Fatal(err)
	}
	s3, err := Listen(addr, http.NotFoundHandler())
	if err != nil {
		t.Fatalf("address not released: %v", err)
	}
	s3.Close()
	if _, err := Listen("256.0.0.1:1", http.NotFoundHandler()); err == nil {
		t.Fatal("bad address accepted")
	}
}
