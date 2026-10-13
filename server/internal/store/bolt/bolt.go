// Package bolt is the persistent store.Store on top of go.etcd.io/bbolt.
//
// Layout:
//
//	namespaces/<ns>/state                      JSON NamespaceState
//	namespaces/<ns>/devices/<id>               JSON Device
//	namespaces/<ns>/epochs/<u32 epoch>         JSON Epoch
//	namespaces/<ns>/envelopes/<recipient>\0<u32 epoch><sender>  JSON Envelope
//	namespaces/<ns>/clips/<id>                 JSON clip metadata (+seq)
//	namespaces/<ns>/order/<u64 received><u64 seq>  clip id
//	namespaces/<ns>/chunks/<id>\0<u32 index>   ciphertext
//	namespaces/<ns>/files/<id>                 JSON store.FileMeta
//	namespaces/<ns>/fileorder/<u64 received><id>  empty (feed order)
//	families/<id>                              JSON Family
//	tokens/<sha256 hex>                        JSON RefreshToken
package bolt

import (
	"bytes"
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"sort"
	"time"

	bbolt "go.etcd.io/bbolt"

	"buffer/server/internal/store"
)

var (
	bktNamespaces = []byte("namespaces")
	bktFamilies   = []byte("families")
	bktTokens     = []byte("tokens")

	keyState     = []byte("state")
	bktDevices   = []byte("devices")
	bktEpochs    = []byte("epochs")
	bktEnvelopes = []byte("envelopes")
	bktClips     = []byte("clips")
	bktOrder     = []byte("order")
	bktChunks    = []byte("chunks")
	bktFiles     = []byte("files")
	bktFileOrder = []byte("fileorder")
)

// Store is a bbolt-backed store.Store.
type Store struct {
	db *bbolt.DB
}

var _ store.Store = (*Store)(nil)

// Open opens (creating if needed) the database file with mode 0600.
func Open(path string) (*Store, error) {
	db, err := bbolt.Open(path, 0o600, &bbolt.Options{Timeout: 2 * time.Second})
	if err != nil {
		return nil, fmt.Errorf("opening %s: %w", path, err)
	}
	err = db.Update(func(tx *bbolt.Tx) error {
		for _, b := range [][]byte{bktNamespaces, bktFamilies, bktTokens} {
			if _, err := tx.CreateBucketIfNotExists(b); err != nil {
				return err
			}
		}
		return nil
	})
	if err != nil {
		_ = db.Close()
		return nil, err
	}
	return &Store{db: db}, nil
}

// Close implements store.Store.
func (s *Store) Close() error { return s.db.Close() }

// nsBucket returns the namespace bucket (nil if absent and !create).
func nsBucket(tx *bbolt.Tx, ns string, create bool) (*bbolt.Bucket, error) {
	root := tx.Bucket(bktNamespaces)
	if !create {
		return root.Bucket([]byte(ns)), nil
	}
	return root.CreateBucketIfNotExists([]byte(ns))
}

// sub returns a sub-bucket of the namespace bucket (nil if absent and !create).
func sub(tx *bbolt.Tx, ns string, name []byte, create bool) (*bbolt.Bucket, error) {
	b, err := nsBucket(tx, ns, create)
	if err != nil || b == nil {
		return nil, err
	}
	if !create {
		return b.Bucket(name), nil
	}
	return b.CreateBucketIfNotExists(name)
}

func put(b *bbolt.Bucket, k []byte, v any) error {
	data, err := json.Marshal(v)
	if err != nil {
		return err
	}
	return b.Put(k, data)
}

func get(b *bbolt.Bucket, k []byte, v any) error {
	if b == nil {
		return store.ErrNotFound
	}
	data := b.Get(k)
	if data == nil {
		return store.ErrNotFound
	}
	return json.Unmarshal(data, v)
}

// updateIfAny runs collect in a read-only transaction and, only if it finds
// something, again in a write transaction followed by apply. Every bbolt
// write transaction ends with an fsync, even an empty one: the janitor's
// periodic sweeps, which usually find nothing to delete, stay read-only.
func updateIfAny[T any](db *bbolt.DB, collect func(tx *bbolt.Tx) ([]T, error), apply func(tx *bbolt.Tx, items []T) error) ([]T, error) {
	var found []T
	err := db.View(func(tx *bbolt.Tx) error {
		var err error
		found, err = collect(tx)
		return err
	})
	if err != nil || len(found) == 0 {
		return nil, err
	}
	var out []T
	err = db.Update(func(tx *bbolt.Tx) error {
		var err error
		if out, err = collect(tx); err != nil || len(out) == 0 {
			return err
		}
		return apply(tx, out)
	})
	return out, err
}

func u32(v uint32) []byte { return binary.BigEndian.AppendUint32(nil, v) }

// GetNamespace implements store.Store.
func (s *Store) GetNamespace(ns string) (st store.NamespaceState, err error) {
	err = s.db.View(func(tx *bbolt.Tx) error {
		b, _ := nsBucket(tx, ns, false)
		return get(b, keyState, &st)
	})
	if errors.Is(err, store.ErrNotFound) {
		return store.NamespaceState{Name: ns}, nil
	}
	return st, err
}

func getState(tx *bbolt.Tx, ns string) (store.NamespaceState, error) {
	b, _ := nsBucket(tx, ns, false)
	var st store.NamespaceState
	if err := get(b, keyState, &st); err != nil {
		if errors.Is(err, store.ErrNotFound) {
			return store.NamespaceState{Name: ns}, nil
		}
		return st, err
	}
	return st, nil
}

func putState(tx *bbolt.Tx, st store.NamespaceState) error {
	b, err := nsBucket(tx, st.Name, true)
	if err != nil {
		return err
	}
	return put(b, keyState, st)
}

// PutNamespace implements store.Store.
func (s *Store) PutNamespace(st store.NamespaceState) error {
	return s.db.Update(func(tx *bbolt.Tx) error { return putState(tx, st) })
}

// ListNamespaces implements store.Store.
func (s *Store) ListNamespaces() ([]string, error) {
	var out []string
	err := s.db.View(func(tx *bbolt.Tx) error {
		return tx.Bucket(bktNamespaces).ForEachBucket(func(k []byte) error {
			out = append(out, string(k))
			return nil
		})
	})
	sort.Strings(out)
	return out, err
}

// DeleteNamespace implements store.Store.
func (s *Store) DeleteNamespace(ns string) error {
	return s.db.Update(func(tx *bbolt.Tx) error {
		root := tx.Bucket(bktNamespaces)
		if root.Bucket([]byte(ns)) != nil {
			if err := root.DeleteBucket([]byte(ns)); err != nil {
				return err
			}
		}
		if err := deleteWhere(tx.Bucket(bktFamilies), func(v []byte) bool {
			var f store.Family
			return json.Unmarshal(v, &f) == nil && f.Namespace == ns
		}); err != nil {
			return err
		}
		return deleteWhere(tx.Bucket(bktTokens), func(v []byte) bool {
			var t store.RefreshToken
			return json.Unmarshal(v, &t) == nil && t.Namespace == ns
		})
	})
}

func deleteWhere(b *bbolt.Bucket, match func(v []byte) bool) error {
	var keys [][]byte
	if err := b.ForEach(func(k, v []byte) error {
		if match(v) {
			keys = append(keys, bytes.Clone(k))
		}
		return nil
	}); err != nil {
		return err
	}
	for _, k := range keys {
		if err := b.Delete(k); err != nil {
			return err
		}
	}
	return nil
}

// GetDevice implements store.Store.
func (s *Store) GetDevice(ns, id string) (d store.Device, err error) {
	err = s.db.View(func(tx *bbolt.Tx) error {
		b, _ := sub(tx, ns, bktDevices, false)
		return get(b, []byte(id), &d)
	})
	return d, err
}

// ListDevices implements store.Store.
func (s *Store) ListDevices(ns string) ([]store.Device, error) {
	var out []store.Device
	err := s.db.View(func(tx *bbolt.Tx) error {
		b, _ := sub(tx, ns, bktDevices, false)
		if b == nil {
			return nil
		}
		return b.ForEach(func(_, v []byte) error {
			var d store.Device
			if err := json.Unmarshal(v, &d); err != nil {
				return err
			}
			out = append(out, d)
			return nil
		})
	})
	store.SortDevices(out)
	return out, err
}

func putDevice(tx *bbolt.Tx, d store.Device) error {
	b, err := sub(tx, d.Namespace, bktDevices, true)
	if err != nil {
		return err
	}
	return put(b, []byte(d.ID), d)
}

// PutDevice implements store.Store.
func (s *Store) PutDevice(d store.Device) error {
	return s.db.Update(func(tx *bbolt.Tx) error { return putDevice(tx, d) })
}

func raiseKeyEpoch(tx *bbolt.Tx, ns, id string, epoch uint32) error {
	b, _ := sub(tx, ns, bktDevices, false)
	var d store.Device
	if err := get(b, []byte(id), &d); err != nil {
		if errors.Is(err, store.ErrNotFound) {
			return nil
		}
		return err
	}
	if d.KeyEpoch >= epoch {
		return nil
	}
	d.KeyEpoch = epoch
	return putDevice(tx, d)
}

// CreateEpoch implements store.Store.
func (s *Store) CreateEpoch(e store.Epoch, envs []store.Envelope) error {
	return s.db.Update(func(tx *bbolt.Tx) error {
		st, err := getState(tx, e.Namespace)
		if err != nil {
			return err
		}
		if err := store.CheckNextEpoch(st.CurrentEpoch, e.Epoch); err != nil {
			return err
		}
		b, err := sub(tx, e.Namespace, bktEpochs, true)
		if err != nil {
			return err
		}
		if err := put(b, u32(e.Epoch), e); err != nil {
			return err
		}
		st.CurrentEpoch, st.RotationRequired = e.Epoch, false
		if err := putState(tx, st); err != nil {
			return err
		}
		if err := raiseKeyEpoch(tx, e.Namespace, e.CreatedBy, e.Epoch); err != nil {
			return err
		}
		return putEnvelopes(tx, e.Namespace, envs)
	})
}

// GetEpoch implements store.Store.
func (s *Store) GetEpoch(ns string, epoch uint32) (e store.Epoch, err error) {
	err = s.db.View(func(tx *bbolt.Tx) error {
		b, _ := sub(tx, ns, bktEpochs, false)
		return get(b, u32(epoch), &e)
	})
	return e, err
}

// ListEpochs implements store.Store.
func (s *Store) ListEpochs(ns string) ([]store.Epoch, error) {
	var out []store.Epoch
	err := s.db.View(func(tx *bbolt.Tx) error {
		b, _ := sub(tx, ns, bktEpochs, false)
		if b == nil {
			return nil
		}
		// Keys are big-endian epochs: ForEach is ascending.
		return b.ForEach(func(_, v []byte) error {
			var e store.Epoch
			if err := json.Unmarshal(v, &e); err != nil {
				return err
			}
			out = append(out, e)
			return nil
		})
	})
	return out, err
}

func envKey(recipient string, epoch uint32, sender string) []byte {
	k := append([]byte(recipient), 0)
	k = binary.BigEndian.AppendUint32(k, epoch)
	return append(k, sender...)
}

func putEnvelopes(tx *bbolt.Tx, ns string, envs []store.Envelope) error {
	if len(envs) == 0 {
		return nil
	}
	b, err := sub(tx, ns, bktEnvelopes, true)
	if err != nil {
		return err
	}
	for _, e := range envs {
		if err := put(b, envKey(e.Recipient, e.Epoch, e.Sender), e); err != nil {
			return err
		}
		if err := raiseKeyEpoch(tx, ns, e.Recipient, e.Epoch); err != nil {
			return err
		}
	}
	return nil
}

// PutEnvelopes implements store.Store.
func (s *Store) PutEnvelopes(ns string, envs []store.Envelope) error {
	return s.db.Update(func(tx *bbolt.Tx) error { return putEnvelopes(tx, ns, envs) })
}

// ListEnvelopes implements store.Store.
func (s *Store) ListEnvelopes(ns, recipient string, minEpoch uint32) ([]store.Envelope, error) {
	var out []store.Envelope
	err := s.db.View(func(tx *bbolt.Tx) error {
		b, _ := sub(tx, ns, bktEnvelopes, false)
		if b == nil {
			return nil
		}
		prefix := append([]byte(recipient), 0)
		c := b.Cursor()
		for k, v := c.Seek(envKey(recipient, minEpoch, "")); k != nil && bytes.HasPrefix(k, prefix); k, v = c.Next() {
			var e store.Envelope
			if err := json.Unmarshal(v, &e); err != nil {
				return err
			}
			out = append(out, e)
		}
		return nil
	})
	store.SortEnvelopes(out)
	return out, err
}

// DeleteEnvelopes implements store.Store.
func (s *Store) DeleteEnvelopes(ns, recipient string) error {
	return s.db.Update(func(tx *bbolt.Tx) error {
		b, _ := sub(tx, ns, bktEnvelopes, false)
		if b == nil {
			return nil
		}
		return deletePrefix(b, append([]byte(recipient), 0))
	})
}

// DeleteEnvelopesBelow implements store.Store.
func (s *Store) DeleteEnvelopesBelow(ns string, epoch uint32) (int, error) {
	collect := func(tx *bbolt.Tx) ([][]byte, error) {
		b, _ := sub(tx, ns, bktEnvelopes, false)
		if b == nil {
			return nil, nil
		}
		var keys [][]byte
		err := b.ForEach(func(k, _ []byte) error {
			// recipient \0 u32(epoch) sender; device ids never contain \0.
			i := bytes.IndexByte(k, 0)
			if i < 0 || len(k) < i+5 {
				return errors.New("bolt: malformed envelope key")
			}
			if binary.BigEndian.Uint32(k[i+1:]) < epoch {
				keys = append(keys, bytes.Clone(k))
			}
			return nil
		})
		return keys, err
	}
	keys, err := updateIfAny(s.db, collect, func(tx *bbolt.Tx, keys [][]byte) error {
		b, _ := sub(tx, ns, bktEnvelopes, false)
		for _, k := range keys {
			if err := b.Delete(k); err != nil {
				return err
			}
		}
		return nil
	})
	if err != nil {
		return 0, err
	}
	return len(keys), nil
}

func deletePrefix(b *bbolt.Bucket, prefix []byte) error {
	var keys [][]byte
	c := b.Cursor()
	for k, _ := c.Seek(prefix); k != nil && bytes.HasPrefix(k, prefix); k, _ = c.Next() {
		keys = append(keys, bytes.Clone(k))
	}
	for _, k := range keys {
		if err := b.Delete(k); err != nil {
			return err
		}
	}
	return nil
}
