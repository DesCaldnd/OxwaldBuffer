// Package memory is an in-memory store.Store for tests and ephemeral runs.
package memory

import (
	"bytes"
	"sort"
	"sync"
	"time"

	"buffer/server/internal/store"
)

type envKey struct {
	epoch             uint32
	sender, recipient string
}

type clipEntry struct {
	clip store.Clip
	seq  uint64
}

type nsData struct {
	state     store.NamespaceState
	hasState  bool
	devices   map[string]store.Device
	epochs    map[uint32]store.Epoch
	envelopes map[envKey]store.Envelope
	clips     map[string]clipEntry
	files     map[string]store.FileMeta
}

// Store is an in-memory store.Store.
type Store struct {
	mu       sync.Mutex
	ns       map[string]*nsData
	families map[string]store.Family
	tokens   map[string]store.RefreshToken
	seq      uint64
}

var _ store.Store = (*Store)(nil)

// New returns an empty store.
func New() *Store {
	return &Store{ns: map[string]*nsData{}, families: map[string]store.Family{}, tokens: map[string]store.RefreshToken{}}
}

func (s *Store) data(ns string) *nsData {
	d := s.ns[ns]
	if d == nil {
		d = &nsData{
			state:     store.NamespaceState{Name: ns},
			devices:   map[string]store.Device{},
			epochs:    map[uint32]store.Epoch{},
			envelopes: map[envKey]store.Envelope{},
			clips:     map[string]clipEntry{},
			files:     map[string]store.FileMeta{},
		}
		s.ns[ns] = d
	}
	return d
}

func cp(b []byte) []byte {
	if b == nil {
		return nil
	}
	return bytes.Clone(b)
}

func copyDevice(d store.Device) store.Device {
	d.PublicKey, d.Proof = cp(d.PublicKey), cp(d.Proof)
	d.SigningPublicKey, d.SigningKeyProof = cp(d.SigningPublicKey), cp(d.SigningKeyProof)
	return d
}

func copyEnvelope(e store.Envelope) store.Envelope {
	e.HKDFSalt, e.Nonce, e.Ciphertext = cp(e.HKDFSalt), cp(e.Nonce), cp(e.Ciphertext)
	e.SenderPublicKey, e.SenderProof = cp(e.SenderPublicKey), cp(e.SenderProof)
	return e
}

func copyMeta(m store.ClipMeta) store.ClipMeta {
	m.NoncePrefix, m.Signature = cp(m.NoncePrefix), cp(m.Signature)
	return m
}

func copyClip(c store.Clip) store.Clip {
	c.ClipMeta = copyMeta(c.ClipMeta)
	chunks := make([][]byte, len(c.Chunks))
	for i, ch := range c.Chunks {
		chunks[i] = cp(ch)
	}
	c.Chunks = chunks
	return c
}

// GetNamespace implements store.Store.
func (s *Store) GetNamespace(ns string) (store.NamespaceState, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if d := s.ns[ns]; d != nil {
		return d.state, nil
	}
	return store.NamespaceState{Name: ns}, nil
}

// PutNamespace implements store.Store.
func (s *Store) PutNamespace(st store.NamespaceState) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	d := s.data(st.Name)
	d.state, d.hasState = st, true
	return nil
}

// ListNamespaces implements store.Store.
func (s *Store) ListNamespaces() ([]string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	var out []string
	for name, d := range s.ns {
		if d.hasState || len(d.devices) > 0 || len(d.clips) > 0 || len(d.files) > 0 || len(d.epochs) > 0 || len(d.envelopes) > 0 {
			out = append(out, name)
		}
	}
	sort.Strings(out)
	return out, nil
}

// DeleteNamespace implements store.Store.
func (s *Store) DeleteNamespace(ns string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	delete(s.ns, ns)
	for id, f := range s.families {
		if f.Namespace == ns {
			delete(s.families, id)
		}
	}
	for h, t := range s.tokens {
		if t.Namespace == ns {
			delete(s.tokens, h)
		}
	}
	return nil
}

// GetDevice implements store.Store.
func (s *Store) GetDevice(ns, id string) (store.Device, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if d := s.ns[ns]; d != nil {
		if dev, ok := d.devices[id]; ok {
			return copyDevice(dev), nil
		}
	}
	return store.Device{}, store.ErrNotFound
}

// ListDevices implements store.Store.
func (s *Store) ListDevices(ns string) ([]store.Device, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	var out []store.Device
	if d := s.ns[ns]; d != nil {
		for _, dev := range d.devices {
			out = append(out, copyDevice(dev))
		}
	}
	store.SortDevices(out)
	return out, nil
}

// PutDevice implements store.Store.
func (s *Store) PutDevice(dev store.Device) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.data(dev.Namespace).devices[dev.ID] = copyDevice(dev)
	return nil
}

func (d *nsData) raiseKeyEpoch(id string, epoch uint32) {
	if dev, ok := d.devices[id]; ok && dev.KeyEpoch < epoch {
		dev.KeyEpoch = epoch
		d.devices[id] = dev
	}
}

// CreateEpoch implements store.Store.
func (s *Store) CreateEpoch(e store.Epoch, envs []store.Envelope) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	d := s.data(e.Namespace)
	if err := store.CheckNextEpoch(d.state.CurrentEpoch, e.Epoch); err != nil {
		return err
	}
	d.epochs[e.Epoch] = e
	d.state.CurrentEpoch, d.state.RotationRequired, d.hasState = e.Epoch, false, true
	d.raiseKeyEpoch(e.CreatedBy, e.Epoch)
	for _, env := range envs {
		d.envelopes[envKey{env.Epoch, env.Sender, env.Recipient}] = copyEnvelope(env)
		d.raiseKeyEpoch(env.Recipient, env.Epoch)
	}
	return nil
}

// GetEpoch implements store.Store.
func (s *Store) GetEpoch(ns string, epoch uint32) (store.Epoch, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if d := s.ns[ns]; d != nil {
		if e, ok := d.epochs[epoch]; ok {
			return e, nil
		}
	}
	return store.Epoch{}, store.ErrNotFound
}

// ListEpochs implements store.Store.
func (s *Store) ListEpochs(ns string) ([]store.Epoch, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	var out []store.Epoch
	if d := s.ns[ns]; d != nil {
		for _, e := range d.epochs {
			out = append(out, e)
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Epoch < out[j].Epoch })
	return out, nil
}

// DeleteEnvelopesBelow implements store.Store.
func (s *Store) DeleteEnvelopesBelow(ns string, epoch uint32) (int, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	n := 0
	if d := s.ns[ns]; d != nil {
		for k := range d.envelopes {
			if k.epoch < epoch {
				delete(d.envelopes, k)
				n++
			}
		}
	}
	return n, nil
}

// PutEnvelopes implements store.Store.
func (s *Store) PutEnvelopes(ns string, envs []store.Envelope) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	d := s.data(ns)
	for _, env := range envs {
		d.envelopes[envKey{env.Epoch, env.Sender, env.Recipient}] = copyEnvelope(env)
		d.raiseKeyEpoch(env.Recipient, env.Epoch)
	}
	return nil
}

// ListEnvelopes implements store.Store.
func (s *Store) ListEnvelopes(ns, recipient string, minEpoch uint32) ([]store.Envelope, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	var out []store.Envelope
	if d := s.ns[ns]; d != nil {
		for k, e := range d.envelopes {
			if k.recipient == recipient && k.epoch >= minEpoch {
				out = append(out, copyEnvelope(e))
			}
		}
	}
	store.SortEnvelopes(out)
	return out, nil
}

// DeleteEnvelopes implements store.Store.
func (s *Store) DeleteEnvelopes(ns, recipient string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if d := s.ns[ns]; d != nil {
		for k := range d.envelopes {
			if k.recipient == recipient {
				delete(d.envelopes, k)
			}
		}
	}
	return nil
}

// sortedClips returns entries newest first.
func (d *nsData) sortedClips() []clipEntry {
	out := make([]clipEntry, 0, len(d.clips))
	for _, c := range d.clips {
		out = append(out, c)
	}
	sort.Slice(out, func(i, j int) bool {
		a, b := out[i], out[j]
		if !a.clip.ReceivedAt.Equal(b.clip.ReceivedAt) {
			return a.clip.ReceivedAt.After(b.clip.ReceivedAt)
		}
		return a.seq > b.seq
	})
	return out
}

// PutClip implements store.Store.
func (s *Store) PutClip(c store.Clip, historySize int) ([]string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	d := s.data(c.Namespace)
	if _, ok := d.clips[c.ID]; ok {
		return nil, store.ErrExists
	}
	s.seq++
	d.clips[c.ID] = clipEntry{clip: copyClip(c), seq: s.seq}
	return d.evict(historySize), nil
}

// evict deletes the oldest unpinned clips beyond historySize unpinned ones.
func (d *nsData) evict(historySize int) []string {
	if historySize <= 0 {
		return nil
	}
	var evicted []string
	n := 0
	for _, c := range d.sortedClips() {
		if c.clip.Pinned {
			continue
		}
		if n++; n > historySize {
			evicted = append(evicted, c.clip.ID)
			delete(d.clips, c.clip.ID)
		}
	}
	// Oldest first, like the bolt store.
	for i, j := 0, len(evicted)-1; i < j; i, j = i+1, j-1 {
		evicted[i], evicted[j] = evicted[j], evicted[i]
	}
	return evicted
}

// EvictClips implements store.Store.
func (s *Store) EvictClips(ns string, historySize int) ([]string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if d := s.ns[ns]; d != nil {
		return d.evict(historySize), nil
	}
	return nil, nil
}

// SetClipPinned implements store.Store.
func (s *Store) SetClipPinned(ns, id string, pinned bool, at time.Time, by string) (store.ClipMeta, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	d := s.ns[ns]
	if d == nil {
		return store.ClipMeta{}, store.ErrNotFound
	}
	e, ok := d.clips[id]
	if !ok {
		return store.ClipMeta{}, store.ErrNotFound
	}
	e.clip.ClipMeta = store.WithPin(e.clip.ClipMeta, pinned, at, by)
	d.clips[id] = e
	return copyMeta(e.clip.ClipMeta), nil
}

// ExpireSensitiveClips implements store.Store.
func (s *Store) ExpireSensitiveClips(ns string, now time.Time) ([]string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	var out []string
	if d := s.ns[ns]; d != nil {
		for id, c := range d.clips {
			if exp := c.clip.SensitiveExpiry(); !exp.IsZero() && !exp.After(now) {
				out = append(out, id)
				delete(d.clips, id)
			}
		}
	}
	sort.Strings(out)
	return out, nil
}

// GetClip implements store.Store.
func (s *Store) GetClip(ns, id string) (store.Clip, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if d := s.ns[ns]; d != nil {
		if c, ok := d.clips[id]; ok {
			return copyClip(c.clip), nil
		}
	}
	return store.Clip{}, store.ErrNotFound
}

// GetClipMeta implements store.Store.
func (s *Store) GetClipMeta(ns, id string) (store.ClipMeta, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if d := s.ns[ns]; d != nil {
		if c, ok := d.clips[id]; ok {
			return copyMeta(c.clip.ClipMeta), nil
		}
	}
	return store.ClipMeta{}, store.ErrNotFound
}

// HasClip implements store.Store.
func (s *Store) HasClip(ns, id string) (bool, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if d := s.ns[ns]; d != nil {
		_, ok := d.clips[id]
		return ok, nil
	}
	return false, nil
}

// LatestClip implements store.Store.
func (s *Store) LatestClip(ns string) (store.Clip, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if d := s.ns[ns]; d != nil {
		if all := d.sortedClips(); len(all) > 0 {
			return copyClip(all[0].clip), nil
		}
	}
	return store.Clip{}, store.ErrNotFound
}

// ListClips implements store.Store.
func (s *Store) ListClips(ns string, limit int) ([]store.ClipMeta, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	var out []store.ClipMeta
	if d := s.ns[ns]; d != nil {
		for _, c := range d.sortedClips() {
			if limit > 0 && len(out) >= limit {
				break
			}
			out = append(out, copyMeta(c.clip.ClipMeta))
		}
	}
	return out, nil
}

// DeleteClip implements store.Store.
func (s *Store) DeleteClip(ns, id string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if d := s.ns[ns]; d != nil {
		if _, ok := d.clips[id]; ok {
			delete(d.clips, id)
			return nil
		}
	}
	return store.ErrNotFound
}

// ExpireClips implements store.Store.
func (s *Store) ExpireClips(ns string, before time.Time) ([]string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	var out []string
	if d := s.ns[ns]; d != nil {
		for id, c := range d.clips {
			if !c.clip.Pinned && c.clip.ReceivedAt.Before(before) {
				out = append(out, id)
				delete(d.clips, id)
			}
		}
	}
	sort.Strings(out)
	return out, nil
}

// CreateFamily implements store.Store.
func (s *Store) CreateFamily(f store.Family) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, ok := s.families[f.ID]; ok {
		return store.ErrExists
	}
	s.families[f.ID] = f
	return nil
}

// GetFamily implements store.Store.
func (s *Store) GetFamily(id string) (store.Family, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	f, ok := s.families[id]
	if !ok {
		return store.Family{}, store.ErrNotFound
	}
	return f, nil
}

// RevokeFamily implements store.Store.
func (s *Store) RevokeFamily(id string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	f, ok := s.families[id]
	if !ok {
		return store.ErrNotFound
	}
	f.Revoked = true
	s.families[id] = f
	return nil
}

// RevokeDeviceFamilies implements store.Store.
func (s *Store) RevokeDeviceFamilies(ns, deviceID, except string) ([]string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	var out []string
	for id, f := range s.families {
		if f.Namespace == ns && f.DeviceID == deviceID && id != except && !f.Revoked {
			f.Revoked = true
			s.families[id] = f
			out = append(out, id)
		}
	}
	sort.Strings(out)
	return out, nil
}

// PutRefreshToken implements store.Store.
func (s *Store) PutRefreshToken(t store.RefreshToken) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.tokens[t.Hash] = t
	return nil
}

// UseRefreshToken implements store.Store.
func (s *Store) UseRefreshToken(hash string) (store.RefreshToken, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	t, ok := s.tokens[hash]
	if !ok {
		return store.RefreshToken{}, store.ErrNotFound
	}
	used := t
	used.Used = true
	s.tokens[hash] = used
	return t, nil
}

// DeleteExpiredTokens implements store.Store.
func (s *Store) DeleteExpiredTokens(now time.Time) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	touched := map[string]bool{}
	for h, t := range s.tokens {
		if t.ExpiresAt.Before(now) {
			delete(s.tokens, h)
			touched[t.FamilyID] = true
		}
	}
	for _, t := range s.tokens {
		delete(touched, t.FamilyID)
	}
	for id := range touched {
		delete(s.families, id)
	}
	return nil
}

// Close implements store.Store.
func (s *Store) Close() error { return nil }
