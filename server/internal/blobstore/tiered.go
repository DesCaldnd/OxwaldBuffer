package blobstore

import (
	"context"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"os"
	"path/filepath"
	"sort"
	"sync"
	"syscall"
)

// Tier names (recorded in file metadata).
const (
	TierPrimary = "primary"
	TierLarge   = "large"
	TierS3      = "s3"
)

// S3 placement (TieredOptions.S3AppliesTo, config file_storage.s3.applies_to).
const (
	S3AppliesToAll   = "all"
	S3AppliesToLarge = "large"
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
	// S3 is an optional object-storage tier (see OpenS3). New uploads go to
	// it according to S3AppliesTo: "all" (every new file) or "large" (files
	// above Limits.LargeThreshold, instead of LargeDir). Blobs already stored
	// on the local tiers stay readable there.
	S3          *S3
	S3AppliesTo string
	// FreeSpace defaults to StatfsFree.
	FreeSpace FreeSpaceFunc
	// Logger receives non-fatal errors of every tier (default
	// slog.Default()).
	Logger *slog.Logger
}

type tier struct {
	name, dir string // dir: where the tier's bytes are written locally (free-space guard)
	s         Store
}

// Tiered is a Store over one to three tiers: the primary FS, an optional
// large-file FS and an optional S3 tier. The tier of a blob is chosen at
// Create from Hint.PlaintextSize; its temporary upload lives on the same
// tier's disk (<tier>/.tmp; the S3 tier's local staging directory), so FS
// commits are same-filesystem links. Reads, deletes and listings look at
// every tier (local tiers first), so blobs are found regardless of where (or
// under which settings) they were written.
//
// Create also guards free space: the local filesystem of the tier must have
// at least Hint.Size + Limits.MinFree + the not-yet-written remainder of the
// uploads in progress on that tier. ENOSPC during writes/commit is reported
// as ErrNoSpace too.
type Tiered struct {
	tiers    []*tier
	primary  *tier
	large    *tier // nil without LargeDir
	s3       *tier // nil without S3
	s3AllNew bool
	free     FreeSpaceFunc

	mu     sync.Mutex
	limits Limits
	active map[*tieredUpload]struct{}
}

var (
	_ Store     = (*Tiered)(nil)
	_ Resumable = (*Tiered)(nil)
)

// OpenTiered opens (and cleans up) every tier. Limits start at zero; call
// SetLimits before serving.
func OpenTiered(o TieredOptions) (*Tiered, error) {
	if err := distinctRoots(o); err != nil {
		return nil, err
	}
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
	if o.S3 != nil {
		switch o.S3AppliesTo {
		case S3AppliesToAll, S3AppliesToLarge:
		default:
			return nil, fmt.Errorf("blobstore: invalid S3 applies_to %q", o.S3AppliesTo)
		}
		tiers = append(tiers, &tier{name: TierS3, dir: o.S3.StagingDir(), s: o.S3})
	}
	free := o.FreeSpace
	if free == nil {
		free = StatfsFree
	}
	for _, tr := range tiers {
		if l, ok := tr.s.(interface{ SetLogger(*slog.Logger) }); ok {
			l.SetLogger(o.Logger)
		}
	}
	t := newTiered(tiers, free)
	t.s3AllNew = o.S3AppliesTo == S3AppliesToAll
	return t, nil
}

// distinctRoots rejects tiers sharing a local root: their temporary and
// partial areas would collide.
func distinctRoots(o TieredOptions) error {
	type root struct{ name, dir string }
	roots := []root{{TierPrimary, o.PrimaryDir}}
	if o.LargeDir != "" {
		roots = append(roots, root{TierLarge, o.LargeDir})
	}
	if o.S3 != nil {
		roots = append(roots, root{TierS3, o.S3.StagingDir()})
	}
	for i := range roots {
		for j := i + 1; j < len(roots); j++ {
			if SameDir(roots[i].dir, roots[j].dir) {
				return fmt.Errorf("blobstore: the %s and %s tiers share the directory %s", roots[i].name, roots[j].name, roots[i].dir)
			}
		}
	}
	return nil
}

// SameDir reports whether a and b name the same directory (after Clean and,
// where they exist, symlink resolution).
func SameDir(a, b string) bool {
	resolve := func(p string) string {
		p = filepath.Clean(p)
		if r, err := filepath.EvalSymlinks(p); err == nil {
			return r
		}
		return p
	}
	ra, rb := resolve(a), resolve(b)
	if ra == rb {
		return true
	}
	fa, errA := os.Stat(ra)
	fb, errB := os.Stat(rb)
	return errA == nil && errB == nil && os.SameFile(fa, fb)
}

func newTiered(tiers []*tier, free FreeSpaceFunc) *Tiered {
	t := &Tiered{tiers: tiers, primary: tiers[0], free: free, active: map[*tieredUpload]struct{}{}}
	for _, tr := range tiers {
		switch tr.name {
		case TierLarge:
			t.large = tr
		case TierS3:
			t.s3 = tr
		}
	}
	return t
}

// SetLimits replaces the placement settings (effective for new uploads).
func (t *Tiered) SetLimits(l Limits) {
	t.mu.Lock()
	defer t.mu.Unlock()
	t.limits = l
}

// S3 returns the S3 tier's store (nil without one).
func (t *Tiered) S3() *S3 {
	if t.s3 == nil {
		return nil
	}
	s, _ := t.s3.s.(*S3)
	return s
}

// Tiers returns the tier names and their local directories (for
// logs/banner; the S3 tier reports its staging directory).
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

// choose picks the tier of a new upload (t.mu held).
func (t *Tiered) choose(h Hint) *tier {
	large := h.PlaintextSize > t.limits.LargeThreshold
	switch {
	case t.s3 != nil && (t.s3AllNew || large):
		return t.s3
	case t.large != nil && large:
		return t.large
	}
	return t.primary
}

// guard checks that tr's disk can take `size` more bytes (t.mu held).
func (t *Tiered) guard(tr *tier, size uint64) error {
	free, err := t.free(tr.dir)
	if err != nil {
		return fmt.Errorf("blobstore: free space of %s tier: %w", tr.name, err)
	}
	var inflight uint64
	for u := range t.active {
		if u.tier == tr {
			inflight += u.remaining()
		}
	}
	// need = size + min_free + inflight, compared without overflow.
	need := size
	for _, add := range []uint64{t.limits.MinFree, inflight} {
		if need > ^uint64(0)-add {
			need = ^uint64(0)
			break
		}
		need += add
	}
	if free < need {
		return fmt.Errorf("%w on the %s tier: %d bytes free, %d needed", ErrNoSpace, tr.name, free, need)
	}
	return nil
}

// Create implements Store.
func (t *Tiered) Create(ns, id string, h Hint) (Upload, error) {
	if err := checkNames(ns, id); err != nil {
		return nil, err
	}
	t.mu.Lock()
	defer t.mu.Unlock()
	tr := t.choose(h)
	if err := t.guard(tr, h.Size); err != nil {
		return nil, err
	}
	up, err := tr.s.Create(ns, id, h)
	if err != nil {
		return nil, noSpace(err)
	}
	return t.track(up, tr, ns, id, h.Size), nil
}

// track registers an upload for the free-space guard (t.mu held).
func (t *Tiered) track(up Upload, tr *tier, ns, id string, size uint64) *tieredUpload {
	u := &tieredUpload{Upload: up, t: t, tier: tr, ns: ns, id: id, size: size}
	t.active[u] = struct{}{}
	return u
}

func (t *Tiered) release(u *tieredUpload) {
	t.mu.Lock()
	defer t.mu.Unlock()
	delete(t.active, u)
}

func resumable(tr *tier) (Resumable, error) {
	r, ok := tr.s.(Resumable)
	if !ok {
		return nil, fmt.Errorf("blobstore: the %s tier does not support resumable uploads", tr.name)
	}
	return r, nil
}

// CreatePartial implements Resumable (same placement and free-space rules as
// Create).
func (t *Tiered) CreatePartial(ns, id string, h Hint, meta []byte) (PartialUpload, error) {
	if err := checkNames(ns, id); err != nil {
		return nil, err
	}
	t.mu.Lock()
	defer t.mu.Unlock()
	tr := t.choose(h)
	r, err := resumable(tr)
	if err != nil {
		return nil, err
	}
	if err := t.guard(tr, h.Size); err != nil {
		return nil, err
	}
	up, err := r.CreatePartial(ns, id, h, meta)
	if err != nil {
		return nil, noSpace(err)
	}
	return &tieredPartial{tieredUpload: t.track(up, tr, ns, id, h.Size), p: up}, nil
}

// findPartial returns the tier holding partial (ns, id).
func (t *Tiered) findPartial(ns, id string) (*tier, Partial, error) {
	for _, tr := range t.tiers {
		r, ok := tr.s.(Resumable)
		if !ok {
			continue
		}
		p, err := r.StatPartial(ns, id)
		if err == nil {
			p.Tier = tr.name
			return tr, p, nil
		} else if !errors.Is(err, ErrNotFound) {
			return nil, Partial{}, err
		}
	}
	return nil, Partial{}, ErrNotFound
}

// ResumePartial implements Resumable: the partial stays on its tier; the
// free-space guard checks the bytes still to be written.
func (t *Tiered) ResumePartial(ns, id string, h Hint) (PartialUpload, error) {
	tr, p, err := t.findPartial(ns, id)
	if err != nil {
		return nil, err
	}
	t.mu.Lock()
	defer t.mu.Unlock()
	var rest uint64
	if p.Size >= 0 && uint64(p.Size) < h.Size {
		rest = h.Size - uint64(p.Size)
	}
	if err := t.guard(tr, rest); err != nil {
		return nil, err
	}
	up, err := tr.s.(Resumable).ResumePartial(ns, id, h)
	if err != nil {
		return nil, err
	}
	return &tieredPartial{tieredUpload: t.track(up, tr, ns, id, h.Size), p: up}, nil
}

// StatPartial implements Resumable.
func (t *Tiered) StatPartial(ns, id string) (Partial, error) {
	_, p, err := t.findPartial(ns, id)
	return p, err
}

// Partials implements Resumable (every tier).
func (t *Tiered) Partials() ([]Partial, error) {
	var out []Partial
	for _, tr := range t.tiers {
		r, ok := tr.s.(Resumable)
		if !ok {
			continue
		}
		ps, err := r.Partials()
		if err != nil {
			return nil, err
		}
		for _, p := range ps {
			p.Tier = tr.name
			out = append(out, p)
		}
	}
	sort.SliceStable(out, func(i, j int) bool {
		if out[i].NS != out[j].NS {
			return out[i].NS < out[j].NS
		}
		return out[i].ID < out[j].ID
	})
	return out, nil
}

// TruncatePartial implements Resumable: shrinking a partial only frees
// space, so unlike ResumePartial it bypasses the free-space guard (a crash
// cleanup at startup must not fail because the disk is nearly full).
func (t *Tiered) TruncatePartial(ns, id string, size int64) error {
	tr, _, err := t.findPartial(ns, id)
	if err != nil {
		return err
	}
	return tr.s.(Resumable).TruncatePartial(ns, id, size)
}

// DeletePartial implements Resumable (every tier).
func (t *Tiered) DeletePartial(ns, id string) error {
	var errs []error
	for _, tr := range t.tiers {
		if r, ok := tr.s.(Resumable); ok {
			errs = append(errs, r.DeletePartial(ns, id))
		}
	}
	return errors.Join(errs...)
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

// DeleteOnTier removes the blob from the named tier only (the tier recorded
// in its metadata), so deleting a local blob never waits on S3. An empty or
// unknown tier name falls back to Delete (every tier).
func (t *Tiered) DeleteOnTier(tierName, ns, id string) error {
	for _, tr := range t.tiers {
		if tr.name == tierName {
			return tr.s.Delete(ns, id)
		}
	}
	return t.Delete(ns, id)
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
	return u.CommitContext(context.Background())
}

func (u *tieredUpload) CommitContext(ctx context.Context) error {
	// A blob id is unique across tiers (e.g. a legacy primary blob). Only
	// the local tiers are probed: the metadata store already enforces id
	// uniqueness, and a local commit must not depend on S3 being reachable.
	for _, tr := range u.t.tiers {
		if tr == u.tier || tr.name == TierS3 {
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
	if err := CommitUpload(ctx, u.Upload); err != nil {
		return noSpace(err)
	}
	u.t.release(u)
	return nil
}

func (u *tieredUpload) Abort() error {
	u.t.release(u)
	return u.Upload.Abort()
}

type tieredPartial struct {
	*tieredUpload
	p PartialUpload
}

func (u *tieredPartial) Suspend(size int64, meta []byte) error {
	u.t.release(u.tieredUpload)
	return u.p.Suspend(size, meta)
}
