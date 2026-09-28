package blobstore

import (
	"errors"
	"fmt"
	"io"
	"os"
	"sort"
	"sync"
	"syscall"
)

// Tier names (recorded in file metadata).
const (
	TierPrimary = "primary"
	TierLarge   = "large"
)

// Limits are the live-tunable placement settings of a Tiered store.
type Limits struct {
	// LargeThreshold: uploads with PlaintextSize above it go to the large
	// tier (when configured).
	LargeThreshold uint64
	// MinFree bytes must stay free on a tier's filesystem after an upload.
	MinFree uint64
}

// FreeSpaceFunc reports the bytes available to the server on the filesystem
// containing dir.
type FreeSpaceFunc func(dir string) (uint64, error)

// TieredOptions configure OpenTiered.
type TieredOptions struct {
	// PrimaryDir holds small files (created if missing, e.g. <data>/files).
	PrimaryDir string
	// LargeDir holds large files; empty = single tier. It must already
	// exist (typically a bind-mounted HDD directory): a missing mount must not
	// silently fill the root disk.
	LargeDir string
	// FreeSpace defaults to StatfsFree.
	FreeSpace FreeSpaceFunc
}

type tier struct {
	name, dir string
	s         Store
}

// Tiered is a Store over one or two FS tiers. The tier of a blob is chosen
// at Create from Hint.PlaintextSize; its temporary upload lives in the same
// tier (<tier>/.tmp), so Commit is a same-filesystem link. Reads, deletes and
// listings look at every tier, so blobs are found regardless of where
// (or under which settings) they were written.
//
// Create also guards free space: the tier's filesystem must have at least
// Hint.Size + Limits.MinFree + the not-yet-written remainder of the uploads
// in progress on that tier. ENOSPC during writes/commit is reported as
// ErrNoSpace too.
type Tiered struct {
	tiers []*tier
	free  FreeSpaceFunc

	mu     sync.Mutex
	limits Limits
	active map[*tieredUpload]struct{}
}

var _ Store = (*Tiered)(nil)

// OpenTiered opens (and cleans up) every tier. Limits start at zero; call
// SetLimits before serving.
func OpenTiered(o TieredOptions) (*Tiered, error) {
	primary, err := OpenFS(o.PrimaryDir)
	if err != nil {
		return nil, err
	}
	tiers := []*tier{{name: TierPrimary, dir: o.PrimaryDir, s: primary}}
	if o.LargeDir != "" {
		fi, err := os.Stat(o.LargeDir)
		if err != nil {
			return nil, fmt.Errorf("blobstore: large files directory: %w (create or mount it first)", err)
		}
		if !fi.IsDir() {
			return nil, fmt.Errorf("blobstore: large files directory %s is not a directory", o.LargeDir)
		}
		large, err := OpenFS(o.LargeDir)
		if err != nil {
			return nil, err
		}
		tiers = append(tiers, &tier{name: TierLarge, dir: o.LargeDir, s: large})
	}
	free := o.FreeSpace
	if free == nil {
		free = StatfsFree
	}
	return newTiered(tiers, free), nil
}

func newTiered(tiers []*tier, free FreeSpaceFunc) *Tiered {
	return &Tiered{tiers: tiers, free: free, active: map[*tieredUpload]struct{}{}}
}

// SetLimits replaces the placement settings (effective for new uploads).
func (t *Tiered) SetLimits(l Limits) {
	t.mu.Lock()
	defer t.mu.Unlock()
	t.limits = l
}

// Tiers returns the tier names and directories (for logs/banner).
func (t *Tiered) Tiers() map[string]string {
	out := map[string]string{}
	for _, tr := range t.tiers {
		out[tr.name] = tr.dir
	}
	return out
}

func noSpace(err error) error {
	if err != nil && errors.Is(err, syscall.ENOSPC) && !errors.Is(err, ErrNoSpace) {
		return fmt.Errorf("%w: %w", ErrNoSpace, err)
	}
	return err
}

// Create implements Store.
func (t *Tiered) Create(ns, id string, h Hint) (Upload, error) {
	if err := checkNames(ns, id); err != nil {
		return nil, err
	}
	t.mu.Lock()
	defer t.mu.Unlock()
	tr := t.tiers[0]
	if len(t.tiers) > 1 && h.PlaintextSize > t.limits.LargeThreshold {
		tr = t.tiers[1]
	}
	free, err := t.free(tr.dir)
	if err != nil {
		return nil, fmt.Errorf("blobstore: free space of %s tier: %w", tr.name, err)
	}
	var inflight uint64
	for u := range t.active {
		if u.tier == tr {
			inflight += u.remaining()
		}
	}
	// need = size + min_free + inflight, compared without overflow.
	need := h.Size
	for _, add := range []uint64{t.limits.MinFree, inflight} {
		if need > ^uint64(0)-add {
			need = ^uint64(0)
			break
		}
		need += add
	}
	if free < need {
		return nil, fmt.Errorf("%w on the %s tier: %d bytes free, %d needed", ErrNoSpace, tr.name, free, need)
	}
	up, err := tr.s.Create(ns, id, h)
	if err != nil {
		return nil, noSpace(err)
	}
	u := &tieredUpload{Upload: up, t: t, tier: tr, ns: ns, id: id, size: h.Size}
	t.active[u] = struct{}{}
	return u, nil
}

func (t *Tiered) release(u *tieredUpload) {
	t.mu.Lock()
	defer t.mu.Unlock()
	delete(t.active, u)
}

// Open implements Store (probes every tier).
func (t *Tiered) Open(ns, id string, offset int64) (io.ReadCloser, error) {
	for _, tr := range t.tiers {
		rd, err := tr.s.Open(ns, id, offset)
		if !errors.Is(err, ErrNotFound) {
			return rd, err
		}
	}
	return nil, ErrNotFound
}

// Delete implements Store (removes the blob from every tier).
func (t *Tiered) Delete(ns, id string) error {
	var errs []error
	for _, tr := range t.tiers {
		errs = append(errs, tr.s.Delete(ns, id))
	}
	return errors.Join(errs...)
}

// DeleteNamespace implements Store.
func (t *Tiered) DeleteNamespace(ns string) error {
	var errs []error
	for _, tr := range t.tiers {
		errs = append(errs, tr.s.DeleteNamespace(ns))
	}
	return errors.Join(errs...)
}

func (t *Tiered) union(f func(Store) ([]string, error)) ([]string, error) {
	seen := map[string]bool{}
	var out []string
	for _, tr := range t.tiers {
		names, err := f(tr.s)
		if err != nil {
			return nil, err
		}
		for _, n := range names {
			if !seen[n] {
				seen[n] = true
				out = append(out, n)
			}
		}
	}
	sort.Strings(out)
	return out, nil
}

// List implements Store.
func (t *Tiered) List(ns string) ([]string, error) {
	return t.union(func(s Store) ([]string, error) { return s.List(ns) })
}

// Namespaces implements Store.
func (t *Tiered) Namespaces() ([]string, error) {
	return t.union(func(s Store) ([]string, error) { return s.Namespaces() })
}

// Usage implements Store.
func (t *Tiered) Usage(ns string) (int64, error) {
	var total int64
	for _, tr := range t.tiers {
		n, err := tr.s.Usage(ns)
		if err != nil {
			return 0, err
		}
		total += n
	}
	return total, nil
}

type tieredUpload struct {
	Upload
	t      *Tiered
	tier   *tier
	ns, id string
	size   uint64
}

// remaining is the reserved, not yet written part (t.mu held).
func (u *tieredUpload) remaining() uint64 {
	if w := u.Written(); w >= 0 && uint64(w) < u.size {
		return u.size - uint64(w)
	}
	return 0
}

func (u *tieredUpload) Tier() string { return u.tier.name }

func (u *tieredUpload) Write(p []byte) (int, error) {
	n, err := u.Upload.Write(p)
	return n, noSpace(err)
}

func (u *tieredUpload) Commit() error {
	// A blob id is unique across tiers (e.g. a legacy primary blob).
	for _, tr := range u.t.tiers {
		if tr == u.tier {
			continue
		}
		rd, err := tr.s.Open(u.ns, u.id, 0)
		if err == nil {
			_ = rd.Close()
			return ErrExists
		} else if !errors.Is(err, ErrNotFound) {
			return err
		}
	}
	if err := u.Upload.Commit(); err != nil {
		return noSpace(err)
	}
	u.t.release(u)
	return nil
}

func (u *tieredUpload) Abort() error {
	u.t.release(u)
	return u.Upload.Abort()
}
