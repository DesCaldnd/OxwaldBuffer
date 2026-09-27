package e2e

import (
	"crypto/cipher"
	"crypto/sha256"
	"errors"
	"fmt"
	"io"
	"unicode/utf8"
)

// LabelFile is the domain-separation label of the canonical file header (§13.2).
const LabelFile = "buffer/v1/file"

// LabelFileMeta is appended (length-prefixed) to aad_base to form the AAD of
// the encrypted file meta (§13.3).
const LabelFileMeta = "meta"

// File meta limits (§13.3).
const (
	MaxFileNameBytes      = 1024 // name in the encrypted meta (sender side)
	MaxFileMimeBytes      = 255
	MinEncryptedMetaBytes = 4 + 1 + 4 + 8 + TagSize // 33: 1-byte name, empty mime
	MaxEncryptedMetaBytes = 4096
)

// FileHeader mirrors buffer.v1.FileHeader (§13.1). MetaNonce and
// EncryptedMeta are not part of the canonical header.
type FileHeader struct {
	FileID           string
	Epoch            uint32
	SenderDeviceID   string
	PlaintextSize    uint64
	ChunkSize        uint32
	ChunkCount       uint32
	NoncePrefix      []byte
	CreatedAtSeconds int64
	CreatedAtNanos   int32
	MetaNonce        []byte
	EncryptedMeta    []byte
}

// FileMeta is the plaintext of FileHeader.EncryptedMeta (§13.3).
type FileMeta struct {
	Name    string // original base name as chosen by the sender (UTF-8)
	Mime    string // MIME type; "application/octet-stream" if unknown
	MtimeMs uint64 // file modification time, Unix milliseconds; 0 = unknown
}

// Validate checks the structural rules of §13.1 that the cryptography depends on.
func (h FileHeader) Validate() error {
	return h.geom().validate(h.CreatedAtNanos)
}

// ChunkPlainLen returns the plaintext length of chunk i.
func (h FileHeader) ChunkPlainLen(i uint32) int { return h.geom().plainLen(i) }

func (h FileHeader) geom() streamGeom {
	return streamGeom{size: h.PlaintextSize, chunkSize: h.ChunkSize, count: h.ChunkCount, prefix: h.NoncePrefix}
}

// CanonicalFileHeader returns the canonical encoding of the file header (§13.2):
//
//	lp("buffer/v1/file") || lp(ns) || u32(epoch) || lp(file_id) ||
//	lp(sender_device_id) || u64(plaintext_size) || u32(chunk_size) ||
//	u32(chunk_count) || lp(nonce_prefix) || u64(created_at.seconds) ||
//	u32(created_at.nanos)
func CanonicalFileHeader(ns string, h FileHeader) []byte {
	b := appendLPString(nil, LabelFile)
	b = appendLPString(b, ns)
	b = appendU32(b, h.Epoch)
	b = appendLPString(b, h.FileID)
	b = appendLPString(b, h.SenderDeviceID)
	b = appendU64(b, h.PlaintextSize)
	b = appendU32(b, h.ChunkSize)
	b = appendU32(b, h.ChunkCount)
	b = appendLP(b, h.NoncePrefix)
	b = appendU64(b, uint64(h.CreatedAtSeconds))
	return appendU32(b, uint32(h.CreatedAtNanos))
}

// FileAADBase = SHA-256(CanonicalFileHeader(ns, h)) (§13.2).
func FileAADBase(ns string, h FileHeader) []byte {
	s := sha256.Sum256(CanonicalFileHeader(ns, h))
	return s[:]
}

// FileMetaAAD = aad_base || lp("meta") (§13.3).
func FileMetaAAD(aadBase []byte) []byte {
	return appendLPString(append([]byte(nil), aadBase...), LabelFileMeta)
}

// NewFileHeader fills in PlaintextSize and ChunkCount for a plaintext of the
// given size and draws a random nonce prefix from rand. Meta fields are left
// empty (see SealFileMeta).
func NewFileHeader(rand io.Reader, fileID string, epoch uint32, senderID string,
	size uint64, chunkSize uint32, createdAtSeconds int64, createdAtNanos int32) (FileHeader, error) {
	if chunkSize == 0 {
		return FileHeader{}, fmt.Errorf("%w: chunk_size must be >= 1", ErrMalformed)
	}
	cc := ChunkCount(size, chunkSize)
	if cc > 0xFFFFFFFF {
		return FileHeader{}, fmt.Errorf("%w: too many chunks", ErrMalformed)
	}
	prefix := make([]byte, NoncePrefixSize)
	if _, err := io.ReadFull(rand, prefix); err != nil {
		return FileHeader{}, err
	}
	return FileHeader{
		FileID: fileID, Epoch: epoch, SenderDeviceID: senderID, PlaintextSize: size,
		ChunkSize: chunkSize, ChunkCount: uint32(cc), NoncePrefix: prefix,
		CreatedAtSeconds: createdAtSeconds, CreatedAtNanos: createdAtNanos,
	}, nil
}

// ---- meta ------------------------------------------------------------------

// EncodeFileMeta returns lp(name) || lp(mime) || u64(mtime_ms) (§13.3) after
// checking the sender-side rules.
func EncodeFileMeta(m FileMeta) ([]byte, error) {
	if err := m.validate(); err != nil {
		return nil, err
	}
	b := appendLPString(nil, m.Name)
	b = appendLPString(b, m.Mime)
	return appendU64(b, m.MtimeMs), nil
}

func (m FileMeta) validate() error {
	switch {
	case len(m.Name) == 0 || len(m.Name) > MaxFileNameBytes:
		return fmt.Errorf("%w: meta name must be 1..%d bytes", ErrMalformed, MaxFileNameBytes)
	case !utf8.ValidString(m.Name):
		return fmt.Errorf("%w: meta name is not valid UTF-8", ErrMalformed)
	case len(m.Mime) > MaxFileMimeBytes:
		return fmt.Errorf("%w: meta mime longer than %d bytes", ErrMalformed, MaxFileMimeBytes)
	}
	for i := 0; i < len(m.Mime); i++ {
		if c := m.Mime[i]; c < 0x20 || c > 0x7e {
			return fmt.Errorf("%w: meta mime must be printable ASCII", ErrMalformed)
		}
	}
	return nil
}

// DecodeFileMeta parses the meta plaintext strictly: exact lengths, no
// trailing bytes, and the rules of EncodeFileMeta.
func DecodeFileMeta(b []byte) (FileMeta, error) {
	name, rest, ok := readLP(b)
	if !ok {
		return FileMeta{}, fmt.Errorf("%w: meta name truncated", ErrMalformed)
	}
	mime, rest, ok := readLP(rest)
	if !ok {
		return FileMeta{}, fmt.Errorf("%w: meta mime truncated", ErrMalformed)
	}
	if len(rest) != 8 {
		return FileMeta{}, fmt.Errorf("%w: meta must end with exactly 8 mtime bytes, got %d", ErrMalformed, len(rest))
	}
	m := FileMeta{Name: string(name), Mime: string(mime), MtimeMs: beU64(rest)}
	if err := m.validate(); err != nil {
		return FileMeta{}, err
	}
	return m, nil
}

func readLP(b []byte) (val, rest []byte, ok bool) {
	if len(b) < 4 {
		return nil, nil, false
	}
	n := uint64(b[0])<<24 | uint64(b[1])<<16 | uint64(b[2])<<8 | uint64(b[3])
	if uint64(len(b)-4) < n {
		return nil, nil, false
	}
	return b[4 : 4+n], b[4+n:], true
}

func beU64(b []byte) uint64 {
	var v uint64
	for _, c := range b[:8] {
		v = v<<8 | uint64(c)
	}
	return v
}

// SealFileMeta encrypts m with the given 12-byte nonce and returns
// encrypted_meta (§13.3). The header's meta fields are ignored.
func SealFileMeta(key []byte, ns string, h FileHeader, nonce []byte, m FileMeta) ([]byte, error) {
	if len(nonce) != NonceSize {
		return nil, fmt.Errorf("%w: meta_nonce must be %d bytes", ErrMalformed, NonceSize)
	}
	pt, err := EncodeFileMeta(m)
	if err != nil {
		return nil, err
	}
	aead, err := newGCM(key)
	if err != nil {
		return nil, err
	}
	return aead.Seal(nil, nonce, pt, FileMetaAAD(FileAADBase(ns, h))), nil
}

// EncryptFileMeta draws a random meta_nonce from rand, encrypts m and stores
// both in h.MetaNonce / h.EncryptedMeta.
func EncryptFileMeta(rand io.Reader, key []byte, ns string, h *FileHeader, m FileMeta) error {
	nonce := make([]byte, NonceSize)
	if _, err := io.ReadFull(rand, nonce); err != nil {
		return err
	}
	ct, err := SealFileMeta(key, ns, *h, nonce, m)
	if err != nil {
		return err
	}
	h.MetaNonce, h.EncryptedMeta = nonce, ct
	return nil
}

// DecryptFileMeta authenticates and decodes h.EncryptedMeta (§13.3).
func DecryptFileMeta(key []byte, ns string, h FileHeader) (FileMeta, error) {
	if len(h.MetaNonce) != NonceSize {
		return FileMeta{}, fmt.Errorf("%w: meta_nonce must be %d bytes", ErrMalformed, NonceSize)
	}
	if len(h.EncryptedMeta) < MinEncryptedMetaBytes || len(h.EncryptedMeta) > MaxEncryptedMetaBytes {
		return FileMeta{}, fmt.Errorf("%w: encrypted_meta length %d", ErrMalformed, len(h.EncryptedMeta))
	}
	aead, err := newGCM(key)
	if err != nil {
		return FileMeta{}, err
	}
	pt, err := aead.Open(nil, h.MetaNonce, h.EncryptedMeta, FileMetaAAD(FileAADBase(ns, h)))
	if err != nil {
		return FileMeta{}, ErrAuth
	}
	return DecodeFileMeta(pt)
}

// ---- content ---------------------------------------------------------------

// ErrTruncated is returned by DecryptFile when the chunk source ends before
// the last chunk (resume from the returned next chunk index).
var ErrTruncated = errors.New("e2e: file stream truncated")

// EncryptFile reads exactly h.PlaintextSize bytes from r, encrypts them chunk
// by chunk (§13.4) and passes every chunk to emit in order.
func EncryptFile(key []byte, ns string, h FileHeader, r io.Reader, emit func(Chunk) error) error {
	s, err := newChunkStream(key, h.geom(), h.CreatedAtNanos, FileAADBase(ns, h), 0)
	if err != nil {
		return err
	}
	buf := make([]byte, h.ChunkSize)
	for !s.done() {
		n := s.g.plainLen(s.next)
		if _, err := io.ReadFull(r, buf[:n]); err != nil {
			return fmt.Errorf("%w: reading chunk %d: %v", ErrMalformed, s.next, err)
		}
		c, err := s.seal(buf[:n])
		if err != nil {
			return err
		}
		if err := emit(c); err != nil {
			return err
		}
	}
	return nil
}

// DecryptFile decrypts a file (or its tail when resuming) chunk by chunk:
// chunks fromChunk, fromChunk+1, ..., chunk_count-1 are read from next (which
// returns io.EOF when the transport ends), each is authenticated and only
// then its plaintext is written to w. It returns the index of the next chunk
// still needed (== chunk_count on success). If next ends early the error is
// ErrTruncated and the caller may resume from the returned index; any other
// error (tag or sequence failure) means the partial output MUST be discarded
// from the returned index on (§13.5). Success (nil error) is only reported
// after the last chunk verified.
func DecryptFile(key []byte, ns string, h FileHeader, fromChunk uint32, next func() (Chunk, error), w io.Writer) (uint32, error) {
	if err := h.Validate(); err != nil {
		return 0, err
	}
	if fromChunk >= h.ChunkCount {
		return 0, fmt.Errorf("%w: from_chunk %d >= chunk_count %d", ErrMalformed, fromChunk, h.ChunkCount)
	}
	s, err := newChunkStream(key, h.geom(), h.CreatedAtNanos, FileAADBase(ns, h), fromChunk)
	if err != nil {
		return 0, err
	}
	for !s.done() {
		c, err := next()
		if errors.Is(err, io.EOF) {
			return s.next, fmt.Errorf("%w: after %d of %d chunks", ErrTruncated, s.next, h.ChunkCount)
		}
		if err != nil {
			return s.next, err
		}
		i := s.next
		pt, err := s.open(c)
		if err != nil {
			return i, err
		}
		if _, err := w.Write(pt); err != nil {
			return i, err
		}
	}
	// Anything after the last chunk is a protocol violation.
	if c, err := next(); err == nil {
		return s.next, fmt.Errorf("%w: unexpected chunk %d after the last one", ErrChunkSequence, c.Index)
	} else if !errors.Is(err, io.EOF) {
		return s.next, err
	}
	return s.next, nil
}

// ResumeChunk returns the chunk index to resume a download from, given the
// number of verified plaintext bytes already in the temporary file (§13.5):
// floor(verified / chunk_size), capped at chunk_count-1. The caller truncates
// the temp file to ResumeChunk*chunk_size bytes before resuming.
func ResumeChunk(h FileHeader, verifiedBytes uint64) uint32 {
	if h.ChunkSize == 0 || h.ChunkCount == 0 {
		return 0
	}
	i := verifiedBytes / uint64(h.ChunkSize)
	if i >= uint64(h.ChunkCount) {
		return h.ChunkCount - 1
	}
	return uint32(i)
}

// ---- generic STREAM state (shared shape with clips, §8.3–8.4) --------------

type streamGeom struct {
	size      uint64
	chunkSize uint32
	count     uint32
	prefix    []byte
}

func (g streamGeom) plainLen(i uint32) int {
	if i+1 < g.count {
		return int(g.chunkSize)
	}
	return int(g.size - uint64(g.count-1)*uint64(g.chunkSize))
}

func (g streamGeom) validate(nanos int32) error {
	switch {
	case g.chunkSize == 0:
		return fmt.Errorf("%w: chunk_size must be >= 1", ErrMalformed)
	case len(g.prefix) != NoncePrefixSize:
		return fmt.Errorf("%w: nonce_prefix must be %d bytes", ErrMalformed, NoncePrefixSize)
	case uint64(g.count) != ChunkCount(g.size, g.chunkSize):
		return fmt.Errorf("%w: chunk_count %d != max(1, ceil(%d/%d))", ErrMalformed, g.count, g.size, g.chunkSize)
	case nanos < 0 || nanos > 999_999_999:
		return fmt.Errorf("%w: created_at nanos out of range", ErrMalformed)
	}
	return nil
}

type chunkStream struct {
	aead    cipher.AEAD
	g       streamGeom
	aadBase []byte
	next    uint32
	failed  bool
}

func newChunkStream(key []byte, g streamGeom, nanos int32, aadBase []byte, from uint32) (*chunkStream, error) {
	if err := g.validate(nanos); err != nil {
		return nil, err
	}
	aead, err := newGCM(key)
	if err != nil {
		return nil, err
	}
	return &chunkStream{aead: aead, g: g, aadBase: aadBase, next: from}, nil
}

func (s *chunkStream) done() bool { return s.next == s.g.count }

func (s *chunkStream) seal(plain []byte) (Chunk, error) {
	if s.done() {
		return Chunk{}, fmt.Errorf("%w: all %d chunks already sealed", ErrChunkSequence, s.g.count)
	}
	i := s.next
	if len(plain) != s.g.plainLen(i) {
		return Chunk{}, fmt.Errorf("%w: chunk %d must have %d plaintext bytes, got %d", ErrChunkSequence, i, s.g.plainLen(i), len(plain))
	}
	last := i == s.g.count-1
	ct := s.aead.Seal(nil, ChunkNonce(s.g.prefix, i), plain, ChunkAAD(s.aadBase, i, last))
	s.next++
	return Chunk{Index: i, IsLast: last, Ciphertext: ct}, nil
}

// open authenticates the next chunk; after any error the stream refuses input.
func (s *chunkStream) open(c Chunk) ([]byte, error) {
	if s.failed {
		return nil, fmt.Errorf("%w: decryptor already failed", ErrChunkSequence)
	}
	pt, err := s.open1(c)
	if err != nil {
		s.failed = true
	}
	return pt, err
}

func (s *chunkStream) open1(c Chunk) ([]byte, error) {
	if s.done() {
		return nil, fmt.Errorf("%w: unexpected chunk after the last one", ErrChunkSequence)
	}
	i := s.next
	if c.Index != i {
		return nil, fmt.Errorf("%w: expected chunk %d, got %d", ErrChunkSequence, i, c.Index)
	}
	last := i == s.g.count-1
	if c.IsLast != last {
		return nil, fmt.Errorf("%w: chunk %d is_last=%v, expected %v", ErrChunkSequence, i, c.IsLast, last)
	}
	if len(c.Ciphertext) != s.g.plainLen(i)+TagSize {
		return nil, fmt.Errorf("%w: chunk %d ciphertext length %d, expected %d", ErrChunkSequence, i, len(c.Ciphertext), s.g.plainLen(i)+TagSize)
	}
	pt, err := s.aead.Open(nil, ChunkNonce(s.g.prefix, i), c.Ciphertext, ChunkAAD(s.aadBase, i, last))
	if err != nil {
		return nil, ErrAuth
	}
	s.next++
	return pt, nil
}
