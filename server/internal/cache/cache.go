// Package cache is the optional hot cache of recent ciphertext (config
// cache.redis, README §6.6): the encrypted chunks of recent clips and of small
// files, so that Fetch and Download of fresh items need no bbolt/disk read.
//
// Only ciphertext is cached — it is end-to-end encrypted by the clients and
// the server cannot read it. Metadata (visibility, expiry, signatures,
// headers) always comes from the authoritative store; the service reads it
// first, so a deleted or expired item is never served even if an
// invalidation was lost. Every entry is additionally bound to the item's
// received_at (unique and monotonic per namespace), so an entry of a deleted
// item is never served for a new item with the same id.
//
// The cache is fail-open: errors and timeouts are logged/counted and turn
// into misses; writes and invalidations run asynchronously in submission
// order and never delay an RPC. A circuit breaker stops talking to an
// unreachable Redis for a while.
package cache

import (
	"context"
	"crypto/sha256"
	"encoding/binary"
	"encoding/hex"
	"errors"
	"sync"
	"time"
)

// Kinds (label "kind" of buffer_cache_*).
const (
	KindClip = "clip"
	KindFile = "file"
)

// Results (label "result" of buffer_cache_requests_total).
const (
	ResultHit   = "hit"
	ResultMiss  = "miss"
	ResultError = "error"
)

// Cache is the interface used by the service layer (implemented by Redis).
// Every method is fail-open and safe for concurrent use.
type Cache interface {
	// Get returns the cached chunks of an item if present and bound to
	// receivedAt.
	Get(ctx context.Context, kind, ns, id string, receivedAt time.Time) ([][]byte, bool)
	// Put stores an item for ttl (asynchronously; ttl <= 0: nothing).
	Put(kind, ns, id string, e Entry, ttl time.Duration)
	// Delete removes items (asynchronously).
	Delete(kind, ns string, ids ...string)
	// DeleteNamespace removes every item of ns (asynchronously).
	DeleteNamespace(ns string)
}

var _ Cache = (*Redis)(nil)

// InstancePrefix is the key prefix of a server instance:
// "buffer:<16 hex>:" derived from the server secret of its data directory
// (one-way; the secret itself never leaves the server). A reset data
// directory gets a new secret and thus never reads entries of its
// predecessor.
func InstancePrefix(serverSecret []byte) string {
	h := sha256.Sum256(append([]byte("buffer cache key prefix v1\x00"), serverSecret...))
	return "buffer:" + hex.EncodeToString(h[:8]) + ":"
}

// Observer receives cache metrics (implemented by *metrics.Metrics).
type Observer interface {
	// CacheRequest counts a lookup (hit, miss or error) or a failed write
	// or invalidation (error).
	CacheRequest(kind, result string)
	// CacheBytes counts ciphertext bytes served from the cache.
	CacheBytes(kind string, n int)
}

type nopObserver struct{}

func (nopObserver) CacheRequest(string, string) {}
func (nopObserver) CacheBytes(string, int)      {}

// Entry is a cached item: its received_at (the binding to the stored item)
// and its ciphertext chunks in index order.
type Entry struct {
	ReceivedAt time.Time
	Chunks     [][]byte
}

// Size is the total ciphertext size.
func (e Entry) Size() int {
	n := 0
	for _, c := range e.Chunks {
		n += len(c)
	}
	return n
}

// entryVersion is the first byte of an encoded entry.
const entryVersion = 1

var errBadEntry = errors.New("cache: malformed entry")

// encode: version, u64 received_at (unix ns), u32 chunk count, u32 length
// of each chunk, then the chunks.
func encode(e Entry) []byte {
	b := make([]byte, 0, 1+8+4+4*len(e.Chunks)+e.Size())
	b = append(b, entryVersion)
	b = binary.BigEndian.AppendUint64(b, uint64(e.ReceivedAt.UnixNano()))
	b = binary.BigEndian.AppendUint32(b, uint32(len(e.Chunks)))
	for _, c := range e.Chunks {
		b = binary.BigEndian.AppendUint32(b, uint32(len(c)))
	}
	for _, c := range e.Chunks {
		b = append(b, c...)
	}
	return b
}

// decode parses an encoded entry; the chunks alias b.
func decode(b []byte) (Entry, error) {
	if len(b) < 13 || b[0] != entryVersion {
		return Entry{}, errBadEntry
	}
	at := time.Unix(0, int64(binary.BigEndian.Uint64(b[1:9])))
	n := int(binary.BigEndian.Uint32(b[9:13]))
	b = b[13:]
	if n > len(b)/4 {
		return Entry{}, errBadEntry
	}
	lens, data := b[:4*n], b[4*n:]
	chunks := make([][]byte, n)
	for i := range chunks {
		l := int(binary.BigEndian.Uint32(lens[4*i:]))
		if l > len(data) {
			return Entry{}, errBadEntry
		}
		chunks[i], data = data[:l:l], data[l:]
	}
	if len(data) != 0 {
		return Entry{}, errBadEntry
	}
	return Entry{ReceivedAt: at, Chunks: chunks}, nil
}

// breaker is a consecutive-failure circuit breaker: after `threshold`
// failures in a row it rejects calls for `cooldown`; then calls are let
// through again and the next failure re-opens it at once, a success closes
// it.
type breaker struct {
	threshold int
	cooldown  time.Duration
	now       func() time.Time

	mu        sync.Mutex
	fails     int
	openUntil time.Time
}

// allow reports whether a call may be made now.
func (b *breaker) allow() bool {
	b.mu.Lock()
	defer b.mu.Unlock()
	return !b.now().Before(b.openUntil)
}

// done records the outcome of a call. opened: the breaker opened for the
// first time since the last success; recovered: the first success after it
// had opened.
func (b *breaker) done(err error) (opened, recovered bool) {
	b.mu.Lock()
	defer b.mu.Unlock()
	if err == nil {
		recovered = b.fails >= b.threshold
		b.fails = 0
		return false, recovered
	}
	b.fails++
	if b.fails >= b.threshold {
		b.openUntil = b.now().Add(b.cooldown)
	}
	return b.fails == b.threshold, false
}
