package grpcserver

import (
	"context"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"sync"
	"testing"
	"time"

	"google.golang.org/grpc"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/apierr"
	"buffer/server/pkg/testclient"
)

func TestAppTelemetry(t *testing.T) {
	var mu sync.Mutex
	var pushed []string
	loki := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		b, _ := io.ReadAll(r.Body)
		mu.Lock()
		pushed = append(pushed, r.URL.Path+" "+string(b))
		mu.Unlock()
		w.WriteHeader(http.StatusNoContent)
	}))
	defer loki.Close()
	cfg := strings.Replace(metricsCfg, `"namespaces"`, `"telemetry": {"loki_url": "`+loki.URL+`"}, "namespaces"`, 1)
	a, cfgPath, logs, cancel, done := startApp(t, cfg)
	base := "http://" + a.MetricsAddr().String()

	conn, err := grpc.NewClient(a.Addr().String(), grpc.WithTransportCredentials(pinnedTLS(a.CertSHA256())))
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	ctx, stop := context.WithTimeout(context.Background(), 20*time.Second)
	defer stop()
	tel := bufferv1.NewTelemetryServiceClient(conn)
	req := &bufferv1.ReportRequest{
		Client:   &bufferv1.ClientInfo{Platform: bufferv1.Platform_PLATFORM_WINDOWS, AppVersion: "1.6.0", OsVersion: "10.0.22631"},
		Counters: []*bufferv1.CounterValue{{Name: "push", Reason: "ok", Value: 3}, {Name: "future_metric", Value: 1}},
		Histograms: []*bufferv1.HistogramValue{{Name: "connect_time",
			BucketCounts: []uint64{0, 0, 1, 0, 0, 0, 0, 0, 0, 0}, SumSeconds: 0.2}},
		Errors: []*bufferv1.ErrorReport{{Kind: bufferv1.ErrorKind_ERROR_KIND_FLUTTER_ERROR, Type: "FlutterError",
			Message: "RenderFlex overflowed", Fingerprint: "a1b2"}},
	}

	// The auth interceptor guards the service.
	if _, err := tel.Report(ctx, req); status.Code(err) != codes.Unauthenticated ||
		apierr.ReasonOf(err) != bufferv1.ErrorReason_ERROR_REASON_TOKEN_MISSING {
		t.Fatalf("without token: %v", err)
	}
	dev, err := testclient.New(conn, "family", "correct horse battery staple", "Laptop")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := dev.Login(ctx); err != nil {
		t.Fatal(err)
	}
	resp, err := tel.Report(dev.Ctx(ctx), req)
	if err != nil || resp.GetDisabled() {
		t.Fatalf("report: %v %v", resp, err)
	}
	bad := &bufferv1.ReportRequest{Client: &bufferv1.ClientInfo{Platform: bufferv1.Platform_PLATFORM_WINDOWS, AppVersion: "one"}}
	if _, err := tel.Report(dev.Ctx(ctx), bad); status.Code(err) != codes.InvalidArgument ||
		apierr.MetadataOf(err)["field"] != "client.app_version" {
		t.Fatalf("invalid report: %v", err)
	}

	body := scrapeApp(t, base)
	for _, want := range []string{
		`buffer_client_reports_total{app_version="1.6.0",namespace="family",platform="windows"} 1`,
		`buffer_client_active_devices{app_version="1.6.0",namespace="family",platform="windows"} 1`,
		`buffer_client_pushes_total{app_version="1.6.0",namespace="family",platform="windows",result="ok"} 3`,
		`buffer_client_connect_duration_seconds_bucket{app_version="1.6.0",namespace="family",platform="windows",le="0.25"} 1`,
		`buffer_client_errors_total{app_version="1.6.0",kind="flutter_error",namespace="family",platform="windows"} 1`,
		`buffer_telemetry_reports_total{result="accepted"} 1`,
		`buffer_telemetry_reports_total{result="invalid"} 1`,
		`buffer_telemetry_ignored_samples_total 1`,
		`buffer_grpc_requests_total{code="OK",method="/buffer.v1.TelemetryService/Report"} 1`,
		`buffer_grpc_requests_total{code="Unauthenticated",method="/buffer.v1.TelemetryService/Report"} 1`,
	} {
		if !strings.Contains(body, want) {
			t.Errorf("missing %q", want)
		}
	}
	if strings.Contains(body, dev.DeviceID) {
		t.Error("device id in metrics")
	}
	if t.Failed() {
		t.Logf("metrics:\n%s", grepLines(body, "telemetry", "client_"))
	}

	// Hot reload: telemetry.enabled false answers disabled; a changed
	// loki_url only warns (restart needed).
	orig, _ := os.ReadFile(cfgPath)
	updated := strings.Replace(string(orig), `"telemetry": {"loki_url": "`+loki.URL+`"}`,
		`"telemetry": {"enabled": false, "loki_url": "http://loki:3100"}`, 1)
	if updated == string(orig) {
		t.Fatalf("config not edited:\n%s", orig)
	}
	os.WriteFile(cfgPath, []byte(updated), 0o600)
	waitFor(t, "telemetry disabled", func() bool {
		r, err := tel.Report(dev.Ctx(ctx), req)
		return err == nil && r.GetDisabled()
	})
	if !strings.Contains(logs.String(), `telemetry.loki_url`) {
		t.Errorf("no restart warning:\n%s", logs.String())
	}

	// Shutdown flushes the queued error report to Loki.
	cancel()
	if err := <-done; err != nil {
		t.Fatal(err)
	}
	done <- nil
	mu.Lock()
	defer mu.Unlock()
	if len(pushed) != 1 || !strings.HasPrefix(pushed[0], "/loki/api/v1/push ") ||
		!strings.Contains(pushed[0], `"job":"buffer-client"`) || !strings.Contains(pushed[0], `RenderFlex overflowed`) ||
		strings.Contains(pushed[0], dev.DeviceID) {
		t.Fatalf("loki pushes: %q", pushed)
	}
}

func grepLines(body string, subs ...string) string {
	var out []string
	for _, l := range strings.Split(body, "\n") {
		for _, s := range subs {
			if strings.Contains(l, s) {
				out = append(out, l)
				break
			}
		}
	}
	return strings.Join(out, "\n")
}
