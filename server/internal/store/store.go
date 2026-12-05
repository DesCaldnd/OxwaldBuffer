// Package store defines the persistence interface of the server. The shared
// tests in store/storetest verify the memory, bbolt and PostgreSQL stores.
//
// The store knows nothing about authorization or events; the service layer
// serializes mutations per namespace and decides what is allowed. Every
// method is safe for concurrent use and returns copies.
package store

import (
	"errors"
	"fmt"
	"time"
)

// Errors returned by Store implementations.
var (
	ErrNotFound     = errors.New("store: not found")
	ErrExists       = errors.New("store: already exists")
	ErrEpochExists  = errors.New("store: epoch already exists")
	ErrEpochNotNext = errors.New("store: epoch is not current+1")
)

// EpochError is returned by CreateEpoch when the CAS fails. It wraps
// ErrEpochExists or ErrEpochNotNext.
type EpochError struct {
	Current uint32
	Err     error
}

func (e *EpochError) Error() string { return fmt.Sprintf("%v (current epoch %d)", e.Err, e.Current) }
func (e *EpochError) Unwrap() error { return e.Err }

// NamespaceState is the per-namespace key state.
type NamespaceState struct {
	Name             string
	CurrentEpoch     uint32
	RotationRequired bool
	// Pwv is the password version last applied to this namespace; a
	// different pwv in the config means the password changed.
	Pwv string
	// MinLiveEpoch is the last published min_live_epoch (contract v1.2
	// §13.6); it never decreases.
	MinLiveEpoch uint32 `json:",omitempty"`
}

// Device is a registered device.
type Device struct {
	Namespace     string
	ID            string
	UserID        string `json:",omitempty"`
	DisplayName   string
	Platform      int32
	PublicKey     []byte
	Proof         []byte
	ProofPwv      string // pwv at the time the proof was registered
	ClientVersion string
	RegisteredAt  time.Time
	LastSeenAt    time.Time
	KeyEpoch      uint32
	Revoked       bool
	RevokedAt     time.Time
	// DirectoryRevoked distinguishes loss of Pass membership from an explicit Buffer revocation.
	DirectoryRevoked bool `json:",omitempty"`
	// Ed25519 signing key and its proof as registered by the device
	// (contract v1.2 §13.3; not verifiable by the server). Empty = none.
	SigningPublicKey []byte `json:",omitempty"`
	SigningKeyProof  []byte `json:",omitempty"`
}

// Epoch is key epoch metadata.
type Epoch struct {
	Namespace string
	Epoch     uint32
	CreatedAt time.Time
	CreatedBy string
	Reason    int32
}

// Envelope is K_ns wrapped for one recipient. There is at most one per
// (namespace, epoch, sender, recipient).
type Envelope struct {
	Namespace       string
	Epoch           uint32
	Sender          string
	Recipient       string
	HKDFSalt        []byte
	Nonce           []byte
	Ciphertext      []byte
	SenderPublicKey []byte
	SenderProof     []byte
	CreatedAt       time.Time
}

// ClipMeta is everything about a clip except its ciphertext.
type ClipMeta struct {
	Namespace        string
	ID               string
	Epoch            uint32
	SenderID         string
	Kind             int32
	Mime             string
	PlaintextSize    uint64
	ChunkSize        uint32
	ChunkCount       uint32
	NoncePrefix      []byte
	CreatedAtSeconds int64
	CreatedAtNanos   int32
	ReceivedAt       time.Time
	CiphertextSize   uint64
	// Contract v1.2. SensitiveTTLSeconds is part of the header (0 = normal
	// clip); the rest is server-managed.
	SensitiveTTLSeconds uint32    `json:",omitempty"`
	Pinned              bool      `json:",omitempty"`
	PinnedAt            time.Time `json:",omitzero"`
	PinnedBy            string    `json:",omitempty"`
	// Signature is the ContentSignature trailer as pushed (64 bytes) or nil.
	Signature []byte `json:",omitempty"`
}

// SensitiveExpiry returns when a sensitive clip must be deleted (zero time
// for a normal clip).
func (m ClipMeta) SensitiveExpiry() time.Time {
	if m.SensitiveTTLSeconds == 0 {
		return time.Time{}
	}
	return m.ReceivedAt.Add(time.Duration(m.SensitiveTTLSeconds) * time.Second)
}

// Clip is a stored clip with its encrypted chunks (index order).
type Clip struct {
	ClipMeta
	Chunks [][]byte
}

// FileMeta is a file of the files feed (CONTRACT.md §11). The ciphertext
// lives in the blob store; this is the header as uploaded (bit-exact) plus
// server-side times.
type FileMeta struct {
	Namespace        string
	ID               string
	Epoch            uint32
	SenderID         string
	PlaintextSize    uint64
	ChunkSize        uint32
	ChunkCount       uint32
	NoncePrefix      []byte
	CreatedAtSeconds int64
	CreatedAtNanos   int32
	MetaNonce        []byte
	EncryptedMeta    []byte
	ReceivedAt       time.Time
	CiphertextSize   uint64
	// Tier is the blob store tier holding the ciphertext (server-internal;
	// empty for files stored before tiers existed).
	Tier string `json:",omitempty"`
	// Signature is the optional 64-byte ContentSignature trailer (contract
	// v1.2, CONTRACT.md §13.3), stored verbatim.
	Signature []byte `json:",omitempty"`
}

// MinFileCost is the least quota a file is charged, so that empty or tiny
// files are not free.
const MinFileCost = 4096

// FileCost is the quota charge of a file: its ciphertext size (plaintext +
// one 16-byte tag per chunk), at least MinFileCost.
func FileCost(plaintextSize uint64, chunkCount uint32) uint64 {
	return max(plaintextSize+uint64(chunkCount)*16, MinFileCost)
}

// FilePos is a position in the files feed order: ReceivedAt descending, then
// ID descending. The zero value is "before the newest file".
type FilePos struct {
	ReceivedAt time.Time
	ID         string
}

// Pos returns the feed position of f.
func (f FileMeta) Pos() FilePos { return FilePos{ReceivedAt: f.ReceivedAt, ID: f.ID} }

// IsZero reports whether p is the start of the feed.
func (p FilePos) IsZero() bool { return p.ReceivedAt.IsZero() && p.ID == "" }

// Newer reports whether p comes before q in the feed (newest first).
func (p FilePos) Newer(q FilePos) bool {
	if !p.ReceivedAt.Equal(q.ReceivedAt) {
		return p.ReceivedAt.After(q.ReceivedAt)
	}
	return p.ID > q.ID
}

// Family is a refresh token family (one per login).
type Family struct {
	ID        string
	Namespace string
	DeviceID  string
	CreatedAt time.Time
	Revoked   bool
}

// RefreshToken is a stored refresh token; the token itself is never
// stored, only its SHA-256 (hex).
type RefreshToken struct {
	Hash      string
	FamilyID  string
	Namespace string
	DeviceID  string
	Pwv       string
	CreatedAt time.Time
	ExpiresAt time.Time
	Used      bool
}

// Store is the persistence interface.
type Store interface {
	// GetNamespace returns the state (zero value with Name set if unknown).
	GetNamespace(ns string) (NamespaceState, error)
	PutNamespace(st NamespaceState) error
	// ListNamespaces returns every namespace that has any stored data.
	ListNamespaces() ([]string, error)
	// DeleteNamespace removes all data of a namespace (state, devices,
	// epochs, envelopes, clips, file metadata, refresh families and
	// tokens).
	DeleteNamespace(ns string) error

	GetDevice(ns, id string) (Device, error)
	// ListDevices returns all devices (including revoked) ordered by
	// RegisteredAt, then ID.
	ListDevices(ns string) ([]Device, error)
	PutDevice(d Device) error

	// CreateEpoch atomically checks e.Epoch == current+1 (else *EpochError),
	// stores the epoch and envs, makes it current, clears
	// RotationRequired, sets the creator's KeyEpoch to e.Epoch and raises
	// each recipient's KeyEpoch.
	CreateEpoch(e Epoch, envs []Envelope) error
	GetEpoch(ns string, epoch uint32) (Epoch, error)
	// ListEpochs returns every epoch of the namespace, ascending.
	ListEpochs(ns string) ([]Epoch, error)

	// PutEnvelopes stores (replaces) envelopes and raises the recipients'
	// KeyEpoch to at least the envelope epoch.
	PutEnvelopes(ns string, envs []Envelope) error
	// ListEnvelopes returns the recipient's envelopes with epoch >=
	// minEpoch, ordered by epoch desc then CreatedAt desc.
	ListEnvelopes(ns, recipient string, minEpoch uint32) ([]Envelope, error)
	// DeleteEnvelopes removes all envelopes addressed to recipient.
	DeleteEnvelopes(ns, recipient string) error
	// DeleteEnvelopesBelow removes all envelopes with epoch < epoch and
	// returns how many it removed.
	DeleteEnvelopesBelow(ns string, epoch uint32) (int, error)

	// PutClip stores a clip (ErrExists for a duplicate id) and evicts the
	// oldest unpinned clips beyond historySize unpinned ones (pinned clips
	// never count), returning their ids. historySize <= 0 disables eviction.
	PutClip(c Clip, historySize int) (evicted []string, err error)
	// EvictClips applies the PutClip eviction rule without adding a clip.
	EvictClips(ns string, historySize int) (evicted []string, err error)
	// SetClipPinned sets the pin state of a clip (pinned: PinnedAt = at,
	// PinnedBy = by; unpinned: both cleared) and returns the updated
	// metadata. ErrNotFound for an unknown clip.
	SetClipPinned(ns, id string, pinned bool, at time.Time, by string) (ClipMeta, error)
	GetClip(ns, id string) (Clip, error)
	// GetClipMeta returns the metadata of a clip without its chunks.
	GetClipMeta(ns, id string) (ClipMeta, error)
	// HasClip reports whether a clip exists (without loading its chunks).
	HasClip(ns, id string) (bool, error)
	// LatestClip returns the clip with the newest ReceivedAt.
	LatestClip(ns string) (Clip, error)
	// ListClips returns metadata newest first; limit <= 0 means all.
	ListClips(ns string, limit int) ([]ClipMeta, error)
	DeleteClip(ns, id string) error
	// ExpireClips deletes unpinned clips received before t and returns
	// their ids.
	ExpireClips(ns string, before time.Time) ([]string, error)
	// ExpireSensitiveClips deletes sensitive clips (pinned or not) whose
	// SensitiveExpiry is at or before now and returns their ids.
	ExpireSensitiveClips(ns string, now time.Time) ([]string, error)

	// PutFile stores file metadata (ErrExists for a duplicate id).
	PutFile(f FileMeta) error
	GetFile(ns, id string) (FileMeta, error)
	// ListFiles returns files newest first (ReceivedAt desc, then ID desc)
	// that come strictly after `after` in that order (zero = from the
	// newest) and were received after `cutoff` (older files are expired);
	// limit <= 0 means all.
	ListFiles(ns string, after FilePos, cutoff time.Time, limit int) ([]FileMeta, error)
	// DeleteFile removes a file and returns its metadata.
	DeleteFile(ns, id string) (FileMeta, error)
	// ExpireFiles deletes the files received at or before cutoff and
	// returns them.
	ExpireFiles(ns string, cutoff time.Time) ([]FileMeta, error)
	// FilesUsage returns the number of files received after cutoff and the
	// sum of their quota cost (FileCost).
	FilesUsage(ns string, cutoff time.Time) (count int, bytes uint64, err error)

	CreateFamily(f Family) error
	GetFamily(id string) (Family, error)
	RevokeFamily(id string) error
	// RevokeDeviceFamilies revokes every non-revoked family of the device
	// except `except` and returns the ids it revoked.
	RevokeDeviceFamilies(ns, deviceID, except string) ([]string, error)
	PutRefreshToken(t RefreshToken) error
	// UseRefreshToken atomically marks the token used and returns it as it
	// was before (Used reports a previous use).
	UseRefreshToken(hash string) (RefreshToken, error)
	// DeleteExpiredTokens removes refresh tokens that expired before now and
	// families left without tokens.
	DeleteExpiredTokens(now time.Time) error

	Close() error
}
