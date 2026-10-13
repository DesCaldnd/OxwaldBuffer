package telemetry

import (
	"bytes"
	"context"
	"fmt"
	"log/slog"
	"math"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/prometheus/client_golang/prometheus"
	"github.com/prometheus/client_golang/prometheus/testutil"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"
	"google.golang.org/protobuf/types/known/timestamppb"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/apierr"
	"buffer/server/internal/config"
)

const (
	testNS     = "family"
	testDevice = "0190a5b2-7c3d-7e4f-8a9b-0c1d2e3f4a5b"
)

var testSecret = bytes.Repeat([]byte{7}, 32)

type clock struct {
	mu sync.Mutex
	t  time.Time
}

func (c *clock) Now() time.Time { c.mu.Lock(); defer c.mu.Unlock(); return c.t }
func (c *clock) Add(d time.Duration) {
	c.mu.Lock()
	c.t = c.t.Add(d)
	c.mu.Unlock()
}

type syncBuf struct {
	mu sync.Mutex
	b  bytes.Buffer
}

func (s *syncBuf) Write(p []byte) (int, error) { s.mu.Lock(); defer s.mu.Unlock(); return s.b.Write(p) }
func (s *syncBuf) String() string              { s.mu.Lock(); defer s.mu.Unlock(); return s.b.String() }

type fixture struct {
	svc   *Service
	reg   *prometheus.Registry
	clock *clock
	logs  *syncBuf
}

func newFixture(t *testing.T, o Options) *fixture {
	t.Helper()
	f := &fixture{reg: prometheus.NewRegistry(), clock: &clock{t: time.Date(2026, 10, 13, 12, 0, 0, 0, time.UTC)}, logs: &syncBuf{}}
	if o.Now == nil {
		o.Now = f.clock.Now
	}
	if o.Log == nil {
		o.Log = slog.New(slog.NewJSONHandler(f.logs, nil))
	}
	if o.Secret == nil {
		o.Secret = testSecret
	}
	if o.Principal == nil {
		o.Principal = func(ctx context.Context) (string, string, bool) {
			p, ok := ctx.Value(principalKey{}).([2]string)
			return p[0], p[1], ok
		}
	}
	f.svc = New(o)
	if err := f.svc.Register(f.reg); err != nil {
		t.Fatal(err)
	}
	f.svc.Start()
	t.Cleanup(func() { _ = f.svc.Close(context.Background()) })
	return f
}

type principalKey struct{}

func as(ns, dev string) context.Context {
	return context.WithValue(context.Background(), principalKey{}, [2]string{ns, dev})
}

func (f *fixture) report(dev string, req *bufferv1.ReportRequest) (*bufferv1.ReportResponse, error) {
	return f.svc.Report(as(testNS, dev), req)
}

// scrape returns the text exposition of the given metric families.
func (f *fixture) scrape(t *testing.T) string {
	t.Helper()
	mfs, err := f.reg.Gather()
	if err != nil {
		t.Fatal(err)
	}
	var b strings.Builder
	for _, mf := range mfs {
		for _, m := range mf.GetMetric() {
			var labels []string
			for _, l := range m.GetLabel() {
				labels = append(labels, fmt.Sprintf("%s=%q", l.GetName(), l.GetValue()))
			}
			lb := ""
			if len(labels) > 0 {
				lb = "{" + strings.Join(labels, ",") + "}"
			}
			switch {
			case m.Counter != nil:
				fmt.Fprintf(&b, "%s%s %g\n", mf.GetName(), lb, m.GetCounter().GetValue())
			case m.Gauge != nil:
				fmt.Fprintf(&b, "%s%s %g\n", mf.GetName(), lb, m.GetGauge().GetValue())
			case m.Histogram != nil:
				h := m.GetHistogram()
				fmt.Fprintf(&b, "%s_count%s %d\n", mf.GetName(), lb, h.GetSampleCount())
				fmt.Fprintf(&b, "%s_sum%s %g\n", mf.GetName(), lb, h.GetSampleSum())
				for _, bk := range h.GetBucket() {
					fmt.Fprintf(&b, "%s_bucket%s le=%g %d\n", mf.GetName(), lb, bk.GetUpperBound(), bk.GetCumulativeCount())
				}
			}
		}
	}
	return b.String()
}

func wantLines(t *testing.T, body string, lines ...string) {
	t.Helper()
	for _, l := range lines {
		if !strings.Contains(body, l+"\n") {
			t.Errorf("missing %q", l)
		}
	}
	if t.Failed() {
		t.Logf("metrics:\n%s", body)
	}
}

func client(p bufferv1.Platform, v string) *bufferv1.ClientInfo {
	return &bufferv1.ClientInfo{Platform: p, AppVersion: v, OsVersion: "14", CoreVersion: "1.6.0", DeviceModel: "Pixel 8", BuildMode: "release"}
}

func validReq() *bufferv1.ReportRequest {
	return &bufferv1.ReportRequest{Client: client(bufferv1.Platform_PLATFORM_ANDROID, "1.6.0+42")}
}

func fieldOf(err error) string { return apierr.MetadataOf(err)["field"] }

func TestReportUnauthenticated(t *testing.T) {
	f := newFixture(t, Options{Config: config.Telemetry{Enabled: true}, NamespaceLabels: true})
	_, err := f.svc.Report(context.Background(), validReq())
	if status.Code(err) != codes.Unauthenticated || apierr.ReasonOf(err) != bufferv1.ErrorReason_ERROR_REASON_TOKEN_MISSING {
		t.Fatal(err)
	}
	// Without a principal function at all.
	if _, err := New(Options{Config: config.Telemetry{Enabled: true}}).Report(context.Background(), validReq()); status.Code(err) != codes.Unauthenticated {
		t.Fatal(err)
	}
}

func TestReportValidation(t *testing.T) {
	long := func(n int) string { return strings.Repeat("a", n) }
	counters := func(n int) []*bufferv1.CounterValue {
		out := make([]*bufferv1.CounterValue, n)
		for i := range out {
			out[i] = &bufferv1.CounterValue{Name: "push", Reason: "ok", Value: 1}
		}
		return out
	}
	hist := func(mod func(h *bufferv1.HistogramValue)) []*bufferv1.HistogramValue {
		h := &bufferv1.HistogramValue{Name: "push_latency", BucketCounts: []uint64{0, 0, 0, 0, 1, 0, 0, 0, 0, 0}, SumSeconds: 1}
		mod(h)
		return []*bufferv1.HistogramValue{h}
	}
	errs := func(mod func(e *bufferv1.ErrorReport)) []*bufferv1.ErrorReport {
		e := &bufferv1.ErrorReport{Kind: bufferv1.ErrorKind_ERROR_KIND_DART_EXCEPTION, Type: "StateError", Fingerprint: "abc123"}
		mod(e)
		return []*bufferv1.ErrorReport{e}
	}
	cases := []struct {
		name  string
		mod   func(r *bufferv1.ReportRequest)
		field string
	}{
		{"no client", func(r *bufferv1.ReportRequest) { r.Client = nil }, "client"},
		{"platform unspecified", func(r *bufferv1.ReportRequest) { r.Client.Platform = 0 }, "client.platform"},
		{"platform unknown", func(r *bufferv1.ReportRequest) { r.Client.Platform = 99 }, "client.platform"},
		{"version empty", func(r *bufferv1.ReportRequest) { r.Client.AppVersion = "" }, "client.app_version"},
		{"version not semver", func(r *bufferv1.ReportRequest) { r.Client.AppVersion = "1.6" }, "client.app_version"},
		{"version leading zero", func(r *bufferv1.ReportRequest) { r.Client.AppVersion = "01.6.0" }, "client.app_version"},
		{"version too long", func(r *bufferv1.ReportRequest) { r.Client.AppVersion = "1.0.0-" + long(60) }, "client.app_version"},
		{"os version", func(r *bufferv1.ReportRequest) { r.Client.OsVersion = long(65) }, "client.os_version"},
		{"core version", func(r *bufferv1.ReportRequest) { r.Client.CoreVersion = long(33) }, "client.core_version"},
		{"device model", func(r *bufferv1.ReportRequest) { r.Client.DeviceModel = long(65) }, "client.device_model"},
		{"build mode", func(r *bufferv1.ReportRequest) { r.Client.BuildMode = long(17) }, "client.build_mode"},
		{"too many counters", func(r *bufferv1.ReportRequest) { r.Counters = counters(65) }, "counters"},
		{"counter name empty", func(r *bufferv1.ReportRequest) { r.Counters = []*bufferv1.CounterValue{{Name: ""}} }, "counters[0].name"},
		{"counter name charset", func(r *bufferv1.ReportRequest) {
			r.Counters = append(counters(1), &bufferv1.CounterValue{Name: "Push"})
		}, "counters[1].name"},
		{"counter name long", func(r *bufferv1.ReportRequest) { r.Counters = []*bufferv1.CounterValue{{Name: long(33)}} }, "counters[0].name"},
		{"counter reason charset", func(r *bufferv1.ReportRequest) {
			r.Counters = []*bufferv1.CounterValue{{Name: "push", Reason: "time-out"}}
		}, "counters[0].reason"},
		{"counter reason long", func(r *bufferv1.ReportRequest) {
			r.Counters = []*bufferv1.CounterValue{{Name: "push", Reason: long(33)}}
		}, "counters[0].reason"},
		{"counter value", func(r *bufferv1.ReportRequest) {
			r.Counters = []*bufferv1.CounterValue{{Name: "push", Reason: "ok", Value: 1_000_001}}
		}, "counters[0].value"},
		{"too many histograms", func(r *bufferv1.ReportRequest) {
			for range 17 {
				r.Histograms = append(r.Histograms, hist(func(*bufferv1.HistogramValue) {})...)
			}
		}, "histograms"},
		{"histogram name", func(r *bufferv1.ReportRequest) {
			r.Histograms = hist(func(h *bufferv1.HistogramValue) { h.Name = "a b" })
		}, "histograms[0].name"},
		{"histogram 9 buckets", func(r *bufferv1.ReportRequest) {
			r.Histograms = hist(func(h *bufferv1.HistogramValue) { h.BucketCounts = h.BucketCounts[:9] })
		}, "histograms[0].bucket_counts"},
		{"histogram 11 buckets", func(r *bufferv1.ReportRequest) {
			r.Histograms = hist(func(h *bufferv1.HistogramValue) { h.BucketCounts = append(h.BucketCounts, 0) })
		}, "histograms[0].bucket_counts"},
		{"histogram sum negative", func(r *bufferv1.ReportRequest) {
			r.Histograms = hist(func(h *bufferv1.HistogramValue) { h.SumSeconds = -1 })
		}, "histograms[0].sum_seconds"},
		{"histogram sum NaN", func(r *bufferv1.ReportRequest) {
			r.Histograms = hist(func(h *bufferv1.HistogramValue) { h.SumSeconds = math.NaN() })
		}, "histograms[0].sum_seconds"},
		{"histogram sum Inf", func(r *bufferv1.ReportRequest) {
			r.Histograms = hist(func(h *bufferv1.HistogramValue) { h.SumSeconds = math.Inf(1) })
		}, "histograms[0].sum_seconds"},
		{"histogram bucket count too large", func(r *bufferv1.ReportRequest) {
			r.Histograms = hist(func(h *bufferv1.HistogramValue) { h.BucketCounts[9] = math.MaxUint64 })
		}, "histograms[0].bucket_counts"},
		{"histogram sum too large for its observations", func(r *bufferv1.ReportRequest) {
			r.Histograms = hist(func(h *bufferv1.HistogramValue) { h.SumSeconds = 1e300 })
		}, "histograms[0].sum_seconds"},
		{"histogram sum without observations", func(r *bufferv1.ReportRequest) {
			r.Histograms = hist(func(h *bufferv1.HistogramValue) { h.BucketCounts = make([]uint64, 10) })
		}, "histograms[0].sum_seconds"},
		{"too many errors", func(r *bufferv1.ReportRequest) {
			for range 21 {
				r.Errors = append(r.Errors, errs(func(*bufferv1.ErrorReport) {})...)
			}
		}, "errors"},
		{"error kind", func(r *bufferv1.ReportRequest) { r.Errors = errs(func(e *bufferv1.ErrorReport) { e.Kind = 0 }) }, "errors[0].kind"},
		{"error type", func(r *bufferv1.ReportRequest) { r.Errors = errs(func(e *bufferv1.ErrorReport) { e.Type = long(129) }) }, "errors[0].type"},
		{"error message", func(r *bufferv1.ReportRequest) {
			r.Errors = errs(func(e *bufferv1.ErrorReport) { e.Message = long(1025) })
		}, "errors[0].message"},
		{"error stack", func(r *bufferv1.ReportRequest) {
			r.Errors = errs(func(e *bufferv1.ErrorReport) { e.StackTrace = long(16<<10 + 1) })
		}, "errors[0].stack_trace"},
		{"error fingerprint hex", func(r *bufferv1.ReportRequest) {
			r.Errors = errs(func(e *bufferv1.ErrorReport) { e.Fingerprint = "xyz" })
		}, "errors[0].fingerprint"},
		{"error fingerprint long", func(r *bufferv1.ReportRequest) {
			r.Errors = errs(func(e *bufferv1.ErrorReport) { e.Fingerprint = strings.Repeat("a", 65) })
		}, "errors[0].fingerprint"},
		{"error app version", func(r *bufferv1.ReportRequest) {
			r.Errors = errs(func(e *bufferv1.ErrorReport) { e.AppVersion = "latest" })
		}, "errors[0].app_version"},
		{"error occurred_at", func(r *bufferv1.ReportRequest) {
			r.Errors = errs(func(e *bufferv1.ErrorReport) { e.OccurredAt = &timestamppb.Timestamp{Nanos: -1} })
		}, "errors[0].occurred_at"},
	}
	f := newFixture(t, Options{Config: config.Telemetry{Enabled: true}, NamespaceLabels: true})
	for i, tc := range cases {
		req := validReq()
		tc.mod(req)
		_, err := f.report(fmt.Sprintf("dev-%d", i), req) // fresh device: no rate limit
		if status.Code(err) != codes.InvalidArgument || apierr.ReasonOf(err) != bufferv1.ErrorReason_ERROR_REASON_MALFORMED_REQUEST ||
			fieldOf(err) != tc.field {
			t.Errorf("%s: got %v (field %q), want field %q", tc.name, err, fieldOf(err), tc.field)
		}
	}
	// Request size: an otherwise valid report over 512 KiB.
	big := validReq()
	for range 20 {
		big.Errors = append(big.Errors, &bufferv1.ErrorReport{Kind: bufferv1.ErrorKind_ERROR_KIND_OTHER,
			Message: strings.Repeat("я", 1024), StackTrace: strings.Repeat("я", 8<<10), Type: strings.Repeat("я", 128)})
	}
	// 20 × (16 KiB + 2 KiB + 256 B) ≈ 365 KiB: within limits.
	if _, err := f.report("dev-size-ok", big); err != nil {
		t.Fatalf("365 KiB report rejected: %v", err)
	}
	for range 64 {
		big.Counters = append(big.Counters, &bufferv1.CounterValue{Name: "x", Value: 1})
	}
	big.Histograms = nil
	// Push it over the size limit with unknown fields (forward-compatible
	// clients may send fields this server does not know).
	big.ProtoReflect().SetUnknown(append([]byte{0xfa, 0x3f /* field 1023, bytes */}, varint(200<<10)...))
	big.ProtoReflect().SetUnknown(append(big.ProtoReflect().GetUnknown(), bytes.Repeat([]byte{'x'}, 200<<10)...))
	if _, err := f.report("dev-size-big", big); fieldOf(err) != "request" {
		t.Fatalf("oversized report: %v", err)
	}
	body := f.scrape(t)
	if !strings.Contains(body, fmt.Sprintf(`buffer_telemetry_reports_total{result="invalid"} %d`, len(cases)+1)) {
		t.Errorf("invalid count:\n%s", grep(body, "telemetry_reports"))
	}
}

func varint(v uint64) []byte {
	var b []byte
	for v >= 0x80 {
		b = append(b, byte(v)|0x80)
		v >>= 7
	}
	return append(b, byte(v))
}

func grep(body, sub string) string {
	var out []string
	for _, l := range strings.Split(body, "\n") {
		if strings.Contains(l, sub) {
			out = append(out, l)
		}
	}
	return strings.Join(out, "\n")
}

func TestReportValidAccepted(t *testing.T) {
	f := newFixture(t, Options{Config: config.Telemetry{Enabled: true}, NamespaceLabels: true})
	req := validReq()
	req.Counters = []*bufferv1.CounterValue{{Name: "push", Reason: "ok", Value: 1_000_000}, {Name: "reconnect", Value: 0}}
	req.Errors = []*bufferv1.ErrorReport{{Kind: 42 /* newer kind */, Fingerprint: "ABCdef0123", AppVersion: "v1.5.0",
		OccurredAt: timestamppb.New(time.Unix(1, 0))}}
	resp, err := f.report(testDevice, req)
	if err != nil || resp.GetDisabled() || resp.GetNextReportSeconds() != 0 {
		t.Fatalf("%v %v", resp, err)
	}
	wantLines(t, f.scrape(t),
		`buffer_client_errors_total{app_version="1.5.0",kind="other",namespace="family",platform="android"} 1`,
		`buffer_telemetry_reports_total{result="accepted"} 1`)
}

func TestReportRateLimit(t *testing.T) {
	f := newFixture(t, Options{Config: config.Telemetry{Enabled: true}, NamespaceLabels: true})
	for i := range ReportsPerMinute {
		if _, err := f.report(testDevice, validReq()); err != nil {
			t.Fatalf("report %d: %v", i, err)
		}
	}
	_, err := f.report(testDevice, validReq())
	if status.Code(err) != codes.ResourceExhausted || apierr.ReasonOf(err) != bufferv1.ErrorReason_ERROR_REASON_RATE_LIMITED ||
		apierr.MetadataOf(err)["retry_after_seconds"] != "10" {
		t.Fatalf("7th report: %v %v", err, apierr.MetadataOf(err))
	}
	// Another device and the same device id in another namespace are not limited.
	if _, err := f.report("other-device", validReq()); err != nil {
		t.Fatal(err)
	}
	if _, err := f.svc.Report(as("work", testDevice), validReq()); err != nil {
		t.Fatal(err)
	}
	// A rate-limited report is not recorded.
	f.clock.Add(10 * time.Second)
	if _, err := f.report(testDevice, validReq()); err != nil {
		t.Fatalf("after refill: %v", err)
	}
	wantLines(t, f.scrape(t),
		`buffer_telemetry_reports_total{result="rate_limited"} 1`,
		`buffer_telemetry_reports_total{result="accepted"} 9`,
		`buffer_client_reports_total{app_version="1.6.0",namespace="family",platform="android"} 8`,
		`buffer_client_reports_total{app_version="1.6.0",namespace="work",platform="android"} 1`)
}

func TestReportDisabled(t *testing.T) {
	f := newFixture(t, Options{Config: config.Telemetry{Enabled: false}, NamespaceLabels: true})
	req := validReq()
	req.Counters = []*bufferv1.CounterValue{{Name: "push", Reason: "ok", Value: 3}}
	req.Errors = []*bufferv1.ErrorReport{{Kind: bufferv1.ErrorKind_ERROR_KIND_ANR}}
	for range ReportsPerMinute + 2 { // no rate limit either
		resp, err := f.report(testDevice, req)
		if err != nil || !resp.GetDisabled() {
			t.Fatalf("%v %v", resp, err)
		}
	}
	// Still authenticated.
	if _, err := f.svc.Report(context.Background(), req); status.Code(err) != codes.Unauthenticated {
		t.Fatal(err)
	}
	body := f.scrape(t)
	if strings.Contains(body, "buffer_client_") || strings.Contains(f.logs.String(), "client error report") {
		t.Fatalf("recorded while disabled:\n%s\n%s", body, f.logs.String())
	}
	wantLines(t, body, `buffer_telemetry_reports_total{result="disabled"} 8`)
	// Hot switch.
	f.svc.SetEnabled(true)
	if resp, err := f.report(testDevice, req); err != nil || resp.GetDisabled() {
		t.Fatalf("%v %v", resp, err)
	}
	wantLines(t, f.scrape(t), `buffer_client_pushes_total{app_version="1.6.0",namespace="family",platform="android",result="ok"} 3`)
	f.svc.SetEnabled(false)
	if resp, _ := f.report(testDevice, req); !resp.GetDisabled() || f.svc.Enabled() {
		t.Fatal("not disabled again")
	}
}

func TestReportMetricsExposition(t *testing.T) {
	f := newFixture(t, Options{Config: config.Telemetry{Enabled: true}, NamespaceLabels: true})
	req := &bufferv1.ReportRequest{
		Client: client(bufferv1.Platform_PLATFORM_IOS, "1.6.0-beta.1+build.7"),
		Counters: []*bufferv1.CounterValue{
			{Name: "push", Reason: "ok", Value: 5},
			{Name: "push", Reason: "timeout", Value: 2},
			{Name: "push", Reason: "ok", Value: 1},
			{Name: "pull", Reason: "network", Value: 1},
			{Name: "file_upload", Reason: "too_large", Value: 1},
			{Name: "file_download", Reason: "ok", Value: 4},
			{Name: "lan_delivery", Reason: "ok", Value: 3},
			{Name: "lan_delivery", Reason: "failed", Value: 1},
			{Name: "bt_delivery", Reason: "ok", Value: 2},
			{Name: "reconnect", Value: 2},
			{Name: "cache_restore", Reason: "hit", Value: 1},
			// Ignored: unknown names and reasons (forward compatibility).
			{Name: "teleport", Reason: "ok", Value: 9},
			{Name: "push", Reason: "cosmic_ray", Value: 9},
			{Name: "reconnect", Reason: "ok", Value: 9},
		},
		Histograms: []*bufferv1.HistogramValue{
			{Name: "push_latency", BucketCounts: []uint64{1, 2, 0, 0, 0, 0, 0, 0, 0, 1}, SumSeconds: 60.25},
			{Name: "startup_time", BucketCounts: []uint64{0, 0, 0, 0, 3, 0, 0, 0, 0, 0}, SumSeconds: 2.5},
			{Name: "frame_time", BucketCounts: make([]uint64, 10)},
		},
		Errors: []*bufferv1.ErrorReport{
			{Kind: bufferv1.ErrorKind_ERROR_KIND_NATIVE_CRASH, Count: 3, AppVersion: "1.5.2"},
			{Kind: bufferv1.ErrorKind_ERROR_KIND_FLUTTER_ERROR},
		},
	}
	if _, err := f.report(testDevice, req); err != nil {
		t.Fatal(err)
	}
	if _, err := f.report(testDevice, &bufferv1.ReportRequest{Client: req.Client,
		Histograms: req.Histograms[:1], Counters: req.Counters[:1]}); err != nil {
		t.Fatal(err)
	}
	body := f.scrape(t)
	const l = `app_version="1.6.0-beta.1",namespace="family",platform="ios"`
	wantLines(t, body,
		`buffer_client_reports_total{`+l+`} 2`,
		`buffer_client_active_devices{`+l+`} 1`,
		`buffer_client_pushes_total{`+l+`,result="ok"} 11`,
		`buffer_client_pushes_total{`+l+`,result="timeout"} 2`,
		`buffer_client_pushes_total{`+l+`,result="no_key"} 0`,
		`buffer_client_pulls_total{`+l+`,result="network"} 1`,
		`buffer_client_pulls_total{`+l+`,result="ok"} 0`,
		`buffer_client_file_uploads_total{`+l+`,result="too_large"} 1`,
		`buffer_client_file_downloads_total{`+l+`,result="ok"} 4`,
		`buffer_client_lan_deliveries_total{`+l+`,result="ok"} 3`,
		`buffer_client_lan_deliveries_total{`+l+`,result="failed"} 1`,
		`buffer_client_bt_deliveries_total{`+l+`,result="ok"} 2`,
		`buffer_client_reconnects_total{`+l+`} 2`,
		`buffer_client_cache_restores_total{`+l+`,result="hit"} 1`,
		`buffer_client_cache_restores_total{`+l+`,result="miss"} 0`,
		`buffer_client_push_duration_seconds_count{`+l+`} 8`,
		`buffer_client_push_duration_seconds_sum{`+l+`} 120.5`,
		`buffer_client_push_duration_seconds_bucket{`+l+`} le=0.05 2`,
		`buffer_client_push_duration_seconds_bucket{`+l+`} le=0.1 6`,
		`buffer_client_push_duration_seconds_bucket{`+l+`} le=30 6`,
		`buffer_client_startup_duration_seconds_count{`+l+`} 3`,
		`buffer_client_startup_duration_seconds_bucket{`+l+`} le=0.5 0`,
		`buffer_client_startup_duration_seconds_bucket{`+l+`} le=1 3`,
		`buffer_client_errors_total{app_version="1.5.2",kind="native_crash",namespace="family",platform="ios"} 3`,
		`buffer_client_errors_total{`+strings.Replace(l, `namespace`, `kind="flutter_error",namespace`, 1)+`} 1`,
		`buffer_client_errors_total{`+strings.Replace(l, `namespace`, `kind="anr",namespace`, 1)+`} 0`,
		`buffer_telemetry_ignored_samples_total 4`,
		`buffer_telemetry_reports_total{result="accepted"} 2`,
		`buffer_telemetry_reports_total{result="invalid"} 0`,
	)
	if strings.Contains(body, "teleport") || strings.Contains(body, "cosmic_ray") || strings.Contains(body, "frame_time") ||
		strings.Contains(body, testDevice) {
		t.Fatalf("unexpected content:\n%s", body)
	}
	// The standard text exposition is valid.
	if _, err := testutil.GatherAndCount(f.reg); err != nil {
		t.Fatal(err)
	}
	if err := testutil.GatherAndCompare(f.reg, strings.NewReader(`
# HELP buffer_client_reconnects_total Event stream re-establishments after a loss, reported by clients.
# TYPE buffer_client_reconnects_total counter
buffer_client_reconnects_total{app_version="1.6.0-beta.1",namespace="family",platform="ios"} 2
`), "buffer_client_reconnects_total"); err != nil {
		t.Fatal(err)
	}
}

func TestActiveDevices(t *testing.T) {
	f := newFixture(t, Options{Config: config.Telemetry{Enabled: true}, NamespaceLabels: true, MaxDevices: 3})
	for i := range 3 {
		if _, err := f.report(fmt.Sprintf("dev-%d", i), validReq()); err != nil {
			t.Fatal(err)
		}
	}
	// A device that upgrades moves to the new version.
	f.clock.Add(time.Hour)
	if _, err := f.report("dev-0", &bufferv1.ReportRequest{Client: client(bufferv1.Platform_PLATFORM_ANDROID, "1.7.0")}); err != nil {
		t.Fatal(err)
	}
	// Beyond the cap a new device is not tracked.
	if _, err := f.report("dev-3", validReq()); err != nil {
		t.Fatal(err)
	}
	wantLines(t, f.scrape(t),
		`buffer_client_active_devices{app_version="1.6.0",namespace="family",platform="android"} 2`,
		`buffer_client_active_devices{app_version="1.7.0",namespace="family",platform="android"} 1`,
		`buffer_client_reports_total{app_version="1.6.0",namespace="family",platform="android"} 4`)
	// After 24 h the first ones expire, making room for new devices.
	f.clock.Add(23*time.Hour + time.Minute)
	if _, err := f.report("dev-4", validReq()); err != nil {
		t.Fatal(err)
	}
	wantLines(t, f.scrape(t),
		`buffer_client_active_devices{app_version="1.6.0",namespace="family",platform="android"} 1`,
		`buffer_client_active_devices{app_version="1.7.0",namespace="family",platform="android"} 1`)
	f.clock.Add(2 * time.Hour)
	wantLines(t, f.scrape(t),
		`buffer_client_active_devices{app_version="1.6.0",namespace="family",platform="android"} 1`,
		`buffer_client_active_devices{app_version="1.7.0",namespace="family",platform="android"} 0`)
}

func TestVersionCardinalityCap(t *testing.T) {
	f := newFixture(t, Options{Config: config.Telemetry{Enabled: true}, NamespaceLabels: true})
	for i := range DefaultMaxVersions + 2 {
		req := &bufferv1.ReportRequest{Client: client(bufferv1.Platform_PLATFORM_LINUX, fmt.Sprintf("1.%d.0+b%d", i, i))}
		if i == DefaultMaxVersions+1 {
			req.Client.AppVersion = "1.0.0" // a known version stays itself
			req.Errors = []*bufferv1.ErrorReport{{Kind: bufferv1.ErrorKind_ERROR_KIND_ANR, AppVersion: "9.9.9"}}
		}
		if _, err := f.report(fmt.Sprintf("dev-%d", i), req); err != nil {
			t.Fatal(err)
		}
	}
	body := f.scrape(t)
	wantLines(t, body,
		`buffer_client_reports_total{app_version="1.31.0",namespace="family",platform="linux"} 1`,
		`buffer_client_reports_total{app_version="other",namespace="family",platform="linux"} 1`,
		`buffer_client_reports_total{app_version="1.0.0",namespace="family",platform="linux"} 2`,
		`buffer_client_errors_total{app_version="other",kind="anr",namespace="family",platform="linux"} 1`)
	if strings.Contains(body, `"1.32.0"`) || strings.Contains(body, "9.9.9") {
		t.Fatalf("33rd version exported:\n%s", body)
	}
	versions := map[string]bool{}
	for _, l := range strings.Split(grep(body, "buffer_client_reports_total"), "\n") {
		i := strings.Index(l, `app_version="`)
		versions[strings.SplitN(l[i+13:], `"`, 2)[0]] = true
	}
	if len(versions) != DefaultMaxVersions+1 {
		t.Fatalf("%d versions: %v", len(versions), versions)
	}
}

// TestVersionCapPerDevice: one device cannot use up the version labels.
func TestVersionCapPerDevice(t *testing.T) {
	f := newFixture(t, Options{Config: config.Telemetry{Enabled: true}, NamespaceLabels: true})
	for i := range DefaultMaxVersions {
		req := &bufferv1.ReportRequest{Client: client(bufferv1.Platform_PLATFORM_LINUX, fmt.Sprintf("1.%d.0", i))}
		for j := range 3 {
			req.Errors = append(req.Errors, &bufferv1.ErrorReport{Kind: bufferv1.ErrorKind_ERROR_KIND_ANR, AppVersion: fmt.Sprintf("2.%d.%d", i, j)})
		}
		if _, err := f.report("mallory", req); err != nil {
			t.Fatal(err)
		}
		f.clock.Add(time.Minute) // per-device rate limit
	}
	// Another device's version still gets its own label.
	if _, err := f.report("alice", &bufferv1.ReportRequest{Client: client(bufferv1.Platform_PLATFORM_LINUX, "1.6.0")}); err != nil {
		t.Fatal(err)
	}
	body := f.scrape(t)
	wantLines(t, body, `buffer_client_reports_total{app_version="1.6.0",namespace="family",platform="linux"} 1`)
	versions := map[string]bool{}
	for _, l := range strings.Split(grep(body, "buffer_client_reports_total"), "\n") {
		i := strings.Index(l, `app_version="`)
		versions[strings.SplitN(l[i+13:], `"`, 2)[0]] = true
	}
	delete(versions, OtherVersion)
	delete(versions, "1.6.0")
	if len(versions) > MaxNewVersionsPerDevice {
		t.Fatalf("one device added %d versions: %v", len(versions), versions)
	}
}

func TestNormalizeVersion(t *testing.T) {
	for in, want := range map[string]string{
		"1.6.0":                            "1.6.0",
		"v1.6.0":                           "1.6.0",
		"1.6.0+42":                         "1.6.0",
		"1.6.0-rc.1+sha.abc":               "1.6.0-rc.1",
		"2.0.0-alpha.very.long.prerelease": "2.0.0-alpha.very.long.",
	} {
		if got, ok := normalizeVersion(in); !ok || got != want {
			t.Errorf("%q: %q %v, want %q", in, got, ok, want)
		}
	}
	for _, bad := range []string{"", "1", "1.2", "1.2.3.4", "1.2.3-", "a.b.c", "1.2.3 "} {
		if _, ok := normalizeVersion(bad); ok {
			t.Errorf("%q accepted", bad)
		}
	}
}

func TestNamespaceLabelOff(t *testing.T) {
	f := newFixture(t, Options{Config: config.Telemetry{Enabled: true}, NamespaceLabels: false})
	req := validReq()
	req.Errors = []*bufferv1.ErrorReport{{Kind: bufferv1.ErrorKind_ERROR_KIND_DART_EXCEPTION, Type: "StateError"}}
	if _, err := f.svc.Report(as("family", "a"), req); err != nil {
		t.Fatal(err)
	}
	if _, err := f.svc.Report(as("work", "b"), req); err != nil {
		t.Fatal(err)
	}
	body := f.scrape(t)
	wantLines(t, body,
		`buffer_client_reports_total{app_version="1.6.0",platform="android"} 2`,
		`buffer_client_active_devices{app_version="1.6.0",platform="android"} 2`,
		`buffer_client_errors_total{app_version="1.6.0",kind="dart_exception",platform="android"} 2`)
	logs := f.logs.String()
	if strings.Contains(body, "family") || strings.Contains(body, "namespace") || strings.Contains(logs, "family") ||
		strings.Contains(logs, `"namespace"`) {
		t.Fatalf("namespace exported:\n%s\n%s", body, logs)
	}
}

func TestLogSink(t *testing.T) {
	f := newFixture(t, Options{Config: config.Telemetry{Enabled: true}, NamespaceLabels: true})
	req := validReq()
	req.Errors = []*bufferv1.ErrorReport{{
		Kind: bufferv1.ErrorKind_ERROR_KIND_DART_EXCEPTION, Type: "StateError", Message: "Bad state: no element",
		StackTrace: "#0 main (main.dart:1)", Fingerprint: "deadbeef", Count: 2, Fatal: true,
		OccurredAt: timestamppb.New(time.Date(2026, 10, 12, 8, 30, 0, 5, time.UTC)),
	}}
	if _, err := f.report(testDevice, req); err != nil {
		t.Fatal(err)
	}
	logs := f.logs.String()
	for _, want := range []string{`"msg":"client error report"`, `"kind":"dart_exception"`, `"type":"StateError"`,
		`"message":"Bad state: no element"`, `"stack":"#0 main (main.dart:1)"`, `"fingerprint":"deadbeef"`, `"count":2`,
		`"fatal":true`, `"occurred_at":"2026-10-12T08:30:00Z"`, `"app_version":"1.6.0+42"`, `"client_app_version":"1.6.0+42"`,
		`"platform":"android"`, `"os_version":"14"`, `"device_model":"Pixel 8"`, `"core_version":"1.6.0"`,
		`"build_mode":"release"`, `"device":"` + DeviceHash(testSecret, testNS, testDevice) + `"`, `"namespace":"family"`, `"level":"INFO"`} {
		if !strings.Contains(logs, want) {
			t.Errorf("log lacks %s", want)
		}
	}
	if strings.Contains(logs, testDevice) {
		t.Error("raw device id logged")
	}
	if t.Failed() {
		t.Log(logs)
	}
}

func TestDeviceHash(t *testing.T) {
	h := DeviceHash(testSecret, "family", "dev")
	if len(h) != 16 || strings.Trim(h, "0123456789abcdef") != "" {
		t.Fatal(h)
	}
	if h == DeviceHash(testSecret, "work", "dev") || h == DeviceHash(testSecret, "family", "dev2") ||
		h == DeviceHash(bytes.Repeat([]byte{8}, 32), "family", "dev") || h != DeviceHash(testSecret, "family", "dev") {
		t.Fatal("hash not keyed/separated")
	}
	if DeviceHash(testSecret, "a\x00b", "c") == DeviceHash(testSecret, "a", "b\x00c") {
		t.Fatal("ambiguous encoding")
	}
}
