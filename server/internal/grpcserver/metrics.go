package grpcserver

import (
	"context"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"time"

	"buffer/server/internal/blobstore"
	"buffer/server/internal/metrics"
	"buffer/server/internal/store"
)

// instrumentedStore counts the deletions done by the janitor (the only
// caller of these methods) without touching the service layer.
type instrumentedStore struct {
	store.Store
	m *metrics.Metrics
}

func (s instrumentedStore) ExpireClips(ns string, before time.Time) ([]string, error) {
	ids, err := s.Store.ExpireClips(ns, before)
	s.m.JanitorDeleted(metrics.DeletedClips, len(ids))
	return ids, err
}

func (s instrumentedStore) ExpireSensitiveClips(ns string, now time.Time) ([]string, error) {
	ids, err := s.Store.ExpireSensitiveClips(ns, now)
	s.m.JanitorDeleted(metrics.DeletedSensitiveClips, len(ids))
	return ids, err
}

func (s instrumentedStore) ExpireFiles(ns string, cutoff time.Time) ([]store.FileMeta, error) {
	files, err := s.Store.ExpireFiles(ns, cutoff)
	s.m.JanitorDeleted(metrics.DeletedFiles, len(files))
	return files, err
}

func (s instrumentedStore) DeleteNamespace(ns string) error {
	err := s.Store.DeleteNamespace(ns)
	if err == nil {
		s.m.JanitorDeleted(metrics.DeletedNamespaces, 1)
	}
	return err
}

// TierDatabase names the bbolt database in buffer_storage_*_bytes.
const TierDatabase = "database"

// metricsSource computes the scrape-time gauges from the store and hub.
type metricsSource struct {
	a    *App
	now  func() time.Time
	free blobstore.FreeSpaceFunc
}

func (s *metricsSource) NamespaceStats() ([]metrics.NamespaceStats, error) {
	c := s.a.srv.Config()
	now := s.now()
	out := make([]metrics.NamespaceStats, 0, len(c.Namespaces))
	for _, ns := range c.Namespaces {
		el := c.EffectiveLimits(ns.Name)
		cutoff := now.Add(-el.FileTTL())
		st := metrics.NamespaceStats{
			Name:            ns.Name,
			Subscribers:     s.a.hub.Subscribers(ns.Name),
			OnlineDevices:   s.a.hub.OnlineCount(ns.Name, ""),
			FilesQuotaBytes: el.FilesQuotaBytes(),
		}
		st.ReservedBytes, st.Uploads = s.a.srv.UploadReservations(ns.Name)
		devs, err := s.a.store.ListDevices(ns.Name)
		if err != nil {
			return nil, fmt.Errorf("listing devices: %w", err)
		}
		for _, d := range devs {
			if !d.Revoked {
				st.Devices++
			}
		}
		if st.Files, st.FilesUsedBytes, err = s.a.store.FilesUsage(ns.Name, cutoff); err != nil {
			return nil, fmt.Errorf("files usage: %w", err)
		}
		out = append(out, st)
	}
	return out, nil
}

func (s *metricsSource) TierStats() ([]metrics.TierStats, error) {
	used := map[string]uint64{}
	names, err := s.a.store.ListNamespaces()
	if err != nil {
		return nil, fmt.Errorf("listing namespaces: %w", err)
	}
	for _, ns := range names {
		files, err := s.a.store.ListFiles(ns, store.FilePos{}, time.Time{}, 0)
		if err != nil {
			return nil, fmt.Errorf("listing files: %w", err)
		}
		for _, f := range files {
			tier := f.Tier
			if tier == "" { // stored before tiers existed
				tier = blobstore.TierPrimary
			}
			used[tier] += f.CiphertextSize
		}
	}
	dirs := s.a.blobs.Tiers()
	dirs[TierDatabase] = s.a.opts.DataDir
	out := make([]metrics.TierStats, 0, len(dirs))
	for name, dir := range dirs {
		t := metrics.TierStats{Name: name, UsedBytes: used[name]}
		if name == TierDatabase {
			if fi, err := os.Stat(s.a.dbPath()); err == nil {
				t.UsedBytes = uint64(fi.Size())
			}
		}
		if free, err := s.free(dir); err == nil {
			t.FreeBytes, t.HasFree = free, true
		}
		out = append(out, t)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Name < out[j].Name })
	return out, nil
}

// readinessChecks are served by /readyz.
func (a *App) readinessChecks() []metrics.Check {
	checks := []metrics.Check{
		{Name: "serving", Run: func(context.Context) error {
			if !a.serving.Load() {
				return errors.New("gRPC server is not serving (starting or shutting down)")
			}
			return nil
		}},
		{Name: "config", Run: func(context.Context) error {
			if a.srv.Config() == nil {
				return errors.New("no config loaded")
			}
			return nil
		}},
		{Name: "store", Run: func(ctx context.Context) error {
			if database, ok := a.store.(interface{ Ping(context.Context) error }); ok {
				return database.Ping(ctx)
			}
			_, err := a.store.ListNamespaces()
			return err
		}},
	}
	tiers := a.blobs.Tiers()
	names := make([]string, 0, len(tiers))
	for n := range tiers {
		names = append(names, n)
	}
	sort.Strings(names)
	for _, n := range names {
		dir := tiers[n]
		checks = append(checks, metrics.Check{Name: "file_storage_" + n, Run: func(context.Context) error {
			return probeWritable(dir)
		}})
	}
	// The S3 tier's staging directory is local: also probe the bucket
	// (bounded and briefly cached, see blobstore.S3.Ping).
	if s3 := a.blobs.S3(); s3 != nil {
		checks = append(checks, metrics.Check{Name: "file_storage_s3_bucket", Run: s3.Ping})
	}
	return checks
}

// probeWritable creates and removes a hidden file in dir (hidden names are
// ignored by the blob store).
func probeWritable(dir string) error {
	f, err := os.CreateTemp(dir, ".readyz-*")
	if err != nil {
		return fmt.Errorf("not writable: %w", err)
	}
	name := f.Name()
	werr := f.Close()
	if err := os.Remove(name); err != nil {
		return fmt.Errorf("removing probe %s: %w", filepath.Base(name), err)
	}
	return werr
}

// runJanitor is service.RunJanitor with metrics: a sweep at once, then every
// interval until ctx is done.
func (a *App) runJanitor(ctx context.Context) {
	sweep := func() {
		start := time.Now()
		a.srv.Sweep(ctx)
		a.metrics.JanitorRun(time.Since(start), time.Now())
	}
	sweep()
	t := time.NewTicker(a.opts.JanitorInterval)
	defer t.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-t.C:
			sweep()
		}
	}
}
