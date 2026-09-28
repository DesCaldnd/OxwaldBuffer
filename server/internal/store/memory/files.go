package memory

import (
	"sort"
	"time"

	"buffer/server/internal/store"
)

func copyFile(f store.FileMeta) store.FileMeta {
	f.NoncePrefix, f.MetaNonce, f.EncryptedMeta = cp(f.NoncePrefix), cp(f.MetaNonce), cp(f.EncryptedMeta)
	return f
}

// PutFile implements store.Store.
func (s *Store) PutFile(f store.FileMeta) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	d := s.data(f.Namespace)
	if _, ok := d.files[f.ID]; ok {
		return store.ErrExists
	}
	d.files[f.ID] = copyFile(f)
	return nil
}

// GetFile implements store.Store.
func (s *Store) GetFile(ns, id string) (store.FileMeta, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if d := s.ns[ns]; d != nil {
		if f, ok := d.files[id]; ok {
			return copyFile(f), nil
		}
	}
	return store.FileMeta{}, store.ErrNotFound
}

// ListFiles implements store.Store.
func (s *Store) ListFiles(ns string, after store.FilePos, cutoff time.Time, limit int) ([]store.FileMeta, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	d := s.ns[ns]
	if d == nil {
		return nil, nil
	}
	var out []store.FileMeta
	for _, f := range d.files {
		if f.ReceivedAt.After(cutoff) && (after.IsZero() || after.Newer(f.Pos())) {
			out = append(out, f)
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Pos().Newer(out[j].Pos()) })
	if limit > 0 && len(out) > limit {
		out = out[:limit]
	}
	for i := range out {
		out[i] = copyFile(out[i])
	}
	return out, nil
}

// DeleteFile implements store.Store.
func (s *Store) DeleteFile(ns, id string) (store.FileMeta, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if d := s.ns[ns]; d != nil {
		if f, ok := d.files[id]; ok {
			delete(d.files, id)
			return f, nil
		}
	}
	return store.FileMeta{}, store.ErrNotFound
}

// ExpireFiles implements store.Store.
func (s *Store) ExpireFiles(ns string, cutoff time.Time) ([]store.FileMeta, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	d := s.ns[ns]
	if d == nil {
		return nil, nil
	}
	var out []store.FileMeta
	for id, f := range d.files {
		if !f.ReceivedAt.After(cutoff) {
			out = append(out, f)
			delete(d.files, id)
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[j].Pos().Newer(out[i].Pos()) })
	return out, nil
}

// FilesUsage implements store.Store.
func (s *Store) FilesUsage(ns string, cutoff time.Time) (int, uint64, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	var n int
	var total uint64
	if d := s.ns[ns]; d != nil {
		for _, f := range d.files {
			if f.ReceivedAt.After(cutoff) {
				n++
				total += store.FileCost(f.PlaintextSize, f.ChunkCount)
			}
		}
	}
	return n, total, nil
}
