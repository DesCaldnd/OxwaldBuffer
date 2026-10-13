// Package metrics is the server's observability layer (README §6.5): a
// Prometheus registry with gRPC interceptors, event counters, a scrape-time
// collector of store/hub gauges, and an HTTP handler serving /healthz,
// /readyz and /metrics.
//
// Metrics never carry plaintext, ciphertext, passwords or tokens. The only
// user-controlled label is the namespace name (from the config), and it can
// be switched off (config metrics.namespace_labels = false).
package metrics

import (
	"runtime"
	"time"

	"github.com/prometheus/client_golang/prometheus"
	"github.com/prometheus/client_golang/prometheus/collectors"
)

// Namespace is the metric name prefix.
const Namespace = "buffer"

// Label values.
const (
	LoginSuccess     = "success"
	LoginFailure     = "failure"
	LoginRateLimited = "rate_limited"

	ResultSuccess = "success"
	ResultFailure = "failure"

	DeletedClips      = "clips"
	DeletedFiles      = "files"
	DeletedNamespaces = "namespaces"
	// DeletedSensitiveClips: sensitive clips past sensitive_ttl_seconds
	// (contract v1.2, CONTRACT.md §13.4).
	DeletedSensitiveClips = "sensitive_clips"
	// DeletedPartialUploads: resumable partial uploads that expired
	// (limits.upload_resume_hours) or whose namespace was removed.
	DeletedPartialUploads = "partial_uploads"
)

// durationBuckets cover quick unary calls up to multi-minute uploads.
var durationBuckets = []float64{0.001, 0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5, 10, 30, 60, 300}

// Options configure New.
type Options struct {
	// Version is reported in buffer_build_info.
	Version string
	// NamespaceLabels adds the namespace label to per-namespace gauges.
	NamespaceLabels bool
	// DisableRuntimeCollectors skips the Go runtime and process collectors
	// (tests that compare full outputs).
	DisableRuntimeCollectors bool
}

// Metrics holds the registry and the event metrics. Its methods are safe for
// concurrent use; the recording methods accept a nil *Metrics.
type Metrics struct {
	reg      *prometheus.Registry
	nsLabels bool

	rpcTotal    *prometheus.CounterVec
	rpcDuration *prometheus.HistogramVec
	logins      *prometheus.CounterVec

	clipsPushed, clipsPushedBytes         prometheus.Counter
	clipsFetched, clipsFetchedBytes       prometheus.Counter
	filesUploaded, filesUploadedBytes     prometheus.Counter
	filesDownloaded, filesDownloadedBytes prometheus.Counter

	janitorRuns     prometheus.Counter
	janitorDuration prometheus.Histogram
	janitorLastRun  prometheus.Gauge
	janitorDeleted  *prometheus.CounterVec

	configReloads *prometheus.CounterVec

	cacheRequests *prometheus.CounterVec
	cacheBytes    *prometheus.CounterVec
}

// New creates the registry with all event metrics registered.
func New(o Options) *Metrics {
	m := &Metrics{reg: prometheus.NewRegistry(), nsLabels: o.NamespaceLabels}
	counter := func(name, help string) prometheus.Counter {
		return prometheus.NewCounter(prometheus.CounterOpts{Namespace: Namespace, Name: name, Help: help})
	}
	m.rpcTotal = prometheus.NewCounterVec(prometheus.CounterOpts{Namespace: Namespace, Name: "grpc_requests_total",
		Help: "Finished gRPC calls by full method and status code."}, []string{"method", "code"})
	m.rpcDuration = prometheus.NewHistogramVec(prometheus.HistogramOpts{Namespace: Namespace, Name: "grpc_request_duration_seconds",
		Help:    "Duration of finished gRPC calls (streams: whole stream lifetime) by full method and status code.",
		Buckets: durationBuckets}, []string{"method", "code"})
	m.logins = prometheus.NewCounterVec(prometheus.CounterOpts{Namespace: Namespace, Name: "login_attempts_total",
		Help: "Login RPCs by result: success, failure (bad credentials, invalid request, device limit, ...) or rate_limited."}, []string{"result"})
	m.clipsPushed = counter("clips_pushed_total", "Clips stored by successful Push calls.")
	m.clipsPushedBytes = counter("clips_pushed_bytes_total", "Clip ciphertext bytes received by Push calls (including failed ones).")
	m.clipsFetched = counter("clips_fetched_total", "Successful Fetch calls.")
	m.clipsFetchedBytes = counter("clips_fetched_bytes_total", "Clip ciphertext bytes sent by Fetch calls.")
	m.filesUploaded = counter("files_uploaded_total", "Files committed by successful Upload calls.")
	m.filesUploadedBytes = counter("files_uploaded_bytes_total", "File ciphertext bytes received by Upload calls (including interrupted ones).")
	m.filesDownloaded = counter("files_downloaded_total", "Successful Download calls.")
	m.filesDownloadedBytes = counter("files_downloaded_bytes_total", "File ciphertext bytes sent by Download calls.")
	m.janitorRuns = counter("janitor_runs_total", "Janitor sweeps (expiry of clips, files, tokens and removed namespaces).")
	m.janitorDuration = prometheus.NewHistogram(prometheus.HistogramOpts{Namespace: Namespace, Name: "janitor_run_duration_seconds",
		Help: "Duration of janitor sweeps.", Buckets: durationBuckets})
	m.janitorLastRun = prometheus.NewGauge(prometheus.GaugeOpts{Namespace: Namespace, Name: "janitor_last_run_timestamp_seconds",
		Help: "Unix time of the end of the last janitor sweep."})
	m.janitorDeleted = prometheus.NewCounterVec(prometheus.CounterOpts{Namespace: Namespace, Name: "janitor_deleted_total",
		Help: "Items deleted by the janitor: expired clips, expired sensitive clips, expired files, expired partial uploads, data of removed namespaces."}, []string{"kind"})
	m.configReloads = prometheus.NewCounterVec(prometheus.CounterOpts{Namespace: Namespace, Name: "config_reloads_total",
		Help: "Config file reloads by result (failure: the previous config stays in effect)."}, []string{"result"})
	m.cacheRequests = prometheus.NewCounterVec(prometheus.CounterOpts{Namespace: Namespace, Name: "cache_requests_total",
		Help: "Hot cache (cache.redis) operations by item kind (clip, file) and result: hit, miss, or error (Redis error, timeout, open circuit breaker, dropped write)."}, []string{"kind", "result"})
	m.cacheBytes = prometheus.NewCounterVec(prometheus.CounterOpts{Namespace: Namespace, Name: "cache_bytes_total",
		Help: "Ciphertext bytes served from the hot cache (cache.redis) by item kind."}, []string{"kind"})
	build := prometheus.NewGaugeVec(prometheus.GaugeOpts{Namespace: Namespace, Name: "build_info",
		Help: "Build information (always 1)."}, []string{"version", "goversion"})
	version := o.Version
	if version == "" {
		version = "dev"
	}
	build.WithLabelValues(version, runtime.Version()).Set(1)

	m.reg.MustRegister(m.rpcTotal, m.rpcDuration, m.logins,
		m.clipsPushed, m.clipsPushedBytes, m.clipsFetched, m.clipsFetchedBytes,
		m.filesUploaded, m.filesUploadedBytes, m.filesDownloaded, m.filesDownloadedBytes,
		m.janitorRuns, m.janitorDuration, m.janitorLastRun, m.janitorDeleted, m.configReloads, m.cacheRequests, m.cacheBytes, build)
	if !o.DisableRuntimeCollectors {
		m.reg.MustRegister(collectors.NewGoCollector(), collectors.NewProcessCollector(collectors.ProcessCollectorOpts{}))
	}
	// Known label values start at 0 so that rate() works from the first scrape.
	for _, r := range []string{LoginSuccess, LoginFailure, LoginRateLimited} {
		m.logins.WithLabelValues(r)
	}
	for _, r := range []string{ResultSuccess, ResultFailure} {
		m.configReloads.WithLabelValues(r)
	}
	for _, k := range []string{DeletedClips, DeletedFiles, DeletedNamespaces, DeletedSensitiveClips, DeletedPartialUploads} {
		m.janitorDeleted.WithLabelValues(k)
	}
	return m
}

// Registry returns the registry (for the /metrics handler and extra
// collectors).
func (m *Metrics) Registry() *prometheus.Registry { return m.reg }

// NamespaceLabels reports whether per-namespace metrics carry the label.
func (m *Metrics) NamespaceLabels() bool { return m.nsLabels }

// ConfigReload records a config reload attempt.
func (m *Metrics) ConfigReload(ok bool) {
	if m == nil {
		return
	}
	if ok {
		m.configReloads.WithLabelValues(ResultSuccess).Inc()
	} else {
		m.configReloads.WithLabelValues(ResultFailure).Inc()
	}
}

// JanitorRun records a finished janitor sweep.
func (m *Metrics) JanitorRun(d time.Duration, end time.Time) {
	if m == nil {
		return
	}
	m.janitorRuns.Inc()
	m.janitorDuration.Observe(d.Seconds())
	m.janitorLastRun.Set(float64(end.UnixNano()) / 1e9)
}

// JanitorDeleted records n deleted items of kind (Deleted* constants).
func (m *Metrics) JanitorDeleted(kind string, n int) {
	if m == nil || n <= 0 {
		return
	}
	m.janitorDeleted.WithLabelValues(kind).Add(float64(n))
}

// CacheRequest records a hot cache operation (cache.Observer).
func (m *Metrics) CacheRequest(kind, result string) {
	if m == nil {
		return
	}
	m.cacheRequests.WithLabelValues(kind, result).Inc()
}

// CacheBytes records ciphertext bytes served from the hot cache
// (cache.Observer).
func (m *Metrics) CacheBytes(kind string, n int) {
	if m == nil || n <= 0 {
		return
	}
	m.cacheBytes.WithLabelValues(kind).Add(float64(n))
}

// InitCacheLabels starts the buffer_cache_* series at 0 (hot cache enabled)
// so that rate() works from the first scrape.
func (m *Metrics) InitCacheLabels() {
	if m == nil {
		return
	}
	for _, k := range []string{"clip", "file"} {
		for _, r := range []string{"hit", "miss", "error"} {
			m.cacheRequests.WithLabelValues(k, r)
		}
		m.cacheBytes.WithLabelValues(k)
	}
}
