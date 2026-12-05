package blobstore

import (
	"context"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"os"
	"path/filepath"
	"sort"
)

// FS is the filesystem Store:
//
//	<root>/<ns>/<id>                committed blob (mode 0600), chunks contiguous
//	<root>/.tmp/upload-*            uploads in progress
//	<root>/.partial/<ns>/<id>{,.meta} resumable uploads (CONTRACT.md §13.8)
//
// Commit = fsync(temp) → link(temp, final) (fails if final exists, so a
// commit never overwrites) → unlink(temp) → fsync(directory). Temporary files
// left by a crash are removed by OpenFS; partial uploads are kept.
type FS struct {
	*stage
}

var (
	_ Store     = (*FS)(nil)
	_ Resumable = (*FS)(nil)
)

// OpenFS creates root (0700) if needed and removes orphaned temporary uploads.
// It must not be called while another FS on the same root is in use.
func OpenFS(root string) (*FS, error) {
	s := &FS{}
	st, err := openStage(root, s.link)
	if err != nil {
		return nil, err
	}
	s.stage = st
	return s, nil
}

func (s *FS) path(ns, id string) string { return filepath.Join(s.root, ns, id) }

// link publishes f as <root>/<ns>/<id>.
func (s *FS) link(ctx context.Context, f *os.File, _ int64, ns, id string) error {
	if err := f.Sync(); err != nil {
		return fmt.Errorf("blobstore: fsync: %w", err)
	}
	dir := filepath.Join(s.root, ns)
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return fmt.Errorf("blobstore: %w", err)
	}
	if err := os.Chmod(f.Name(), 0o600); err != nil {
		return fmt.Errorf("blobstore: %w", err)
	}
	if err := ctx.Err(); err != nil {
		return err
	}
	if err := os.Link(f.Name(), filepath.Join(dir, id)); err != nil {
		if errors.Is(err, fs.ErrExist) {
			return ErrExists
		}
		return fmt.Errorf("blobstore: commit: %w", err)
	}
	return syncDir(dir)
}

// Create implements Store.
func (s *FS) Create(ns, id string, _ Hint) (Upload, error) { return s.create(ns, id) }

// CreatePartial implements Resumable.
func (s *FS) CreatePartial(ns, id string, _ Hint, meta []byte) (PartialUpload, error) {
	return s.createPartial(ns, id, meta)
}

// ResumePartial implements Resumable.
func (s *FS) ResumePartial(ns, id string, _ Hint) (PartialUpload, error) {
	return s.resumePartial(ns, id)
}

// StatPartial implements Resumable.
func (s *FS) StatPartial(ns, id string) (Partial, error) { return s.statPartial(ns, id) }

// Partials implements Resumable.
func (s *FS) Partials() ([]Partial, error) { return s.partials() }

// TruncatePartial implements Resumable.
func (s *FS) TruncatePartial(ns, id string, size int64) error {
	return s.truncatePartial(ns, id, size)
}

// DeletePartial implements Resumable.
func (s *FS) DeletePartial(ns, id string) error { return s.deletePartial(ns, id) }

// Open implements Store.
func (s *FS) Open(ns, id string, offset int64) (io.ReadCloser, error) {
	if err := checkNames(ns, id); err != nil {
		return nil, err
	}
	f, err := openFile(s.path(ns, id), os.O_RDONLY, 0)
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
	return removeIfExists(s.path(ns, id))
}

// DeleteNamespace implements Store (committed blobs and partial uploads).
func (s *FS) DeleteNamespace(ns string) error {
	if !validName(ns) {
		return ErrInvalidName
	}
	if err := os.RemoveAll(filepath.Join(s.root, ns)); err != nil {
		return fmt.Errorf("blobstore: %w", err)
	}
	return s.deleteNamespacePartials(ns)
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
