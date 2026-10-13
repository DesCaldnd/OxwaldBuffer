package bolt

import (
	"bytes"
	"encoding/binary"
	"encoding/json"
	"time"

	bbolt "go.etcd.io/bbolt"

	"buffer/server/internal/store"
)

// fileOrderKey sorts ascending by (ReceivedAt, ID); the feed is read backwards.
func fileOrderKey(p store.FilePos) []byte {
	k := binary.BigEndian.AppendUint64(nil, uint64(p.ReceivedAt.UnixNano())^(1<<63))
	return append(k, p.ID...)
}

type fileBuckets struct{ meta, order *bbolt.Bucket }

func fileBkts(tx *bbolt.Tx, ns string, create bool) (fileBuckets, error) {
	var fb fileBuckets
	var err error
	if fb.meta, err = sub(tx, ns, bktFiles, create); err != nil {
		return fb, err
	}
	fb.order, err = sub(tx, ns, bktFileOrder, create)
	return fb, err
}

func (fb fileBuckets) ok() bool { return fb.meta != nil && fb.order != nil }

func (fb fileBuckets) remove(f store.FileMeta) error {
	if err := fb.order.Delete(fileOrderKey(f.Pos())); err != nil {
		return err
	}
	return fb.meta.Delete([]byte(f.ID))
}

// PutFile implements store.Store.
func (s *Store) PutFile(f store.FileMeta) error {
	return s.db.Update(func(tx *bbolt.Tx) error {
		fb, err := fileBkts(tx, f.Namespace, true)
		if err != nil {
			return err
		}
		if fb.meta.Get([]byte(f.ID)) != nil {
			return store.ErrExists
		}
		if err := put(fb.meta, []byte(f.ID), f); err != nil {
			return err
		}
		return fb.order.Put(fileOrderKey(f.Pos()), nil)
	})
}

// GetFile implements store.Store.
func (s *Store) GetFile(ns, id string) (f store.FileMeta, err error) {
	err = s.db.View(func(tx *bbolt.Tx) error {
		b, _ := sub(tx, ns, bktFiles, false)
		return get(b, []byte(id), &f)
	})
	return f, err
}

// ListFiles implements store.Store.
func (s *Store) ListFiles(ns string, after store.FilePos, cutoff time.Time, limit int) ([]store.FileMeta, error) {
	var out []store.FileMeta
	err := s.db.View(func(tx *bbolt.Tx) error {
		fb, _ := fileBkts(tx, ns, false)
		if !fb.ok() {
			return nil
		}
		c := fb.order.Cursor()
		var k []byte
		if after.IsZero() {
			k, _ = c.Last()
		} else if k, _ = c.Seek(fileOrderKey(after)); k == nil {
			k, _ = c.Last()
		} else {
			k, _ = c.Prev()
		}
		for ; k != nil && (limit <= 0 || len(out) < limit); k, _ = c.Prev() {
			var f store.FileMeta
			if err := get(fb.meta, k[8:], &f); err != nil {
				return err
			}
			if !f.ReceivedAt.After(cutoff) {
				break // everything further back is older
			}
			out = append(out, f)
		}
		return nil
	})
	return out, err
}

// DeleteFile implements store.Store.
func (s *Store) DeleteFile(ns, id string) (f store.FileMeta, err error) {
	err = s.db.Update(func(tx *bbolt.Tx) error {
		fb, _ := fileBkts(tx, ns, false)
		if !fb.ok() {
			return store.ErrNotFound
		}
		if err := get(fb.meta, []byte(id), &f); err != nil {
			return err
		}
		return fb.remove(f)
	})
	return f, err
}

// ExpireFiles implements store.Store.
func (s *Store) ExpireFiles(ns string, cutoff time.Time) ([]store.FileMeta, error) {
	collect := func(tx *bbolt.Tx) ([]store.FileMeta, error) {
		fb, _ := fileBkts(tx, ns, false)
		if !fb.ok() {
			return nil, nil
		}
		var out []store.FileMeta
		end := fileOrderKey(store.FilePos{ReceivedAt: cutoff.Add(time.Nanosecond)})
		c := fb.order.Cursor()
		for k, _ := c.First(); k != nil && bytes.Compare(k, end) < 0; k, _ = c.Next() {
			var f store.FileMeta
			if err := get(fb.meta, k[8:], &f); err != nil {
				return nil, err
			}
			out = append(out, f)
		}
		return out, nil
	}
	return updateIfAny(s.db, collect, func(tx *bbolt.Tx, files []store.FileMeta) error {
		fb, _ := fileBkts(tx, ns, false)
		for _, f := range files {
			if err := fb.remove(f); err != nil {
				return err
			}
		}
		return nil
	})
}

// FilesUsage implements store.Store.
func (s *Store) FilesUsage(ns string, cutoff time.Time) (count int, total uint64, err error) {
	err = s.db.View(func(tx *bbolt.Tx) error {
		b, _ := sub(tx, ns, bktFiles, false)
		if b == nil {
			return nil
		}
		return b.ForEach(func(_, v []byte) error {
			var f struct {
				PlaintextSize uint64
				ChunkCount    uint32
				ReceivedAt    time.Time
			}
			if err := json.Unmarshal(v, &f); err != nil {
				return err
			}
			if f.ReceivedAt.After(cutoff) {
				count++
				total += store.FileCost(f.PlaintextSize, f.ChunkCount)
			}
			return nil
		})
	})
	return count, total, err
}
