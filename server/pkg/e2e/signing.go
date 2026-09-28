package e2e

import (
	"crypto/ed25519"
	"crypto/hmac"
	"crypto/sha256"
	"fmt"
	"hash"
	"io"
)

// Domain separation labels of contract v1.2 signatures (§15).
const (
	LabelSigningKey    = "buffer/v1/signing-key"
	LabelClipSignature = "buffer/v1/clip-signature"
	LabelFileSignature = "buffer/v1/file-signature"
)

// Ed25519 sizes (§15).
const (
	SigningSeedSize      = ed25519.SeedSize      // 32: stored private key
	SigningPublicKeySize = ed25519.PublicKeySize // 32
	SignatureSize        = ed25519.SignatureSize // 64
)

// SigningKeyProofInput returns the HMAC message of §15.1:
// lp("buffer/v1/signing-key") || lp(ns) || lp(device_id) || lp(signing_public_key).
func SigningKeyProofInput(ns, deviceID string, signingPub []byte) []byte {
	b := appendLPString(nil, LabelSigningKey)
	b = appendLPString(b, ns)
	b = appendLPString(b, deviceID)
	return appendLP(b, signingPub)
}

// SigningKeyProof = HMAC-SHA-256(proof_key, SigningKeyProofInput(...)) (§15.1).
func SigningKeyProof(proofKey []byte, ns, deviceID string, signingPub []byte) []byte {
	m := hmac.New(sha256.New, proofKey)
	m.Write(SigningKeyProofInput(ns, deviceID, signingPub))
	return m.Sum(nil)
}

// VerifySigningKeyProof checks a signing key proof in constant time; it
// fails unless the key is 32 bytes and the proof 32 bytes.
func VerifySigningKeyProof(proofKey []byte, ns, deviceID string, signingPub, proof []byte) bool {
	if len(signingPub) != SigningPublicKeySize || len(proof) != ProofSize {
		return false
	}
	return hmac.Equal(SigningKeyProof(proofKey, ns, deviceID, signingPub), proof)
}

// SigningKeyFromSeed returns the Ed25519 private key (RFC 8032) for a
// 32-byte seed; the seed is what clients store in secure storage.
func SigningKeyFromSeed(seed []byte) (ed25519.PrivateKey, error) {
	if len(seed) != SigningSeedSize {
		return nil, fmt.Errorf("%w: Ed25519 seed must be %d bytes", ErrMalformed, SigningSeedSize)
	}
	return ed25519.NewKeyFromSeed(seed), nil
}

// GenerateSigningKey draws a 32-byte seed from rand (§15.1).
func GenerateSigningKey(rand io.Reader) (ed25519.PrivateKey, error) {
	seed := make([]byte, SigningSeedSize)
	if _, err := io.ReadFull(rand, seed); err != nil {
		return nil, err
	}
	return ed25519.NewKeyFromSeed(seed), nil
}

// SigningPublicKey returns the raw 32-byte Ed25519 public key of priv.
func SigningPublicKey(priv ed25519.PrivateKey) []byte {
	return append([]byte(nil), priv.Public().(ed25519.PublicKey)...)
}

// ChunkHasher computes chunks_hash = SHA-256(SHA-256(ct_0) || ... ||
// SHA-256(ct_{n-1})) over the transport ciphertexts (ciphertext || tag) of
// all chunks in index order (§15.2). Per-chunk hashes can be persisted so
// the value can be finished after a resume without the earlier ciphertexts.
type ChunkHasher struct{ h hash.Hash }

// NewChunkHasher starts an empty chunks_hash.
func NewChunkHasher() *ChunkHasher { return &ChunkHasher{h: sha256.New()} }

// ChunkHash = SHA-256(ct_i) (§15.2).
func ChunkHash(ciphertext []byte) []byte {
	s := sha256.Sum256(ciphertext)
	return s[:]
}

// Add appends the next chunk's ciphertext.
func (c *ChunkHasher) Add(ciphertext []byte) { c.h.Write(ChunkHash(ciphertext)) }

// AddHash appends a previously computed (persisted) SHA-256(ct_i).
func (c *ChunkHasher) AddHash(chunkHash []byte) { c.h.Write(chunkHash) }

// Sum returns chunks_hash.
func (c *ChunkHasher) Sum() []byte { return c.h.Sum(nil) }

// ChunksHash returns chunks_hash of a complete chunk list.
func ChunksHash(chunks []Chunk) []byte {
	c := NewChunkHasher()
	for _, ch := range chunks {
		c.Add(ch.Ciphertext)
	}
	return c.Sum()
}

// FileMetaHash = SHA-256(lp(meta_nonce) || lp(encrypted_meta)) (§15.3).
func FileMetaHash(metaNonce, encryptedMeta []byte) []byte {
	s := sha256.Sum256(appendLP(appendLP(nil, metaNonce), encryptedMeta))
	return s[:]
}

// ClipSignatureMessage = lp("buffer/v1/clip-signature") || lp(aad_base) ||
// lp(chunks_hash) (§15.2).
func ClipSignatureMessage(aadBase, chunksHash []byte) []byte {
	b := appendLPString(nil, LabelClipSignature)
	b = appendLP(b, aadBase)
	return appendLP(b, chunksHash)
}

// FileSignatureMessage = lp("buffer/v1/file-signature") || lp(aad_base) ||
// lp(meta_hash) || lp(chunks_hash) (§15.3).
func FileSignatureMessage(aadBase, metaHash, chunksHash []byte) []byte {
	b := appendLPString(nil, LabelFileSignature)
	b = appendLP(b, aadBase)
	b = appendLP(b, metaHash)
	return appendLP(b, chunksHash)
}

// SignClipHash signs a clip given its chunks_hash (streaming senders).
func SignClipHash(priv ed25519.PrivateKey, ns string, h ClipHeader, chunksHash []byte) []byte {
	return ed25519.Sign(priv, ClipSignatureMessage(AADBase(ns, h), chunksHash))
}

// SignClip signs a clip's header and complete chunk list (§15.2).
func SignClip(priv ed25519.PrivateKey, ns string, h ClipHeader, chunks []Chunk) []byte {
	return SignClipHash(priv, ns, h, ChunksHash(chunks))
}

// VerifyClipSignatureHash verifies a clip signature given chunks_hash.
func VerifyClipSignatureHash(signingPub []byte, ns string, h ClipHeader, chunksHash, sig []byte) error {
	return verifySig(signingPub, ClipSignatureMessage(AADBase(ns, h), chunksHash), sig)
}

// VerifyClipSignature verifies a clip signature over the received chunks.
// signingPub is the sender device's signing key whose signing_key_proof the
// caller has already verified (§15.4).
func VerifyClipSignature(signingPub []byte, ns string, h ClipHeader, chunks []Chunk, sig []byte) error {
	return VerifyClipSignatureHash(signingPub, ns, h, ChunksHash(chunks), sig)
}

// SignFileHash signs a file given its chunks_hash (streaming / resumed uploads).
func SignFileHash(priv ed25519.PrivateKey, ns string, h FileHeader, chunksHash []byte) []byte {
	return ed25519.Sign(priv, FileSignatureMessage(FileAADBase(ns, h), FileMetaHash(h.MetaNonce, h.EncryptedMeta), chunksHash))
}

// SignFile signs a file header (incl. encrypted meta) and its chunks (§15.3).
func SignFile(priv ed25519.PrivateKey, ns string, h FileHeader, chunks []Chunk) []byte {
	return SignFileHash(priv, ns, h, ChunksHash(chunks))
}

// VerifyFileSignatureHash verifies a file signature given chunks_hash.
func VerifyFileSignatureHash(signingPub []byte, ns string, h FileHeader, chunksHash, sig []byte) error {
	return verifySig(signingPub, FileSignatureMessage(FileAADBase(ns, h), FileMetaHash(h.MetaNonce, h.EncryptedMeta), chunksHash), sig)
}

// VerifyFileSignature verifies a file signature over the received chunks.
func VerifyFileSignature(signingPub []byte, ns string, h FileHeader, chunks []Chunk, sig []byte) error {
	return VerifyFileSignatureHash(signingPub, ns, h, ChunksHash(chunks), sig)
}

func verifySig(pub, msg, sig []byte) error {
	if len(pub) != SigningPublicKeySize || len(sig) != SignatureSize {
		return fmt.Errorf("%w: signing key must be %d and signature %d bytes", ErrMalformed, SigningPublicKeySize, SignatureSize)
	}
	if !ed25519.Verify(ed25519.PublicKey(pub), msg, sig) {
		return ErrAuth
	}
	return nil
}
