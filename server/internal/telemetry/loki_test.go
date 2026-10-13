package telemetry

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/prometheus/client_golang/prometheus/testutil"
	"google.golang.org/protobuf/types/known/timestamppb"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/config"
)

type pushReq struct {
	path, tenant, ctype string
	body                lokiPush
	raw                 string
}

// fakeLoki records pushes; status decides the response of the n-th call
// (0-based).
type fakeLoki struct {
	*httptest.Server
	mu     sync.Mutex
	pushes []pushReq
	status func(n int) int
}

func newFakeLoki(t *testing.T, status func(n int) int) *fakeLoki {
	l := &fakeLoki{status: status}
	l.Server = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		raw, _ := io.ReadAll(r.Body)
		var p lokiPush
		if err := json.Unmarshal(raw, &p); err != nil {
			t.Errorf("bad push body: %v", err)
		}
		l.mu.Lock()
		n := len(l.pushes)
		l.pushes = append(l.pushes, pushReq{path: r.URL.Path, tenant: r.Header.Get("X-Scope-OrgID"), ctype: r.Header.Get("Content-Type"), body: p, raw: string(raw)})
		l.mu.Unlock()
		code := http.StatusNoContent
		if l.status != nil {
			code = l.status(n)
		}
		w.WriteHeader(code)
	}))
	t.Cleanup(l.Close)
	return l
}

func (l *fakeLoki) calls() []pushReq {
	l.mu.Lock()
	defer l.mu.Unlock()
	return append([]pushReq(nil), l.pushes...)
}

func lokiFixture(t *testing.T, l *fakeLoki, nsLabels bool, lo LokiOptions) *fixture {
	if lo.FlushInterval == 0 {
		lo.FlushInterval = time.Hour // flushes only by batch size or Close
	}
	if lo.RetryDelay == 0 {
		lo.RetryDelay = time.Millisecond
	}
	return newFixture(t, Options{Config: config.Telemetry{Enabled: true, LokiURL: l.URL + "/", LokiTenant: "tenant-1"},
		NamespaceLabels: nsLabels, Loki: lo})
}

func errReq(n int) *bufferv1.ReportRequest {
	req := &bufferv1.ReportRequest{Client: client(bufferv1.Platform_PLATFORM_MACOS, "1.6.0+7")}
	for i := range n {
		req.Errors = append(req.Errors, &bufferv1.ErrorReport{
			Kind: bufferv1.ErrorKind_ERROR_KIND_DART_EXCEPTION, Type: "StateError", Message: "Bad state #" + strconv.Itoa(i),
			StackTrace: "#0 f (a.dart:1)", Fingerprint: "00ff", Count: 0,
			OccurredAt: timestamppb.New(time.Date(2026, 10, 1, 0, 0, 0, 0, time.UTC)),
		})
	}
	return req
}

func TestLokiPush(t *testing.T) {
	l := newFakeLoki(t, nil)
	f := lokiFixture(t, l, true, LokiOptions{})
	req := errReq(2)
	req.Errors[1].Kind = bufferv1.ErrorKind_ERROR_KIND_NATIVE_CRASH
	req.Errors[1].AppVersion = "1.5.0-rc.1+9"
	req.Errors[1].Fatal = true
	req.Errors[1].Count = 4
	if _, err := f.report(testDevice, req); err != nil {
		t.Fatal(err)
	}
	if err := f.svc.Close(context.Background()); err != nil {
		t.Fatal(err)
	}
	calls := l.calls()
	if len(calls) != 1 {
		t.Fatalf("%d pushes", len(calls))
	}
	c := calls[0]
	if c.path != "/loki/api/v1/push" || c.tenant != "tenant-1" || c.ctype != "application/json" {
		t.Fatalf("%+v", c)
	}
	if strings.Contains(c.raw, testDevice) {
		t.Fatal("raw device id sent to Loki")
	}
	if len(c.body.Streams) != 2 {
		t.Fatalf("streams: %s", c.raw)
	}
	want := []map[string]string{
		{"job": "buffer-client", "platform": "macos", "app_version": "1.6.0", "kind": "dart_exception", "namespace": "family"},
		{"job": "buffer-client", "platform": "macos", "app_version": "1.5.0-rc.1", "kind": "native_crash", "namespace": "family"},
	}
	recv := f.clock.Now().UnixNano()
	for i, st := range c.body.Streams {
		if len(st.Stream) != len(want[i]) {
			t.Errorf("stream %d labels %v", i, st.Stream)
		}
		for k, v := range want[i] {
			if st.Stream[k] != v {
				t.Errorf("stream %d label %s = %q, want %q", i, k, st.Stream[k], v)
			}
		}
		if len(st.Values) != 1 {
			t.Fatalf("stream %d values %v", i, st.Values)
		}
		// Server receive time, strictly increasing.
		if ts, _ := strconv.ParseInt(st.Values[0][0], 10, 64); ts != recv+int64(i) {
			t.Errorf("stream %d ts %d, want %d", i, ts, recv+int64(i))
		}
	}
	var line map[string]any
	if err := json.Unmarshal([]byte(c.body.Streams[1].Values[0][1]), &line); err != nil {
		t.Fatal(err)
	}
	wantLine := map[string]any{
		"kind": "native_crash", "type": "StateError", "message": "Bad state #1", "stack": "#0 f (a.dart:1)",
		"fingerprint": "00ff", "count": 4.0, "fatal": true, "occurred_at": "2026-10-01T00:00:00Z",
		"app_version": "1.5.0-rc.1+9", "client_app_version": "1.6.0+7", "platform": "macos", "os_version": "14",
		"device_model": "Pixel 8", "core_version": "1.6.0", "build_mode": "release",
		"device": DeviceHash(testSecret, testNS, testDevice), "namespace": "family",
	}
	if len(line) != len(wantLine) {
		t.Errorf("line fields %v", line)
	}
	for k, v := range wantLine {
		if line[k] != v {
			t.Errorf("line %s = %v, want %v", k, line[k], v)
		}
	}
	var first ErrorLine
	_ = json.Unmarshal([]byte(c.body.Streams[0].Values[0][1]), &first)
	if first.Count != 1 || first.AppVersion != "1.6.0+7" || first.Fatal {
		t.Errorf("first line %+v", first)
	}
	wantLines(t, f.scrape(t),
		`buffer_telemetry_loki_entries_total{result="sent"} 2`,
		`buffer_telemetry_loki_entries_total{result="dropped_queue_full"} 0`,
		`buffer_telemetry_loki_entries_total{result="dropped_push_failed"} 0`,
		`buffer_client_errors_total{app_version="1.5.0-rc.1",kind="native_crash",namespace="family",platform="macos"} 4`)
	if strings.Contains(f.logs.String(), "client error report") {
		t.Fatal("logged although Loki is configured")
	}
}

func TestLokiNoNamespace(t *testing.T) {
	l := newFakeLoki(t, nil)
	f := lokiFixture(t, l, false, LokiOptions{})
	if _, err := f.report(testDevice, errReq(1)); err != nil {
		t.Fatal(err)
	}
	_ = f.svc.Close(context.Background())
	calls := l.calls()
	if len(calls) != 1 || strings.Contains(calls[0].raw, "family") || strings.Contains(calls[0].raw, "namespace") {
		t.Fatalf("%+v", calls)
	}
	if _, ok := calls[0].body.Streams[0].Stream["namespace"]; ok {
		t.Fatal("namespace label")
	}
}

func TestLokiBatching(t *testing.T) {
	l := newFakeLoki(t, nil)
	f := lokiFixture(t, l, true, LokiOptions{BatchSize: 4})
	// 6 reports × 2 errors = 12 entries → 3 full batches, no timer needed.
	for i := range 6 {
		if _, err := f.svc.Report(as(testNS, "dev"+strconv.Itoa(i)), errReq(2)); err != nil {
			t.Fatal(err)
		}
	}
	deadline := time.Now().Add(5 * time.Second)
	for len(l.calls()) < 3 && time.Now().Before(deadline) {
		time.Sleep(5 * time.Millisecond)
	}
	calls := l.calls()
	if len(calls) != 3 {
		t.Fatalf("%d pushes", len(calls))
	}
	for _, c := range calls {
		n := 0
		for _, s := range c.body.Streams {
			n += len(s.Values)
		}
		if n != 4 || len(c.body.Streams) != 1 {
			t.Fatalf("batch of %d entries in %d streams", n, len(c.body.Streams))
		}
	}
}

func TestLokiFlushInterval(t *testing.T) {
	l := newFakeLoki(t, nil)
	f := lokiFixture(t, l, true, LokiOptions{FlushInterval: 20 * time.Millisecond})
	if _, err := f.report(testDevice, errReq(1)); err != nil {
		t.Fatal(err)
	}
	deadline := time.Now().Add(5 * time.Second)
	for len(l.calls()) == 0 && time.Now().Before(deadline) {
		time.Sleep(5 * time.Millisecond)
	}
	if len(l.calls()) != 1 {
		t.Fatal("not flushed by the timer")
	}
}

func TestLokiQueueOverflow(t *testing.T) {
	l := newFakeLoki(t, nil)
	// Not started: the queue cannot drain.
	g := New(Options{Config: config.Telemetry{Enabled: true, LokiURL: l.URL}, Secret: testSecret,
		Principal: func(context.Context) (string, string, bool) { return testNS, "a", true },
		Loki:      LokiOptions{QueueSize: 3, FlushInterval: time.Hour}})
	if _, err := g.Report(context.Background(), errReq(5)); err != nil {
		t.Fatal(err)
	}
	if got := countOf(t, g, LokiDroppedQueueFull); got != 2 {
		t.Fatalf("dropped %v", got)
	}
	g.Start()
	if err := g.Close(context.Background()); err != nil {
		t.Fatal(err)
	}
	if got := countOf(t, g, LokiSent); got != 3 {
		t.Fatalf("sent %v", got)
	}
	// After Close nothing is queued any more.
	g.sink.enqueue(errorEntry{})
	if got := countOf(t, g, LokiDroppedQueueFull); got != 3 {
		t.Fatalf("dropped after close %v", got)
	}
}

func countOf(t *testing.T, s *Service, result string) float64 {
	t.Helper()
	return testutil.ToFloat64(s.loki.WithLabelValues(result))
}

func TestLokiRetry(t *testing.T) {
	// One 5xx, then success: sent after a retry.
	l := newFakeLoki(t, func(n int) int {
		if n == 0 {
			return http.StatusServiceUnavailable
		}
		return http.StatusNoContent
	})
	f := lokiFixture(t, l, true, LokiOptions{})
	if _, err := f.report(testDevice, errReq(1)); err != nil {
		t.Fatal(err)
	}
	_ = f.svc.Close(context.Background())
	if len(l.calls()) != 2 {
		t.Fatalf("%d calls", len(l.calls()))
	}
	wantLines(t, f.scrape(t), `buffer_telemetry_loki_entries_total{result="sent"} 1`)
}

func TestLokiDropAfterFailures(t *testing.T) {
	for _, tc := range []struct {
		name  string
		code  int
		calls int
	}{
		{"5xx twice", http.StatusInternalServerError, 2},
		{"429 twice", http.StatusTooManyRequests, 2},
		{"4xx no retry", http.StatusBadRequest, 1},
	} {
		t.Run(tc.name, func(t *testing.T) {
			l := newFakeLoki(t, func(int) int { return tc.code })
			f := lokiFixture(t, l, true, LokiOptions{})
			if _, err := f.report(testDevice, errReq(2)); err != nil {
				t.Fatal(err)
			}
			_ = f.svc.Close(context.Background())
			if len(l.calls()) != tc.calls {
				t.Fatalf("%d calls", len(l.calls()))
			}
			wantLines(t, f.scrape(t), `buffer_telemetry_loki_entries_total{result="dropped_push_failed"} 2`,
				`buffer_telemetry_loki_entries_total{result="sent"} 0`)
			if !strings.Contains(f.logs.String(), "pushing client error reports to Loki failed") {
				t.Fatalf("no warning: %s", f.logs.String())
			}
		})
	}
}

func TestLokiNetworkError(t *testing.T) {
	l := newFakeLoki(t, nil)
	url := l.URL
	l.Close() // connection refused
	f := newFixture(t, Options{Config: config.Telemetry{Enabled: true, LokiURL: url}, NamespaceLabels: true,
		Loki: LokiOptions{FlushInterval: time.Hour, RetryDelay: time.Millisecond}})
	if _, err := f.report(testDevice, errReq(1)); err != nil {
		t.Fatal(err)
	}
	_ = f.svc.Close(context.Background())
	wantLines(t, f.scrape(t), `buffer_telemetry_loki_entries_total{result="dropped_push_failed"} 1`)
}

func TestLokiCloseDeadline(t *testing.T) {
	block := make(chan struct{})
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		select {
		case <-block:
		case <-r.Context().Done():
		}
	}))
	t.Cleanup(func() { close(block); srv.Close() })
	f := newFixture(t, Options{Config: config.Telemetry{Enabled: true, LokiURL: srv.URL}, NamespaceLabels: true,
		Loki: LokiOptions{FlushInterval: time.Hour}})
	if _, err := f.report(testDevice, errReq(1)); err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 50*time.Millisecond)
	defer cancel()
	start := time.Now()
	if err := f.svc.Close(ctx); err == nil {
		t.Fatal("Close ignored the deadline")
	}
	if time.Since(start) > 3*time.Second {
		t.Fatal("Close hung")
	}
	wantLines(t, f.scrape(t), `buffer_telemetry_loki_entries_total{result="dropped_push_failed"} 1`)
}
