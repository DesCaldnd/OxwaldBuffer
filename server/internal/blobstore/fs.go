package blobstore

import (
	"errors"
	"fmt"
	"io"
	"io/fs"
	"os"
	"path/filepath"
	"sort"
	"sync"
)

// tmpDirName is the temporary upload area inside the root. Namespace names
// never start with '.', so it cannot collide with a namespace directory.
const tmpDirName = ".tmp"

// FS is the filesystem Store:
//
//	<root>/<ns>/<id>        committed blob (mode 0600), chunks contiguous
//	<root>/.tmp/upload-*    uploads in progress
//
// Commit = fsync(temp) → link(temp, final) (fails if final exists, so a
// commit never overwrites) → unlink(temp) → fsync(directory). Temporary files
// left by a crash are removed by OpenFS.
type FS struct {
	root string
}

var _ Store = (*FS)(nil)

// OpenFS creates root (0700) if needed and removes orphaned temporary uploads.
// It must not be called while another FS on the same root is in use.
func OpenFS(root string) (*FS, error) {
	tmp := filepath.Join(root, tmpDirName)
	if err := os.MkdirAll(tmp, 0o700); err != nil {
		return nil, fmt.Errorf("blobstore: %w", err)
	}
	for _, d := range []string{root, tmp} {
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
	return &FS{root: root}, nil
}

func (s *FS) path(ns, id string) string { return filepath.Join(s.root, ns, id) }

// Create implements Store.
func (s *FS) Create(ns, id string, _ Hint) (Upload, error) {
	if err := checkNames(ns, id); err != nil {
		return nil, err
	}
	f, err := os.CreateTemp(filepath.Join(s.root, tmpDirName), "upload-*")
	if err != nil {
		return nil, fmt.Errorf("blobstore: %w", err)
	}
	return &fsUpload{s: s, ns: ns, id: id, f: f}, nil
}

// Open implements Store.
func (s *FS) Open(ns, id string, offset int64) (io.ReadCloser, error) {
	if err := checkNames(ns, id); err != nil {
		return nil, err
	}
	f, err := os.Open(s.path(ns, id))
	if errors.Is(err, fs.ErrNotExist) {
		return nil, ErrNotFound
	} else if err != nil {
		return nil, fmt.Errorf("blobstore: %w", err)
	}
	fi, err := f.Stat()
	if err != nil {
		_ = f.Close()
		return nil, fmt.Errorf("blobstore: %w", err)
	}
	if offset < 0 || offset > fi.Size() {
		_ = f.Close()
		return nil, fmt.Errorf("blobstore: offset %d outside blob of %d bytes", offset, fi.Size())
	}
	if _, err := f.Seek(offset, io.SeekStart); err != nil {
		_ = f.Close()
		return nil, fmt.Errorf("blobstore: %w", err)
	}
	return f, nil
}

// Delete implements Store.
func (s *FS) Delete(ns, id string) error {
	if err := checkNames(ns, id); err != nil {
		return err
	}
	if err := os.Remove(s.path(ns, id)); err != nil && !errors.Is(err, fs.ErrNotExist) {
		return fmt.Errorf("blobstore: %w", err)
	}
	return nil
}

// DeleteNamespace implements Store.
func (s *FS) DeleteNamespace(ns string) error {
	if !validName(ns) {
		return ErrInvalidName
	}
	if err := os.RemoveAll(filepath.Join(s.root, ns)); err != nil {
		return fmt.Errorf("blobstore: %w", err)
	}
	return nil
}

// List implements Store.
func (s *FS) List(ns string) ([]string, error) {
	if !validName(ns) {
		return nil, ErrInvalidName
	}
	return s.names(filepath.Join(s.root, ns), false)
}

// Namespaces implements Store.
func (s *FS) Namespaces() ([]string, error) { return s.names(s.root, true) }

func (s *FS) names(dir string, dirs bool) ([]string, error) {
	entries, err := os.ReadDir(dir)
	if errors.Is(err, fs.ErrNotExist) {
		return nil, nil
	} else if err != nil {
		return nil, fmt.Errorf("blobstore: %w", err)
	}
	var out []string
	for _, e := range entries {
		if e.IsDir() == dirs && validName(e.Name()) {
			out = append(out, e.Name())
		}
	}
	sort.Strings(out)
	return out, nil
}

// Usage implements Store.
func (s *FS) Usage(ns string) (int64, error) {
	ids, err := s.List(ns)
	if err != nil {
		return 0, err
	}
	var total int64
	for _, id := range ids {
		fi, err := os.Stat(s.path(ns, id))
		if errors.Is(err, fs.ErrNotExist) {
			continue
		} else if err != nil {
			return 0, fmt.Errorf("blobstore: %w", err)
		}
		total += fi.Size()
	}
	return total, nil
}

type fsUpload struct {
	s      *FS
	ns, id string

	mu sync.Mutex
	f  *os.File // nil once finished
	n  int64
}

func (u *fsUpload) Write(p []byte) (int, error) {
	u.mu.Lock()
	defer u.mu.Unlock()
	if u.f == nil {
		return 0, ErrClosed
	}
	n, err := u.f.Write(p)
	u.n += int64(n)
	return n, err
}

func (u *fsUpload) Written() int64 {
	u.mu.Lock()
	defer u.mu.Unlock()
	return u.n
}

func (u *fsUpload) Tier() string { return "" }

func (u *fsUpload) Commit() error {
	u.mu.Lock()
	defer u.mu.Unlock()
	if u.f == nil {
		return ErrClosed
	}
	if err := u.f.Sync(); err != nil {
		return fmt.Errorf("blobstore: fsync: %w", err)
	}
	dir := filepath.Join(u.s.root, u.ns)
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return fmt.Errorf("blobstore: %w", err)
	}
	if err := os.Chmod(u.f.Name(), 0o600); err != nil {
		return fmt.Errorf("blobstore: %w", err)
	}
	final := filepath.Join(dir, u.id)
	if err := os.Link(u.f.Name(), final); err != nil {
		if errors.Is(err, fs.ErrExist) {
			return ErrExists
		}
		return fmt.Errorf("blobstore: commit: %w", err)
	}
	name := u.f.Name()
	_ = u.f.Close()
	u.f = nil
	if err := os.Remove(name); err != nil {
		return fmt.Errorf("blobstore: removing temp: %w", err)
	}
	return syncDir(dir)
}

func (u *fsUpload) Abort() error {
	u.mu.Lock()
	defer u.mu.Unlock()
	if u.f == nil {
		return nil
	}
	name := u.f.Name()
	_ = u.f.Close()
	u.f = nil
	if err := os.Remove(name); err != nil && !errors.Is(err, fs.ErrNotExist) {
		return fmt.Errorf("blobstore: %w", err)
	}
	return nil
}

// syncDir makes a rename/link in dir durable.
func syncDir(dir string) error {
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
