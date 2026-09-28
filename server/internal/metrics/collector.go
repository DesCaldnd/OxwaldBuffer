package metrics

import (
	"github.com/prometheus/client_golang/prometheus"
)

// NamespaceStats are the scrape-time gauges of one configured namespace.
type NamespaceStats struct {
	Name string
	// Subscribers: open Subscribe streams.
	Subscribers int
	// OnlineDevices: devices with at least one open Subscribe stream.
	OnlineDevices int
	// Devices: registered, non-revoked devices.
	Devices int
	// Files, FilesUsedBytes: live files and their quota charge.
	Files          int
	FilesUsedBytes uint64
	// FilesQuotaBytes is the namespace's effective files quota.
	FilesQuotaBytes uint64
	// Uploads, ReservedBytes: uploads in progress and resumable partial
	// uploads (contract v1.2) and the quota they reserve; not included in
	// FilesUsedBytes.
	Uploads       int
	ReservedBytes uint64
}

// TierStats are the gauges of one storage tier ("primary", "large",
// "database").
type TierStats struct {
	Name string
	// UsedBytes stored by the server on this tier.
	UsedBytes uint64
	// FreeBytes available on the tier's filesystem; valid if HasFree.
	FreeBytes uint64
	HasFree   bool
}

// Source provides the data of the scrape-time gauges. Both methods are
// called on every scrape and must be cheap (metadata reads only).
type Source interface {
	NamespaceStats() ([]NamespaceStats, error)
	TierStats() ([]TierStats, error)
}

// stateCollector turns a Source into gauges at scrape time.
type stateCollector struct {
	src      Source
	nsLabels bool

	namespaces, subscribers, online, devices *prometheus.Desc
	files, filesUsed, filesQuota             *prometheus.Desc
	uploads, reserved                        *prometheus.Desc
	storageUsed, storageFree                 *prometheus.Desc
}

// RegisterSource adds the scrape-time gauges computed from src.
func (m *Metrics) RegisterSource(src Source) error {
	var nsl []string
	if m.nsLabels {
		nsl = []string{"namespace"}
	}
	desc := func(name, help string, labels []string) *prometheus.Desc {
		return prometheus.NewDesc(prometheus.BuildFQName(Namespace, "", name), help, labels, nil)
	}
	return m.reg.Register(&stateCollector{
		src:         src,
		nsLabels:    m.nsLabels,
		namespaces:  desc("namespaces", "Configured namespaces.", nil),
		subscribers: desc("event_subscribers", "Open event (Subscribe) streams.", nsl),
		online:      desc("online_devices", "Devices with at least one open event stream.", nsl),
		devices:     desc("devices", "Registered, non-revoked devices.", nsl),
		files:       desc("files", "Live files of the files feed.", nsl),
		filesUsed:   desc("files_used_bytes", "Files quota used (sum of file quota charges).", nsl),
		filesQuota:  desc("files_quota_bytes", "Files quota (effective limits.files_quota_mb of the namespace).", nsl),
		uploads:     desc("file_uploads", "Uploads in progress and resumable partial uploads holding a quota reservation.", nsl),
		reserved:    desc("files_reserved_bytes", "Files quota reserved by uploads in progress and resumable partial uploads (not in files_used_bytes).", nsl),
		storageUsed: desc("storage_used_bytes", "Bytes stored by the server per storage tier (file ciphertext; database file size).", []string{"tier"}),
		storageFree: desc("storage_free_bytes", "Free bytes on the filesystem of each storage tier.", []string{"tier"}),
	})
}

// Describe implements prometheus.Collector.
func (c *stateCollector) Describe(ch chan<- *prometheus.Desc) {
	for _, d := range []*prometheus.Desc{c.namespaces, c.subscribers, c.online, c.devices,
		c.files, c.filesUsed, c.filesQuota, c.uploads, c.reserved, c.storageUsed, c.storageFree} {
		ch <- d
	}
}

// Collect implements prometheus.Collector.
func (c *stateCollector) Collect(ch chan<- prometheus.Metric) {
	gauge := func(d *prometheus.Desc, v float64, labels ...string) {
		ch <- prometheus.MustNewConstMetric(d, prometheus.GaugeValue, v, labels...)
	}
	if ns, err := c.src.NamespaceStats(); err != nil {
		ch <- prometheus.NewInvalidMetric(c.namespaces, err)
	} else {
		gauge(c.namespaces, float64(len(ns)))
		if !c.nsLabels {
			var sum NamespaceStats
			for _, s := range ns {
				sum.Subscribers += s.Subscribers
				sum.OnlineDevices += s.OnlineDevices
				sum.Devices += s.Devices
				sum.Files += s.Files
				sum.FilesUsedBytes += s.FilesUsedBytes
				sum.FilesQuotaBytes += s.FilesQuotaBytes
				sum.Uploads += s.Uploads
				sum.ReservedBytes += s.ReservedBytes
			}
			ns = []NamespaceStats{sum}
		}
		for _, s := range ns {
			var l []string
			if c.nsLabels {
				l = []string{s.Name}
			}
			gauge(c.subscribers, float64(s.Subscribers), l...)
			gauge(c.online, float64(s.OnlineDevices), l...)
			gauge(c.devices, float64(s.Devices), l...)
			gauge(c.files, float64(s.Files), l...)
			gauge(c.filesUsed, float64(s.FilesUsedBytes), l...)
			gauge(c.filesQuota, float64(s.FilesQuotaBytes), l...)
			gauge(c.uploads, float64(s.Uploads), l...)
			gauge(c.reserved, float64(s.ReservedBytes), l...)
		}
	}
	tiers, err := c.src.TierStats()
	if err != nil {
		ch <- prometheus.NewInvalidMetric(c.storageUsed, err)
		return
	}
	for _, t := range tiers {
		gauge(c.storageUsed, float64(t.UsedBytes), t.Name)
		if t.HasFree {
			gauge(c.storageFree, float64(t.FreeBytes), t.Name)
		}
	}
}
