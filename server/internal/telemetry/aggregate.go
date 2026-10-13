package telemetry

import (
	"sync"
	"time"

	"github.com/prometheus/client_golang/prometheus"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/metrics"
)

// Cardinality limits of the buffer_client_* metrics.
const (
	// DefaultMaxVersions distinct app_version label values; later versions
	// are reported as OtherVersion.
	DefaultMaxVersions = 32
	// DefaultMaxDevices tracked for buffer_client_active_devices.
	DefaultMaxDevices = 10000
	// ActiveWindow: a device is active if it reported within this window.
	ActiveWindow = 24 * time.Hour
	// OtherVersion is the app_version label beyond the version cap.
	OtherVersion = "other"
	// MaxNewVersionsPerDevice: one device admits at most this many new
	// app_version labels (an upgrade adds one), so a single device cannot
	// use up the global cap with made-up versions.
	MaxNewVersionsPerDevice = 4
)

// Failure classes of transfer counters (CounterValue.reason).
var transferResults = []string{"ok", "network", "timeout", "rate_limited", "too_large", "auth", "no_key", "server", "other"}

// counterDef maps a client counter name to a metric.
type counterDef struct {
	client  string
	metric  string
	help    string
	results []string // nil: no result label, reason must be ""
}

var counterDefs = []counterDef{
	{"push", "client_pushes_total", "Clip pushes reported by clients, by result (ok or failure class).", transferResults},
	{"pull", "client_pulls_total", "Clip pulls (fetches) reported by clients, by result (ok or failure class).", transferResults},
	{"file_upload", "client_file_uploads_total", "File uploads reported by clients, by result (ok or failure class).", transferResults},
	{"file_download", "client_file_downloads_total", "File downloads reported by clients, by result (ok or failure class).", transferResults},
	{"lan_delivery", "client_lan_deliveries_total", "Clips delivered over the local network (ok: to at least one nearby device; failed: tried, none took it).", []string{"ok", "failed"}},
	{"bt_delivery", "client_bt_deliveries_total", "Clips delivered over Bluetooth LE (ok: to at least one nearby device; failed: tried, none took it).", []string{"ok", "failed"}},
	{"reconnect", "client_reconnects_total", "Event stream re-establishments after a loss, reported by clients.", nil},
	{"cache_restore", "client_cache_restores_total", "Offline cache restores at client start (hit: history found; miss).", []string{"hit", "miss"}},
}

// histDef maps a client histogram name to a metric.
type histDef struct {
	client, metric, help string
}

var histDefs = []histDef{
	{"push_latency", "client_push_duration_seconds", "Clip push latency measured by clients."},
	{"fetch_latency", "client_fetch_duration_seconds", "Clip fetch latency measured by clients."},
	{"connect_time", "client_connect_duration_seconds", "Time until the event stream is live, measured by clients."},
	{"startup_time", "client_startup_duration_seconds", "Time from app start until content is shown, measured by clients."},
}

var (
	counterIndex = map[string]int{}
	histIndex    = map[string]int{}
)

func init() {
	for i, d := range counterDefs {
		counterIndex[d.client] = i
	}
	for i, d := range histDefs {
		histIndex[d.client] = i
	}
}

// labelKey is the common label set (namespace empty without namespace
// labels).
type labelKey struct{ platform, version, ns string }

type counterKey struct {
	def    int
	labels labelKey
	result string
}

type histKey struct {
	def    int
	labels labelKey
}

type errKey struct {
	labels labelKey
	kind   string
}

type hist struct {
	counts [HistogramBuckets]uint64
	sum    float64
}

type device struct {
	labels labelKey
	seen   time.Time
}

// aggregator accumulates client reports and exposes them as const metrics
// at scrape time (prometheus.Collector), so the label sets stay bounded.
type aggregator struct {
	nsLabels    bool
	maxVersions int
	maxDevices  int
	now         func() time.Time

	mu       sync.Mutex
	versions map[string]bool
	// admitted counts the versions each device added (≤ maxVersions
	// entries: only devices that added one).
	admitted map[string]int
	reports  map[labelKey]uint64
	counters map[counterKey]uint64
	hists    map[histKey]*hist
	errors   map[errKey]uint64
	devices  map[string]device

	reportsDesc, activeDesc, errorsDesc *prometheus.Desc
	counterDescs                        []*prometheus.Desc
	histDescs                           []*prometheus.Desc
}

func newAggregator(nsLabels bool, maxVersions, maxDevices int, now func() time.Time) *aggregator {
	a := &aggregator{
		nsLabels: nsLabels, maxVersions: maxVersions, maxDevices: maxDevices, now: now,
		versions: map[string]bool{}, admitted: map[string]int{}, reports: map[labelKey]uint64{}, counters: map[counterKey]uint64{},
		hists: map[histKey]*hist{}, errors: map[errKey]uint64{}, devices: map[string]device{},
	}
	labels := func(extra ...string) []string {
		l := []string{"platform", "app_version"}
		if nsLabels {
			l = append(l, "namespace")
		}
		return append(l, extra...)
	}
	desc := func(name, help string, l []string) *prometheus.Desc {
		return prometheus.NewDesc(prometheus.BuildFQName(metrics.Namespace, "", name), help, l, nil)
	}
	a.reportsDesc = desc("client_reports_total", "Telemetry reports accepted from clients.", labels())
	a.activeDesc = desc("client_active_devices", "Distinct devices that sent a telemetry report in the last 24 hours (by their latest platform and version).", labels())
	a.errorsDesc = desc("client_errors_total", "Errors and crashes reported by clients (occurrences), by kind.", labels("kind"))
	for _, d := range counterDefs {
		if d.results == nil {
			a.counterDescs = append(a.counterDescs, desc(d.metric, d.help, labels()))
		} else {
			a.counterDescs = append(a.counterDescs, desc(d.metric, d.help, labels("result")))
		}
	}
	for _, d := range histDefs {
		a.histDescs = append(a.histDescs, desc(d.metric, d.help, labels()))
	}
	return a
}

// version returns the label of a normalized version reported by device,
// applying the global and the per-device cap. Callers hold mu.
func (a *aggregator) version(v, device string) string {
	if a.versions[v] {
		return v
	}
	if len(a.versions) >= a.maxVersions || a.admitted[device] >= MaxNewVersionsPerDevice {
		return OtherVersion
	}
	a.versions[v] = true
	a.admitted[device]++
	return v
}

// errorSample is one error of an accepted report.
type errorSample struct {
	kind    string
	version string // normalized
	count   uint64
}

// sample is a validated report.
type sample struct {
	platform, version, ns, device string
	counters                      []*bufferv1.CounterValue
	histograms                    []*bufferv1.HistogramValue
	errors                        []errorSample
}

// record adds a validated report. It returns the number of ignored
// samples (unknown counter/histogram names or reasons) and the capped
// version labels of the errors (same order as s.errors).
func (a *aggregator) record(s sample) (ignored int, errVersions []string) {
	a.mu.Lock()
	defer a.mu.Unlock()
	if !a.nsLabels {
		s.ns = ""
	}
	k := labelKey{platform: s.platform, version: a.version(s.version, s.device), ns: s.ns}
	if _, seen := a.reports[k]; !seen {
		for _, kind := range allKinds {
			a.errors[errKey{k, kind}] += 0
		}
	}
	a.reports[k]++
	a.touch(s.device, k)
	for _, c := range s.counters {
		i, ok := counterIndex[c.GetName()]
		if !ok {
			ignored++
			continue
		}
		d := counterDefs[i]
		result := c.GetReason()
		if !validResult(d, result) {
			ignored++
			continue
		}
		if d.results != nil {
			if _, ok := a.counters[counterKey{i, k, d.results[0]}]; !ok {
				for _, r := range d.results {
					a.counters[counterKey{i, k, r}] += 0
				}
			}
		}
		a.counters[counterKey{i, k, result}] += c.GetValue()
	}
	for _, h := range s.histograms {
		i, ok := histIndex[h.GetName()]
		if !ok {
			ignored++
			continue
		}
		hk := histKey{i, k}
		acc := a.hists[hk]
		if acc == nil {
			acc = &hist{}
			a.hists[hk] = acc
		}
		for b, n := range h.GetBucketCounts() {
			acc.counts[b] += n
		}
		acc.sum += h.GetSumSeconds()
	}
	for _, e := range s.errors {
		ek := k
		if e.version != "" {
			ek.version = a.version(e.version, s.device)
		}
		a.errors[errKey{ek, e.kind}] += e.count
		errVersions = append(errVersions, ek.version)
	}
	return ignored, errVersions
}

func validResult(d counterDef, r string) bool {
	if d.results == nil {
		return r == ""
	}
	for _, x := range d.results {
		if x == r {
			return true
		}
	}
	return false
}

// touch marks device active. Callers hold mu.
func (a *aggregator) touch(dev string, k labelKey) {
	now := a.now()
	if _, ok := a.devices[dev]; !ok && len(a.devices) >= a.maxDevices {
		a.expire(now)
		if len(a.devices) >= a.maxDevices {
			return // not tracked; the gauge is a lower bound then
		}
	}
	a.devices[dev] = device{labels: k, seen: now}
}

func (a *aggregator) expire(now time.Time) {
	for id, d := range a.devices {
		if now.Sub(d.seen) > ActiveWindow {
			delete(a.devices, id)
		}
	}
}

// Describe implements prometheus.Collector.
func (a *aggregator) Describe(ch chan<- *prometheus.Desc) {
	ch <- a.reportsDesc
	ch <- a.activeDesc
	ch <- a.errorsDesc
	for _, d := range a.counterDescs {
		ch <- d
	}
	for _, d := range a.histDescs {
		ch <- d
	}
}

func (a *aggregator) values(k labelKey, extra ...string) []string {
	l := []string{k.platform, k.version}
	if a.nsLabels {
		l = append(l, k.ns)
	}
	return append(l, extra...)
}

// Collect implements prometheus.Collector.
func (a *aggregator) Collect(ch chan<- prometheus.Metric) {
	a.mu.Lock()
	defer a.mu.Unlock()
	a.expire(a.now())
	active := map[labelKey]int{}
	for _, d := range a.devices {
		active[d.labels]++
	}
	for k, n := range a.reports {
		ch <- prometheus.MustNewConstMetric(a.reportsDesc, prometheus.CounterValue, float64(n), a.values(k)...)
		ch <- prometheus.MustNewConstMetric(a.activeDesc, prometheus.GaugeValue, float64(active[k]), a.values(k)...)
	}
	for k, n := range a.errors {
		ch <- prometheus.MustNewConstMetric(a.errorsDesc, prometheus.CounterValue, float64(n), a.values(k.labels, k.kind)...)
	}
	for k, n := range a.counters {
		var extra []string
		if counterDefs[k.def].results != nil {
			extra = []string{k.result}
		}
		ch <- prometheus.MustNewConstMetric(a.counterDescs[k.def], prometheus.CounterValue, float64(n), a.values(k.labels, extra...)...)
	}
	for k, h := range a.hists {
		buckets := make(map[float64]uint64, len(bucketBounds))
		var cum uint64
		for i, ub := range bucketBounds {
			cum += h.counts[i]
			buckets[ub] = cum
		}
		cum += h.counts[HistogramBuckets-1]
		ch <- prometheus.MustNewConstHistogram(a.histDescs[k.def], cum, h.sum, buckets, a.values(k.labels)...)
	}
}
