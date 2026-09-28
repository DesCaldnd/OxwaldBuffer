package e2e

import (
	"crypto/cipher"
	"crypto/sha256"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
)

// ClipKind values (numerically equal to buffer.v1.ClipKind).
const (
	ClipKindText   uint32 = 1
	ClipKindImage  uint32 = 2
	ClipKindOpaque uint32 = 3 // contract v1.2, §14
)

// Text clip MIME types (§8.5). MimeText is the v1 type; HTML and Markdown
// were added in contract v1.2.
const (
	MimeText     = "text/plain; charset=utf-8"
	MimeHTML     = "text/html; charset=utf-8"
	MimeMarkdown = "text/markdown; charset=utf-8"
)

// MimeOpaque is the only MIME type of opaque clips (§14).
const MimeOpaque = "application/octet-stream"

// TextMimes lists the MIME types allowed for text clips.
var TextMimes = []string{MimeText, MimeHTML, MimeMarkdown}

// Sensitive clip TTL range in seconds (§8.2, contract v1.2). 0 = not sensitive.
const (
	MinSensitiveTTLSeconds = 10
	MaxSensitiveTTLSeconds = 86400
)

// LabelSensitive tags the sensitive-clip extension of the canonical header.
const LabelSensitive = "sensitive"

// ImageMimes lists the MIME types allowed for image clips.
var ImageMimes = []string{"image/png", "image/jpeg", "image/webp", "image/gif"}

// DefaultChunkSize is the chunk size clients use (1 MiB); also the server maximum.
const DefaultChunkSize = 1 << 20

// ErrChunkSequence is returned for out-of-order, duplicated, missing or
// extra chunks and for a wrong is_last flag or chunk length.
var ErrChunkSequence = errors.New("e2e: invalid chunk sequence")

// ClipHeader mirrors buffer.v1.ClipHeader (§8.1). CreatedAt is the exact
// google.protobuf.Timestamp {seconds, nanos} pair.
type ClipHeader struct {
	ClipID           string
	Epoch            uint32
	SenderDeviceID   string
	Kind             uint32
	Mime             string
	PlaintextSize    uint64
	ChunkSize        uint32
	ChunkCount       uint32
	NoncePrefix      []byte
	CreatedAtSeconds int64
	CreatedAtNanos   int32
	// SensitiveTTLSeconds (contract v1.2): 0 = normal clip, else the clip is
	// sensitive and self-destructs; appended to the canonical header only
	// when non-zero (§8.2).
	SensitiveTTLSeconds uint32
}

// Chunk mirrors buffer.v1.EncryptedChunk.
type Chunk struct {
	Index      uint32
	IsLast     bool
	Ciphertext []byte
}

// ChunkCount returns max(1, ceil(size / chunkSize)) (§8.3). chunkSize must be > 0.
func ChunkCount(size uint64, chunkSize uint32) uint64 {
	if size == 0 {
		return 1
	}
	n := size / uint64(chunkSize)
	if size%uint64(chunkSize) != 0 {
		n++
	}
	return n
}

// Validate checks the structural rules of §8.3 that the cryptography depends on.
func (h ClipHeader) Validate() error {
	switch {
	case h.ChunkSize == 0:
		return fmt.Errorf("%w: chunk_size must be >= 1", ErrMalformed)
	case len(h.NoncePrefix) != NoncePrefixSize:
		return fmt.Errorf("%w: nonce_prefix must be %d bytes", ErrMalformed, NoncePrefixSize)
	case uint64(h.ChunkCount) != ChunkCount(h.PlaintextSize, h.ChunkSize):
		return fmt.Errorf("%w: chunk_count %d != max(1, ceil(%d/%d))", ErrMalformed, h.ChunkCount, h.PlaintextSize, h.ChunkSize)
	case h.CreatedAtNanos < 0 || h.CreatedAtNanos > 999_999_999:
		return fmt.Errorf("%w: created_at nanos out of range", ErrMalformed)
	}
	return nil
}

// ValidateSensitiveTTL checks the sensitive_ttl_seconds range: 0 or
// MinSensitiveTTLSeconds..MaxSensitiveTTLSeconds (a transport rule).
func ValidateSensitiveTTL(ttl uint32) error {
	if ttl != 0 && (ttl < MinSensitiveTTLSeconds || ttl > MaxSensitiveTTLSeconds) {
		return fmt.Errorf("%w: sensitive_ttl_seconds %d outside %d..%d", ErrMalformed, ttl, MinSensitiveTTLSeconds, MaxSensitiveTTLSeconds)
	}
	return nil
}

// ValidateKindMime checks the kind/mime pairing of §8.5 / §14 (a transport
// rule, not needed for decryption).
func ValidateKindMime(kind uint32, mime string) error {
	switch kind {
	case ClipKindText:
		for _, m := range TextMimes {
			if m == mime {
				return nil
			}
		}
	case ClipKindImage:
		for _, m := range ImageMimes {
			if m == mime {
				return nil
			}
		}
	case ClipKindOpaque:
		if mime == MimeOpaque {
			return nil
		}
	default:
		return fmt.Errorf("%w: unknown clip kind %d", ErrMalformed, kind)
	}
	return fmt.Errorf("%w: mime %q not allowed for kind %d", ErrMalformed, mime, kind)
}

// CanonicalHeader returns the canonical encoding of the header (§8.2):
//
//	lp("buffer/v1/clip") || lp(ns) || u32(epoch) || lp(clip_id) ||
//	lp(sender_device_id) || u32(kind) || lp(mime) || u64(plaintext_size) ||
//	u32(chunk_size) || u32(chunk_count) || lp(nonce_prefix) ||
//	u64(created_at.seconds as two's complement) || u32(created_at.nanos)
//	[ || lp("sensitive") || u32(sensitive_ttl_seconds) ]   (v1.2, only if != 0)
//
// A header without v1.2 extensions encodes byte-identically to contract v1.
func CanonicalHeader(ns string, h ClipHeader) []byte {
	b := appendLPString(nil, LabelClip)
	b = appendLPString(b, ns)
	b = appendU32(b, h.Epoch)
	b = appendLPString(b, h.ClipID)
	b = appendLPString(b, h.SenderDeviceID)
	b = appendU32(b, h.Kind)
	b = appendLPString(b, h.Mime)
	b = appendU64(b, h.PlaintextSize)
	b = appendU32(b, h.ChunkSize)
	b = appendU32(b, h.ChunkCount)
	b = appendLP(b, h.NoncePrefix)
	b = appendU64(b, uint64(h.CreatedAtSeconds))
	b = appendU32(b, uint32(h.CreatedAtNanos))
	if h.SensitiveTTLSeconds != 0 {
		b = appendLPString(b, LabelSensitive)
		b = appendU32(b, h.SensitiveTTLSeconds)
	}
	return b
}

// AADBase = SHA-256(CanonicalHeader(ns, h)) (§8.2).
func AADBase(ns string, h ClipHeader) []byte {
	s := sha256.Sum256(CanonicalHeader(ns, h))
	return s[:]
}

// ChunkNonce = nonce_prefix || u32(i) (§8.4).
func ChunkNonce(prefix []byte, i uint32) []byte {
	n := make([]byte, 0, NonceSize)
	n = append(n, prefix...)
	return binary.BigEndian.AppendUint32(n, i)
}

// ChunkAAD = aad_base || u32(i) || u8(is_last) (§8.4).
func ChunkAAD(aadBase []byte, i uint32, isLast bool) []byte {
	a := make([]byte, 0, len(aadBase)+5)
	a = append(a, aadBase...)
	a = binary.BigEndian.AppendUint32(a, i)
	if isLast {
		return append(a, 1)
	}
	return append(a, 0)
}

// ChunkPlainLen returns the plaintext length of chunk i (§8.3).
func (h ClipHeader) ChunkPlainLen(i uint32) int {
	if i+1 < h.ChunkCount {
		return int(h.ChunkSize)
	}
	return int(h.PlaintextSize - uint64(h.ChunkCount-1)*uint64(h.ChunkSize))
}

// NewClipHeader fills in PlaintextSize and ChunkCount for a plaintext of the
// given size and draws a random nonce prefix from rand.
func NewClipHeader(rand io.Reader, clipID string, epoch uint32, senderID string, kind uint32, mime string,
	size uint64, chunkSize uint32, createdAtSeconds int64, createdAtNanos int32) (ClipHeader, error) {
	if chunkSize == 0 {
		return ClipHeader{}, fmt.Errorf("%w: chunk_size must be >= 1", ErrMalformed)
	}
	cc := ChunkCount(size, chunkSize)
	if cc > 0xFFFFFFFF {
		return ClipHeader{}, fmt.Errorf("%w: too many chunks", ErrMalformed)
	}
	prefix := make([]byte, NoncePrefixSize)
	if _, err := io.ReadFull(rand, prefix); err != nil {
		return ClipHeader{}, err
	}
	return ClipHeader{
		ClipID: clipID, Epoch: epoch, SenderDeviceID: senderID, Kind: kind, Mime: mime,
		PlaintextSize: size, ChunkSize: chunkSize, ChunkCount: uint32(cc), NoncePrefix: prefix,
		CreatedAtSeconds: createdAtSeconds, CreatedAtNanos: createdAtNanos,
	}, nil
}

type clipStream struct {
	aead    cipher.AEAD
	h       ClipHeader
	aadBase []byte
	next    uint32
	failed  bool
}

func newClipStream(key []byte, ns string, h ClipHeader) (clipStream, error) {
	if err := h.Validate(); err != nil {
		return clipStream{}, err
	}
	aead, err := newGCM(key)
	if err != nil {
		return clipStream{}, err
	}
	return clipStream{aead: aead, h: h, aadBase: AADBase(ns, h)}, nil
}

func (s *clipStream) done() bool { return s.next == s.h.ChunkCount }

// ClipEncryptor encrypts a clip chunk by chunk (§8.4).
type ClipEncryptor struct{ s clipStream }

// NewClipEncryptor validates the header and prepares encryption with K_ns.
func NewClipEncryptor(key []byte, ns string, h ClipHeader) (*ClipEncryptor, error) {
	s, err := newClipStream(key, ns, h)
	if err != nil {
		return nil, err
	}
	return &ClipEncryptor{s: s}, nil
}

// Seal encrypts the next chunk; plain must have exactly ChunkPlainLen(i) bytes.
func (e *ClipEncryptor) Seal(plain []byte) (Chunk, error) {
	s := &e.s
	if s.done() {
		return Chunk{}, fmt.Errorf("%w: all %d chunks already sealed", ErrChunkSequence, s.h.ChunkCount)
	}
	i := s.next
	if len(plain) != s.h.ChunkPlainLen(i) {
		return Chunk{}, fmt.Errorf("%w: chunk %d must have %d plaintext bytes, got %d", ErrChunkSequence, i, s.h.ChunkPlainLen(i), len(plain))
	}
	last := i == s.h.ChunkCount-1
	ct := s.aead.Seal(nil, ChunkNonce(s.h.NoncePrefix, i), plain, ChunkAAD(s.aadBase, i, last))
	s.next++
	return Chunk{Index: i, IsLast: last, Ciphertext: ct}, nil
}

// Done reports whether all chunks were sealed.
func (e *ClipEncryptor) Done() bool { return e.s.done() }

// ClipDecryptor decrypts and authenticates a clip chunk by chunk (§8.6).
// After any error it refuses further input.
type ClipDecryptor struct{ s clipStream }

// NewClipDecryptor validates the header and prepares decryption with K_ns.
func NewClipDecryptor(key []byte, ns string, h ClipHeader) (*ClipDecryptor, error) {
	s, err := newClipStream(key, ns, h)
	if err != nil {
		return nil, err
	}
	return &ClipDecryptor{s: s}, nil
}

// Open authenticates and decrypts the next chunk. Chunks must arrive in
// index order; the transport is_last flag must match the position.
func (d *ClipDecryptor) Open(c Chunk) ([]byte, error) {
	s := &d.s
	if s.failed {
		return nil, fmt.Errorf("%w: decryptor already failed", ErrChunkSequence)
	}
	pt, err := d.open(c)
	if err != nil {
		s.failed = true
		return nil, err
	}
	return pt, nil
}

func (d *ClipDecryptor) open(c Chunk) ([]byte, error) {
	s := &d.s
	if s.done() {
		return nil, fmt.Errorf("%w: unexpected chunk after the last one", ErrChunkSequence)
	}
	i := s.next
	if c.Index != i {
		return nil, fmt.Errorf("%w: expected chunk %d, got %d", ErrChunkSequence, i, c.Index)
	}
	last := i == s.h.ChunkCount-1
	if c.IsLast != last {
		return nil, fmt.Errorf("%w: chunk %d is_last=%v, expected %v", ErrChunkSequence, i, c.IsLast, last)
	}
	if len(c.Ciphertext) != s.h.ChunkPlainLen(i)+TagSize {
		return nil, fmt.Errorf("%w: chunk %d ciphertext length %d, expected %d", ErrChunkSequence, i, len(c.Ciphertext), s.h.ChunkPlainLen(i)+TagSize)
	}
	pt, err := s.aead.Open(nil, ChunkNonce(s.h.NoncePrefix, i), c.Ciphertext, ChunkAAD(s.aadBase, i, last))
	if err != nil {
		return nil, ErrAuth
	}
	s.next++
	return pt, nil
}

// Finish returns an error unless every chunk was successfully opened
// (detects truncation). Plaintext must not be used before Finish succeeds.
func (d *ClipDecryptor) Finish() error {
	if d.s.failed || !d.s.done() {
		return fmt.Errorf("%w: stream truncated after %d of %d chunks", ErrChunkSequence, d.s.next, d.s.h.ChunkCount)
	}
	return nil
}

// EncryptClip encrypts a whole plaintext. h.PlaintextSize must equal len(plaintext).
func EncryptClip(key []byte, ns string, h ClipHeader, plaintext []byte) ([]Chunk, error) {
	if uint64(len(plaintext)) != h.PlaintextSize {
		return nil, fmt.Errorf("%w: plaintext_size %d != len(plaintext) %d", ErrMalformed, h.PlaintextSize, len(plaintext))
	}
	enc, err := NewClipEncryptor(key, ns, h)
	if err != nil {
		return nil, err
	}
	chunks := make([]Chunk, 0, h.ChunkCount)
	off := 0
	for !enc.Done() {
		n := h.ChunkPlainLen(uint32(len(chunks)))
		c, err := enc.Seal(plaintext[off : off+n])
		if err != nil {
			return nil, err
		}
		off += n
		chunks = append(chunks, c)
	}
	return chunks, nil
}

// DecryptClip decrypts a complete chunk list.
func DecryptClip(key []byte, ns string, h ClipHeader, chunks []Chunk) ([]byte, error) {
	dec, err := NewClipDecryptor(key, ns, h)
	if err != nil {
		return nil, err
	}
	out := make([]byte, 0, h.PlaintextSize)
	for _, c := range chunks {
		pt, err := dec.Open(c)
		if err != nil {
			return nil, err
		}
		out = append(out, pt...)
	}
	if err := dec.Finish(); err != nil {
		return nil, err
	}
	return out, nil
}
