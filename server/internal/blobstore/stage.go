package blobstore

import (
	"context"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"log/slog"
	"os"
	"path/filepath"
	"runtime"
	"sort"
	"strings"
	"sync"
	"time"
)

// Local upload areas inside a root directory. Namespace names never start
// with '.', so they cannot collide with namespace directories.
const (
	tmpDirName     = ".tmp"     // uploads in progress, removed at startup
	partialDirName = ".partial" // resumable uploads, kept across restarts
	metaSuffix     = ".meta"    // <id>.meta next to the partial data <id>
	writingSuffix  = ".writing" // interrupted meta writes, removed at startup
)

// publishFunc makes the fully written upload f (size bytes) the committed
// blob (ns, id) without ever overwriting one (ErrExists).
type publishFunc func(ctx context.Context, f *os.File, size int64, ns, id string) error

// stage manages the local temporary and partial upload areas of a root
// directory. FS publishes by linking into <root>/<ns>/<id>; S3 by uploading
// the object.
//
//	<root>/.tmp/upload-*             uploads in progress (removed at open)
//	<root>/.partial/<ns>/<id>        resumable upload data (kept)
//	<root>/.partial/<ns>/<id>.meta   its opaque state (written atomically)
type stage struct {
	root    string
	publish publishFunc
	log     *slog.Logger
}

// openStage creates root and its areas (0700), removes orphaned temporary
// uploads and inconsistent partial leftovers (data without meta or vice
// versa, interrupted meta writes). It must not be called while another stage
// on the same root is in use.
func openStage(root string, publish publishFunc) (*stage, error) {
	tmp, partial := filepath.Join(root, tmpDirName), filepath.Join(root, partialDirName)
	for _, d := range []string{tmp, partial} {
		if err := os.MkdirAll(d, 0o700); err != nil {
			return nil, fmt.Errorf("blobstore: %w", err)
		}
	}
	for _, d := range []string{root, tmp, partial} {
		if err := os.Chmod(d, 0o700); err != nil {
			return nil, fmt.Errorf("blobstore: %w", err)
		}
	}
	entries, err := os.ReadDir(tmp)
	if err != nil {
		return nil, fmt.Errorf("blobstore: %w", err)
	}
	for _, e := range entries {
		if err := os.RemoveAll(filepath.Join(tmp, e.Name())); err != nil {
			return nil, fmt.Errorf("blobstore: removing orphaned upload: %w", err)
		}
	}
	s := &stage{root: root, publish: publish, log: slog.Default()}
	if err := s.cleanPartials(); err != nil {
		return nil, err
	}
	return s, nil
}

// SetLogger sets the logger of non-fatal errors (default slog.Default()).
// Call it before use.
func (s *stage) SetLogger(l *slog.Logger) {
	if l != nil {
		s.log = l
	}
}

func (s *stage) partialDir(ns string) string { return filepath.Join(s.root, partialDirName, ns) }

func (s *stage) partialPath(ns, id string) string { return filepath.Join(s.partialDir(ns), id) }

// cleanPartials removes partial leftovers that cannot be resumed.
func (s *stage) cleanPartials() error {
	nss, err := os.ReadDir(filepath.Join(s.root, partialDirName))
	if err != nil {
		return fmt.Errorf("blobstore: %w", err)
	}
	for _, nsEntry := range nss {
		dir := filepath.Join(s.root, partialDirName, nsEntry.Name())
		if !nsEntry.IsDir() || !validName(nsEntry.Name()) {
			if err := os.RemoveAll(dir); err != nil {
				return fmt.Errorf("blobstore: %w", err)
			}
			continue
		}
		entries, err := os.ReadDir(dir)
		if err != nil {
			return fmt.Errorf("blobstore: %w", err)
		}
		names := map[string]bool{}
		for _, e := range entries {
			names[e.Name()] = true
		}
		for _, e := range entries {
			n := e.Name()
			var orphan bool
			switch {
			case strings.HasSuffix(n, writingSuffix):
				orphan = true
			case strings.HasSuffix(n, metaSuffix):
				orphan = !names[strings.TrimSuffix(n, metaSuffix)]
			default:
				orphan = !validName(n) || e.IsDir() || !names[n+metaSuffix]
			}
			if orphan {
				if err := os.RemoveAll(filepath.Join(dir, n)); err != nil {
					return fmt.Errorf("blobstore: removing orphaned partial upload: %w", err)
				}
			}
		}
	}
	return nil
}

// create starts a non-resumable temporary upload.
func (s *stage) create(ns, id string) (*fileUpload, error) {
	if err := checkNames(ns, id); err != nil {
		return nil, err
	}
	f, err := os.CreateTemp(filepath.Join(s.root, tmpDirName), "upload-*")
	if err != nil {
		return nil, fmt.Errorf("blobstore: %w", err)
	}
	return &fileUpload{st: s, ns: ns, id: id, f: f}, nil
}

// createPartial starts a resumable upload; ErrExists if a partial (ns, id)
// is already kept.
func (s *stage) createPartial(ns, id string, meta []byte) (*fileUpload, error) {
	if err := checkNames(ns, id); err != nil {
		return nil, err
	}
	dir := s.partialDir(ns)
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return nil, fmt.Errorf("blobstore: %w", err)
	}
	path := s.partialPath(ns, id)
	f, err := openFile(path, os.O_RDWR|os.O_CREATE|os.O_EXCL, 0o600)
	if errors.Is(err, fs.ErrExist) {
		return nil, ErrExists
	} else if err != nil {
		return nil, fmt.Errorf("blobstore: %w", err)
	}
	if err := writeFileAtomic(path+metaSuffix, meta); err != nil {
		_ = f.Close()
		_ = os.Remove(path)
		return nil, err
	}
	return &fileUpload{st: s, ns: ns, id: id, f: f, partial: true}, nil
}

// resumePartial reopens a kept partial for appending.
func (s *stage) resumePartial(ns, id string) (*fileUpload, error) {
	p, err := s.statPartial(ns, id)
	if err != nil {
		return nil, err
	}
	// Not O_APPEND: Suspend truncates through this handle, which an
	// append-only handle cannot do on Windows.
	f, err := openFile(s.partialPath(ns, id), os.O_RDWR, 0)
	if errors.Is(err, fs.ErrNotExist) {
		return nil, ErrNotFound
	} else if err != nil {
		return nil, fmt.Errorf("blobstore: %w", err)
	}
	if _, err := f.Seek(p.Size, io.SeekStart); err != nil {
		_ = f.Close()
		return nil, fmt.Errorf("blobstore: %w", err)
	}
	return &fileUpload{st: s, ns: ns, id: id, f: f, partial: true, n: p.Size}, nil
}

// statPartial reads the size and meta of a kept partial.
func (s *stage) statPartial(ns, id string) (Partial, error) {
	if err := checkNames(ns, id); err != nil {
		return Partial{}, err
	}
	path := s.partialPath(ns, id)
	meta, err := os.ReadFile(path + metaSuffix)
	if errors.Is(err, fs.ErrNotExist) {
		return Partial{}, ErrNotFound
	} else if err != nil {
		return Partial{}, fmt.Errorf("blobstore: %w", err)
	}
	fi, err := os.Stat(path)
	if errors.Is(err, fs.ErrNotExist) {
		return Partial{}, ErrNotFound
	} else if err != nil {
		return Partial{}, fmt.Errorf("blobstore: %w", err)
	}
	return Partial{NS: ns, ID: id, Size: fi.Size(), Meta: meta, ModTime: fi.ModTime()}, nil
}

// truncatePartial durably shrinks the data of a kept partial.
func (s *stage) truncatePartial(ns, id string, size int64) error {
	p, err := s.statPartial(ns, id)
	if err != nil {
		return err
	}
	if size < 0 || size > p.Size {
		return fmt.Errorf("blobstore: truncate at %d outside 0..%d", size, p.Size)
	}
	f, err := openFile(s.partialPath(ns, id), os.O_RDWR, 0)
	if errors.Is(err, fs.ErrNotExist) {
		return ErrNotFound
	} else if err != nil {
		return fmt.Errorf("blobstore: %w", err)
	}
	err = f.Truncate(size)
	if err == nil {
		err = f.Sync()
	}
	if cerr := f.Close(); err == nil {
		err = cerr
	}
	if err == nil {
		// Cutting a torn chunk is not upload activity: keep ModTime.
		err = os.Chtimes(s.partialPath(ns, id), time.Time{}, p.ModTime)
	}
	if err != nil {
		return fmt.Errorf("blobstore: truncate partial: %w", err)
	}
	return nil
}

// partials lists every kept partial, sorted by (NS, ID).
func (s *stage) partials() ([]Partial, error) {
	nss, err := os.ReadDir(filepath.Join(s.root, partialDirName))
	if err != nil {
		return nil, fmt.Errorf("blobstore: %w", err)
	}
	var out []Partial
	for _, nsEntry := range nss {
		if !nsEntry.IsDir() || !validName(nsEntry.Name()) {
			continue
		}
		entries, err := os.ReadDir(s.partialDir(nsEntry.Name()))
		if err != nil {
			return nil, fmt.Errorf("blobstore: %w", err)
		}
		for _, e := range entries {
			if n := e.Name(); strings.HasSuffix(n, metaSuffix) && validName(strings.TrimSuffix(n, metaSuffix)) {
				p, err := s.statPartial(nsEntry.Name(), strings.TrimSuffix(n, metaSuffix))
				if errors.Is(err, ErrNotFound) {
					continue // removed concurrently
				} else if err != nil {
					return nil, err
				}
				out = append(out, p)
			}
		}
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].NS != out[j].NS {
			return out[i].NS < out[j].NS
		}
		return out[i].ID < out[j].ID
	})
	return out, nil
}

// deletePartial removes meta first, so a crash in between leaves data
// without meta, which openStage removes.
func (s *stage) deletePartial(ns, id string) error {
	if err := checkNames(ns, id); err != nil {
		return err
	}
	path := s.partialPath(ns, id)
	for _, p := range []string{path + metaSuffix, path} {
		if err := os.Remove(p); err != nil && !errors.Is(err, fs.ErrNotExist) {
			return fmt.Errorf("blobstore: %w", err)
		}
	}
	return nil
}

// deleteNamespacePartials removes every partial of ns.
func (s *stage) deleteNamespacePartials(ns string) error {
	if !validName(ns) {
		return ErrInvalidName
	}
	if err := os.RemoveAll(s.partialDir(ns)); err != nil {
		return fmt.Errorf("blobstore: %w", err)
	}
	return nil
}

// writeFileAtomic durably replaces path with data (write + fsync a sibling,
// rename, fsync the directory).
func writeFileAtomic(path string, data []byte) error {
	tmp := path + writingSuffix
	f, err := os.OpenFile(tmp, os.O_WRONLY|os.O_CREATE|os.O_TRUNC, 0o600)
	if err != nil {
		return fmt.Errorf("blobstore: %w", err)
	}
	_, werr := f.Write(data)
	if werr == nil {
		werr = f.Sync()
	}
	if cerr := f.Close(); werr == nil {
		werr = cerr
	}
	if werr == nil {
		werr = os.Rename(tmp, path)
	}
	if werr != nil {
		_ = os.Remove(tmp)
		return fmt.Errorf("blobstore: writing %s: %w", filepath.Base(path), werr)
	}
	return syncDir(filepath.Dir(path))
}

// fileUpload is an upload into a local file of a stage (temporary or
// partial).
type fileUpload struct {
	st      *stage
	ns, id  string
	partial bool

	mu sync.Mutex
	f  *os.File // nil once finished
	n  int64
}

var _ PartialUpload = (*fileUpload)(nil)

func (u *fileUpload) Write(p []byte) (int, error) {
	u.mu.Lock()
	defer u.mu.Unlock()
	if u.f == nil {
		return 0, ErrClosed
	}
	n, err := u.f.Write(p)
	u.n += int64(n)
	return n, err
}

func (u *fileUpload) Written() int64 {
	u.mu.Lock()
	defer u.mu.Unlock()
	return u.n
}

func (u *fileUpload) Tier() string { return "" }

// Commit publishes the file and removes the local data (and meta). Once
// the blob is published the commit has succeeded: a failure to remove the
// local leftovers is only logged (openStage removes temporary uploads; the
// service drops a kept partial whose file is committed at startup), since
// reporting it would make the caller abort an upload whose blob now exists
// and block its id.
func (u *fileUpload) Commit() error {
	return u.CommitContext(context.Background())
}

func (u *fileUpload) CommitContext(ctx context.Context) error {
	u.mu.Lock()
	defer u.mu.Unlock()
	if u.f == nil {
		return ErrClosed
	}
	if err := u.st.publish(ctx, u.f, u.n, u.ns, u.id); err != nil {
		return err
	}
	if err := u.finish(); err != nil {
		u.st.log.Warn("blobstore: removing the local copy of a committed upload", "namespace", u.ns, "file", u.id, "error", err)
	}
	return nil
}

// finish closes and removes the local data (u.mu held).
func (u *fileUpload) finish() error {
	name := u.f.Name()
	_ = u.f.Close()
	u.f = nil
	var errs []error
	if u.partial {
		errs = append(errs, removeIfExists(name+metaSuffix))
	}
	errs = append(errs, removeIfExists(name))
	if u.partial {
		errs = append(errs, syncDir(filepath.Dir(name)))
	}
	return errors.Join(errs...)
}

func (u *fileUpload) Abort() error {
	u.mu.Lock()
	defer u.mu.Unlock()
	if u.f == nil {
		return nil
	}
	return u.finish()
}

func (u *fileUpload) Suspend(size int64, meta []byte) error {
	u.mu.Lock()
	defer u.mu.Unlock()
	switch {
	case u.f == nil:
		return ErrClosed
	case !u.partial:
		return errors.New("blobstore: suspend of a non-resumable upload")
	case size < 0 || size > u.n:
		return fmt.Errorf("blobstore: suspend at %d outside 0..%d", size, u.n)
	}
	err := u.f.Truncate(size)
	if err == nil {
		err = u.f.Sync()
	}
	if err == nil && meta != nil {
		err = writeFileAtomic(u.f.Name()+metaSuffix, meta)
	}
	if cerr := u.f.Close(); err == nil {
		err = cerr
	}
	u.f = nil
	if err != nil {
		return fmt.Errorf("blobstore: suspend: %w", err)
	}
	return nil
}

func removeIfExists(p string) error {
	if err := os.Remove(p); err != nil && !errors.Is(err, fs.ErrNotExist) {
		return fmt.Errorf("blobstore: %w", err)
	}
	return nil
}

// syncDir makes a rename/link in dir durable. Windows cannot fsync a
// directory (FlushFileBuffers on a directory handle is "Access is denied");
// NTFS journals the metadata change itself.
func syncDir(dir string) error {
	if runtime.GOOS == "windows" {
		return nil
	}
	d, err := os.Open(dir)
	if err != nil {
		return fmt.Errorf("blobstore: %w", err)
	}
	defer func() { _ = d.Close() }()
	if err := d.Sync(); err != nil {
		return fmt.Errorf("blobstore: fsync dir: %w", err)
	}
	return nil
}
