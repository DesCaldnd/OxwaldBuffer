// Package telemetry implements TelemetryService (CONTRACT.md §15): clients
// report aggregated metric deltas and redacted error reports to their own
// server. Metrics are accumulated in memory and exported as buffer_client_*
// on the server's /metrics with bounded label sets; error reports go to Loki
// (telemetry.loki_url) or, without Loki, to the server log. Raw device ids
// never leave the server: error reports carry a keyed hash.
package telemetry

import (
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"log/slog"
	"math"
	"sync/atomic"
	"time"

	"github.com/prometheus/client_golang/prometheus"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/apierr"
	"buffer/server/internal/auth"
	"buffer/server/internal/config"
	"buffer/server/internal/metrics"
	"buffer/server/pkg/e2e"
)

// ReportsPerMinute is the per-device rate limit of Report.
const ReportsPerMinute = 6

// DeviceHashLabel is the HMAC label of the device hash in error reports.
const DeviceHashLabel = "buffer/v1/telemetry-device"

// Report results (buffer_telemetry_reports_total{result}).
const (
	ResultAccepted    = "accepted"
	ResultRateLimited = "rate_limited"
	ResultInvalid     = "invalid"
	ResultDisabled    = "disabled"
)

// PrincipalFunc returns the authenticated namespace and device of ctx.
type PrincipalFunc func(ctx context.Context) (namespace, deviceID string, ok bool)

// Options configure New.
type Options struct {
	// Config is the "telemetry" config section.
	Config config.Telemetry
	// NamespaceLabels adds the namespace label (metrics.namespace_labels).
	NamespaceLabels bool
	// Secret keys the device hash of error reports (server secret).
	Secret []byte
	// Principal extracts the caller (set by the auth interceptor).
	Principal PrincipalFunc
	Log       *slog.Logger
	// Now (default time.Now).
	Now func() time.Time
	// Loki tunes the Loki sender (tests).
	Loki LokiOptions
	// MaxVersions, MaxDevices: cardinality caps (defaults
	// DefaultMaxVersions, DefaultMaxDevices).
	MaxVersions, MaxDevices int
}

// Service implements bufferv1.TelemetryServiceServer.
type Service struct {
	bufferv1.UnimplementedTelemetryServiceServer

	principal PrincipalFunc
	secret    []byte
	nsLabels  bool
	now       func() time.Time
	log       *slog.Logger
	enabled   atomic.Bool
	limiter   *auth.Limiter
	agg       *aggregator
	sink      sink

	reports *prometheus.CounterVec
	ignored prometheus.Counter
	loki    *prometheus.CounterVec
}

// New creates the service. Call Register to export its metrics, Start to
// run the Loki sender and Close on shutdown.
func New(o Options) *Service {
	if o.Now == nil {
		o.Now = time.Now
	}
	if o.Log == nil {
		o.Log = slog.New(slog.DiscardHandler)
	}
	if o.MaxVersions <= 0 {
		o.MaxVersions = DefaultMaxVersions
	}
	if o.MaxDevices <= 0 {
		o.MaxDevices = DefaultMaxDevices
	}
	s := &Service{
		principal: o.Principal, secret: o.Secret, nsLabels: o.NamespaceLabels, now: o.Now, log: o.Log,
		limiter: auth.NewLimiter(ReportsPerMinute, o.Now),
		agg:     newAggregator(o.NamespaceLabels, o.MaxVersions, o.MaxDevices, o.Now),
	}
	s.enabled.Store(o.Config.Enabled)
	s.reports = prometheus.NewCounterVec(prometheus.CounterOpts{Namespace: metrics.Namespace, Name: "telemetry_reports_total",
		Help: "TelemetryService.Report calls by result: accepted, rate_limited, invalid, disabled (telemetry.enabled false)."}, []string{"result"})
	s.ignored = prometheus.NewCounter(prometheus.CounterOpts{Namespace: metrics.Namespace, Name: "telemetry_ignored_samples_total",
		Help: "Client counters and histograms with names or reasons this server does not know (ignored; newer clients)."})
	s.loki = prometheus.NewCounterVec(prometheus.CounterOpts{Namespace: metrics.Namespace, Name: "telemetry_loki_entries_total",
		Help: "Client error reports for Loki by result: sent, dropped_queue_full, dropped_push_failed."}, []string{"result"})
	for _, r := range []string{ResultAccepted, ResultRateLimited, ResultInvalid, ResultDisabled} {
		s.reports.WithLabelValues(r)
	}
	if o.Config.LokiURL != "" {
		for _, r := range []string{LokiSent, LokiDroppedQueueFull, LokiDroppedPushFailed} {
			s.loki.WithLabelValues(r)
		}
		s.sink = newLokiSink(o.Config.LokiURL, o.Config.LokiTenant, o.Loki, o.Log,
			func(result string, n int) { s.loki.WithLabelValues(result).Add(float64(n)) })
	} else {
		s.sink = logSink{log: o.Log}
	}
	return s
}

// Register adds the buffer_client_* and buffer_telemetry_* metrics to reg.
func (s *Service) Register(reg prometheus.Registerer) error {
	for _, c := range []prometheus.Collector{s.agg, s.reports, s.ignored, s.loki} {
		if err := reg.Register(c); err != nil {
			return err
		}
	}
	return nil
}

// SetEnabled applies telemetry.enabled (config hot reload).
func (s *Service) SetEnabled(on bool) { s.enabled.Store(on) }

// Enabled reports whether reports are accepted.
func (s *Service) Enabled() bool { return s.enabled.Load() }

// Start runs the Loki sender (no-op without Loki).
func (s *Service) Start() { s.sink.start() }

// Close flushes queued error reports (bounded by ctx).
func (s *Service) Close(ctx context.Context) error { return s.sink.close(ctx) }

// DeviceHash is the pseudonymous device id of error reports: the first 16
// hex characters of HMAC-SHA256(secret, lp(label) || lp(ns) || lp(device)).
func DeviceHash(secret []byte, ns, deviceID string) string {
	m := hmac.New(sha256.New, secret)
	m.Write(e2e.LP([]byte(DeviceHashLabel)))
	m.Write(e2e.LP([]byte(ns)))
	m.Write(e2e.LP([]byte(deviceID)))
	return hex.EncodeToString(m.Sum(nil))[:16]
}

// Report implements bufferv1.TelemetryServiceServer.
func (s *Service) Report(ctx context.Context, req *bufferv1.ReportRequest) (*bufferv1.ReportResponse, error) {
	ns, dev, ok := "", "", false
	if s.principal != nil {
		ns, dev, ok = s.principal(ctx)
	}
	if !ok {
		return nil, apierr.Unauthenticated(bufferv1.ErrorReason_ERROR_REASON_TOKEN_MISSING)
	}
	if !s.enabled.Load() {
		s.reports.WithLabelValues(ResultDisabled).Inc()
		return &bufferv1.ReportResponse{Disabled: true}, nil
	}
	if allowed, wait := s.limiter.Allow(ns + "\x00" + dev); !allowed {
		s.reports.WithLabelValues(ResultRateLimited).Inc()
		return nil, apierr.RateLimited(int(math.Ceil(wait.Seconds())))
	}
	platform, version, err := validate(req)
	if err != nil {
		s.reports.WithLabelValues(ResultInvalid).Inc()
		return nil, err
	}
	smp := sample{platform: platform, version: version, ns: ns, device: ns + "\x00" + dev,
		counters: req.GetCounters(), histograms: req.GetHistograms()}
	for _, e := range req.GetErrors() {
		v, _ := normalizeVersion(e.GetAppVersion())
		smp.errors = append(smp.errors, errorSample{kind: kindLabel(e.GetKind()), version: v, count: errCount(e)})
	}
	ignored, errVersions := s.agg.record(smp)
	if ignored > 0 {
		s.ignored.Add(float64(ignored))
	}
	s.reports.WithLabelValues(ResultAccepted).Inc()
	if len(req.GetErrors()) > 0 {
		now := s.now()
		c := req.GetClient()
		device := DeviceHash(s.secret, ns, dev)
		for i, e := range req.GetErrors() {
			kind := kindLabel(e.GetKind())
			labels := map[string]string{"job": LokiJob, "platform": platform, "app_version": errVersions[i], "kind": kind}
			line := ErrorLine{
				Kind: kind, Type: e.GetType(), Message: e.GetMessage(), Stack: e.GetStackTrace(),
				Fingerprint: e.GetFingerprint(), Count: errCount(e), Fatal: e.GetFatal(),
				AppVersion: e.GetAppVersion(), ClientAppVersion: c.GetAppVersion(), Platform: platform,
				OSVersion: c.GetOsVersion(), DeviceModel: c.GetDeviceModel(), CoreVersion: c.GetCoreVersion(),
				BuildMode: c.GetBuildMode(), Device: device,
			}
			if line.AppVersion == "" {
				line.AppVersion = c.GetAppVersion()
			}
			if e.GetOccurredAt() != nil {
				line.OccurredAt = e.GetOccurredAt().AsTime().UTC().Format(time.RFC3339)
			}
			if s.nsLabels {
				labels["namespace"] = ns
				line.Namespace = ns
			}
			s.sink.enqueue(errorEntry{at: now, labels: labels, line: line})
		}
	}
	return &bufferv1.ReportResponse{}, nil
}

func errCount(e *bufferv1.ErrorReport) uint64 {
	if e.GetCount() == 0 {
		return 1
	}
	return uint64(e.GetCount())
}
