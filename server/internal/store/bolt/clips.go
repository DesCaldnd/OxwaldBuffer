package bolt

import (
	"bytes"
	"encoding/binary"
	"encoding/json"
	"errors"
	"slices"
	"time"

	bbolt "go.etcd.io/bbolt"

	"buffer/server/internal/store"
)

type clipRecord struct {
	store.ClipMeta
	Seq uint64
}

func orderKey(received time.Time, seq uint64) []byte {
	k := binary.BigEndian.AppendUint64(nil, uint64(received.UnixNano())^(1<<63))
	return binary.BigEndian.AppendUint64(k, seq)
}

func chunkPrefix(id string) []byte { return append([]byte(id), 0) }

func chunkKey(id string, i uint32) []byte { return binary.BigEndian.AppendUint32(chunkPrefix(id), i) }

type clipBuckets struct{ meta, order, chunks *bbolt.Bucket }

func clipBkts(tx *bbolt.Tx, ns string, create bool) (clipBuckets, error) {
	var cb clipBuckets
	var err error
	if cb.meta, err = sub(tx, ns, bktClips, create); err != nil {
		return cb, err
	}
	if cb.order, err = sub(tx, ns, bktOrder, create); err != nil {
		return cb, err
	}
	cb.chunks, err = sub(tx, ns, bktChunks, create)
	return cb, err
}

func (cb clipBuckets) ok() bool { return cb.meta != nil && cb.order != nil && cb.chunks != nil }

func (cb clipBuckets) remove(id string) error {
	var rec clipRecord
	if err := get(cb.meta, []byte(id), &rec); err != nil {
		return err
	}
	if err := cb.order.Delete(orderKey(rec.ReceivedAt, rec.Seq)); err != nil {
		return err
	}
	if err := deletePrefix(cb.chunks, chunkPrefix(id)); err != nil {
		return err
	}
	return cb.meta.Delete([]byte(id))
}

func (cb clipBuckets) load(id string, withChunks bool) (store.Clip, error) {
	var rec clipRecord
	if err := get(cb.meta, []byte(id), &rec); err != nil {
		return store.Clip{}, err
	}
	c := store.Clip{ClipMeta: rec.ClipMeta}
	if withChunks {
		c.Chunks = make([][]byte, rec.ChunkCount)
		for i := range rec.ChunkCount {
			v := cb.chunks.Get(chunkKey(id, i))
			if v == nil {
				return store.Clip{}, errors.New("bolt: clip chunk missing")
			}
			c.Chunks[i] = bytes.Clone(v)
		}
	}
	return c, nil
}

// PutClip implements store.Store.
func (s *Store) PutClip(c store.Clip, historySize int) ([]string, error) {
	var evicted []string
	err := s.db.Update(func(tx *bbolt.Tx) error {
		cb, err := clipBkts(tx, c.Namespace, true)
		if err != nil {
			return err
		}
		if cb.meta.Get([]byte(c.ID)) != nil {
			return store.ErrExists
		}
		seq, err := cb.order.NextSequence()
		if err != nil {
			return err
		}
		c.ChunkCount = uint32(len(c.Chunks))
		if err := put(cb.meta, []byte(c.ID), clipRecord{ClipMeta: c.ClipMeta, Seq: seq}); err != nil {
			return err
		}
		if err := cb.order.Put(orderKey(c.ReceivedAt, seq), []byte(c.ID)); err != nil {
			return err
		}
		for i, ch := range c.Chunks {
			if err := cb.chunks.Put(chunkKey(c.ID, uint32(i)), ch); err != nil {
				return err
			}
		}
		evicted, err = cb.evict(historySize)
		return err
	})
	return evicted, err
}

// evict deletes the oldest unpinned clips beyond historySize unpinned ones
// and returns their ids, oldest first.
func (cb clipBuckets) evict(historySize int) ([]string, error) {
	if historySize <= 0 {
		return nil, nil
	}
	var victims []string
	n := 0
	cur := cb.order.Cursor()
	for k, v := cur.Last(); k != nil; k, v = cur.Prev() {
		// Only the pin state is needed: decoding the whole record of
		// every clip dominated PutClip (BenchmarkPutClip1000).
		var rec struct{ Pinned bool }
		if err := get(cb.meta, v, &rec); err != nil {
			return nil, err
		}
		if rec.Pinned {
			continue
		}
		if n++; n > historySize {
			victims = append(victims, string(v))
		}
	}
	slices.Reverse(victims)
	for _, id := range victims {
		if err := cb.remove(id); err != nil {
			return nil, err
		}
	}
	return victims, nil
}

// EvictClips implements store.Store.
func (s *Store) EvictClips(ns string, historySize int) ([]string, error) {
	var evicted []string
	err := s.db.Update(func(tx *bbolt.Tx) error {
		cb, _ := clipBkts(tx, ns, false)
		if !cb.ok() {
			return nil
		}
		var err error
		evicted, err = cb.evict(historySize)
		return err
	})
	return evicted, err
}

// SetClipPinned implements store.Store.
func (s *Store) SetClipPinned(ns, id string, pinned bool, at time.Time, by string) (m store.ClipMeta, err error) {
	err = s.db.Update(func(tx *bbolt.Tx) error {
		cb, _ := clipBkts(tx, ns, false)
		if !cb.ok() {
			return store.ErrNotFound
		}
		var rec clipRecord
		if err := get(cb.meta, []byte(id), &rec); err != nil {
			return err
		}
		rec.ClipMeta = store.WithPin(rec.ClipMeta, pinned, at, by)
		m = rec.ClipMeta
		return put(cb.meta, []byte(id), rec)
	})
	return m, err
}

// ExpireSensitiveClips implements store.Store.
func (s *Store) ExpireSensitiveClips(ns string, now time.Time) ([]string, error) {
	collect := func(tx *bbolt.Tx) ([]string, error) {
		cb, _ := clipBkts(tx, ns, false)
		if !cb.ok() {
			return nil, nil
		}
		var out []string
		err := cb.meta.ForEach(func(k, v []byte) error {
			var rec struct {
				ReceivedAt          time.Time
				SensitiveTTLSeconds uint32
			}
			if err := json.Unmarshal(v, &rec); err != nil {
				return err
			}
			m := store.ClipMeta{ReceivedAt: rec.ReceivedAt, SensitiveTTLSeconds: rec.SensitiveTTLSeconds}
			if exp := m.SensitiveExpiry(); !exp.IsZero() && !exp.After(now) {
				out = append(out, string(k))
			}
			return nil
		})
		return out, err
	}
	return updateIfAny(s.db, collect, removeClips(ns))
}

// removeClips deletes the clips ids of ns (updateIfAny apply).
func removeClips(ns string) func(tx *bbolt.Tx, ids []string) error {
	return func(tx *bbolt.Tx, ids []string) error {
		cb, _ := clipBkts(tx, ns, false)
		for _, id := range ids {
			if err := cb.remove(id); err != nil {
				return err
			}
		}
		return nil
	}
}

// GetClip implements store.Store.
func (s *Store) GetClip(ns, id string) (c store.Clip, err error) {
	err = s.db.View(func(tx *bbolt.Tx) error {
		cb, _ := clipBkts(tx, ns, false)
		if !cb.ok() {
			return store.ErrNotFound
		}
		c, err = cb.load(id, true)
		return err
	})
	return c, err
}

// GetClipMeta implements store.Store.
func (s *Store) GetClipMeta(ns, id string) (m store.ClipMeta, err error) {
	err = s.db.View(func(tx *bbolt.Tx) error {
		cb, _ := clipBkts(tx, ns, false)
		if !cb.ok() {
			return store.ErrNotFound
		}
		c, err := cb.load(id, false)
		m = c.ClipMeta
		return err
	})
	return m, err
}

// HasClip implements store.Store.
func (s *Store) HasClip(ns, id string) (ok bool, err error) {
	err = s.db.View(func(tx *bbolt.Tx) error {
		b, _ := sub(tx, ns, bktClips, false)
		ok = b != nil && b.Get([]byte(id)) != nil
		return nil
	})
	return ok, err
}

// LatestClip implements store.Store.
func (s *Store) LatestClip(ns string) (c store.Clip, err error) {
	err = s.db.View(func(tx *bbolt.Tx) error {
		cb, _ := clipBkts(tx, ns, false)
		if !cb.ok() {
			return store.ErrNotFound
		}
		k, v := cb.order.Cursor().Last()
		if k == nil {
			return store.ErrNotFound
		}
		c, err = cb.load(string(v), true)
		return err
	})
	return c, err
}

// ListClips implements store.Store.
func (s *Store) ListClips(ns string, limit int) ([]store.ClipMeta, error) {
	var out []store.ClipMeta
	err := s.db.View(func(tx *bbolt.Tx) error {
		cb, _ := clipBkts(tx, ns, false)
		if !cb.ok() {
			return nil
		}
		cur := cb.order.Cursor()
		for k, v := cur.Last(); k != nil && (limit <= 0 || len(out) < limit); k, v = cur.Prev() {
			c, err := cb.load(string(v), false)
			if err != nil {
				return err
			}
			out = append(out, c.ClipMeta)
		}
		return nil
	})
	return out, err
}

// DeleteClip implements store.Store.
func (s *Store) DeleteClip(ns, id string) error {
	return s.db.Update(func(tx *bbolt.Tx) error {
		cb, _ := clipBkts(tx, ns, false)
		if !cb.ok() {
			return store.ErrNotFound
		}
		return cb.remove(id)
	})
}

// ExpireClips implements store.Store.
func (s *Store) ExpireClips(ns string, before time.Time) ([]string, error) {
	collect := func(tx *bbolt.Tx) ([]string, error) {
		cb, _ := clipBkts(tx, ns, false)
		if !cb.ok() {
			return nil, nil
		}
		var out []string
		limit := orderKey(before, 0)
		cur := cb.order.Cursor()
		for k, v := cur.First(); k != nil && bytes.Compare(k, limit) < 0; k, v = cur.Next() {
			c, err := cb.load(string(v), false)
			if err != nil {
				return nil, err
			}
			if !c.Pinned {
				out = append(out, string(v))
			}
		}
		return out, nil
	}
	return updateIfAny(s.db, collect, removeClips(ns))
}

// CreateFamily implements store.Store.
func (s *Store) CreateFamily(f store.Family) error {
	return s.db.Update(func(tx *bbolt.Tx) error {
		b := tx.Bucket(bktFamilies)
		if b.Get([]byte(f.ID)) != nil {
			return store.ErrExists
		}
		return put(b, []byte(f.ID), f)
	})
}

// GetFamily implements store.Store.
func (s *Store) GetFamily(id string) (f store.Family, err error) {
	err = s.db.View(func(tx *bbolt.Tx) error { return get(tx.Bucket(bktFamilies), []byte(id), &f) })
	return f, err
}

// RevokeFamily implements store.Store.
func (s *Store) RevokeFamily(id string) error {
	return s.db.Update(func(tx *bbolt.Tx) error {
		b := tx.Bucket(bktFamilies)
		var f store.Family
		if err := get(b, []byte(id), &f); err != nil {
			return err
		}
		f.Revoked = true
		return put(b, []byte(id), f)
	})
}

// RevokeDeviceFamilies implements store.Store.
func (s *Store) RevokeDeviceFamilies(ns, deviceID, except string) ([]string, error) {
	var out []string
	err := s.db.Update(func(tx *bbolt.Tx) error {
		b := tx.Bucket(bktFamilies)
		var fams []store.Family
		if err := b.ForEach(func(_, v []byte) error {
			var f store.Family
			if err := json.Unmarshal(v, &f); err != nil {
				return err
			}
			if f.Namespace == ns && f.DeviceID == deviceID && f.ID != except && !f.Revoked {
				fams = append(fams, f)
			}
			return nil
		}); err != nil {
			return err
		}
		for _, f := range fams {
			f.Revoked = true
			if err := put(b, []byte(f.ID), f); err != nil {
				return err
			}
			out = append(out, f.ID)
		}
		return nil
	})
	return out, err
}

// PutRefreshToken implements store.Store.
func (s *Store) PutRefreshToken(t store.RefreshToken) error {
	return s.db.Update(func(tx *bbolt.Tx) error { return put(tx.Bucket(bktTokens), []byte(t.Hash), t) })
}

// UseRefreshToken implements store.Store.
func (s *Store) UseRefreshToken(hash string) (t store.RefreshToken, err error) {
	err = s.db.Update(func(tx *bbolt.Tx) error {
		b := tx.Bucket(bktTokens)
		if err := get(b, []byte(hash), &t); err != nil {
			return err
		}
		used := t
		used.Used = true
		return put(b, []byte(hash), used)
	})
	return t, err
}

// DeleteExpiredTokens implements store.Store.
func (s *Store) DeleteExpiredTokens(now time.Time) error {
	// Read-only first: most sweeps find nothing (see updateIfAny).
	expired := false
	if err := s.db.View(func(tx *bbolt.Tx) error {
		return tx.Bucket(bktTokens).ForEach(func(_, v []byte) error {
			var t struct{ ExpiresAt time.Time }
			if err := json.Unmarshal(v, &t); err != nil {
				return err
			}
			expired = expired || t.ExpiresAt.Before(now)
			return nil
		})
	}); err != nil || !expired {
		return err
	}
	return s.db.Update(func(tx *bbolt.Tx) error {
		b := tx.Bucket(bktTokens)
		touched := map[string]bool{}
		live := map[string]bool{}
		var dead [][]byte
		if err := b.ForEach(func(k, v []byte) error {
			var t store.RefreshToken
			if err := json.Unmarshal(v, &t); err != nil {
				return err
			}
			if t.ExpiresAt.Before(now) {
				dead = append(dead, bytes.Clone(k))
				touched[t.FamilyID] = true
			} else {
				live[t.FamilyID] = true
			}
			return nil
		}); err != nil {
			return err
		}
		for _, k := range dead {
			if err := b.Delete(k); err != nil {
				return err
			}
		}
		fb := tx.Bucket(bktFamilies)
		for id := range touched {
			if !live[id] {
				if err := fb.Delete([]byte(id)); err != nil {
					return err
				}
			}
		}
		return nil
	})
}
