package e2e

import (
	"bytes"
	"crypto/ed25519"
	"errors"
	"testing"
)

// Contract v1.2 vector files, consumed only through the JSON.

func TestVectorsSigningKeyProof(t *testing.T) {
	var f struct {
		Vectors, Negative []struct {
			Name, ProofKeyHex, Namespace, DeviceID                  string
			SigningSeedHex, SigningPublicKeyHex, InputHex, ProofHex string
		}
	}
	load(t, "signing_key_proof.json", &f)
	if len(f.Vectors) == 0 || len(f.Negative) == 0 {
		t.Fatal("no vectors")
	}
	for _, v := range f.Vectors {
		priv, err := SigningKeyFromSeed(uh(t, v.SigningSeedHex))
		if err != nil {
			t.Fatal(err)
		}
		pub := priv.Public().(ed25519.PublicKey)
		eqHex(t, v.Name+" public key", pub, v.SigningPublicKeyHex)
		eqHex(t, v.Name+" input", SigningKeyProofInput(v.Namespace, v.DeviceID, pub), v.InputHex)
		eqHex(t, v.Name+" proof", SigningKeyProof(uh(t, v.ProofKeyHex), v.Namespace, v.DeviceID, pub), v.ProofHex)
		if !VerifySigningKeyProof(uh(t, v.ProofKeyHex), v.Namespace, v.DeviceID, pub, uh(t, v.ProofHex)) {
			t.Errorf("%s: does not verify", v.Name)
		}
	}
	for _, v := range f.Negative {
		if VerifySigningKeyProof(uh(t, v.ProofKeyHex), v.Namespace, v.DeviceID, uh(t, v.SigningPublicKeyHex), uh(t, v.ProofHex)) {
			t.Errorf("%s: verifies", v.Name)
		}
	}
}

type sigChunkV struct {
	Index                       uint32
	IsLast                      bool
	CiphertextHex, ChunkHashHex string
}

func sigChunksOf(t *testing.T, in []sigChunkV) []Chunk {
	out := make([]Chunk, 0, len(in))
	for _, c := range in {
		out = append(out, Chunk{c.Index, c.IsLast, uh(t, c.CiphertextHex)})
	}
	return out
}

func TestVectorsClipSignature(t *testing.T) {
	type vec struct {
		clipVec
		SigningSeedHex, SigningPublicKeyHex string
		Chunks                              []sigChunkV
		ChunksHashHex, MessageHex           string
		SignatureHex                        string
	}
	var f struct{ Vectors, Negative []vec }
	load(t, "clip_signature.json", &f)
	if len(f.Vectors) == 0 || len(f.Negative) == 0 {
		t.Fatal("no vectors")
	}
	for _, v := range f.Vectors {
		h := v.header(t)
		chunks := sigChunksOf(t, v.Chunks)
		hasher := NewChunkHasher()
		for i, c := range chunks {
			eqHex(t, v.Name+" chunk hash", ChunkHash(c.Ciphertext), v.Chunks[i].ChunkHashHex)
			hasher.AddHash(uh(t, v.Chunks[i].ChunkHashHex))
		}
		eqHex(t, v.Name+" chunks_hash", ChunksHash(chunks), v.ChunksHashHex)
		eqHex(t, v.Name+" chunks_hash (persisted hashes)", hasher.Sum(), v.ChunksHashHex)
		aad := AADBase(v.Namespace, h)
		eqHex(t, v.Name+" aad_base", aad, v.AADBaseHex)
		eqHex(t, v.Name+" message", ClipSignatureMessage(aad, ChunksHash(chunks)), v.MessageHex)
		priv, _ := SigningKeyFromSeed(uh(t, v.SigningSeedHex))
		eqHex(t, v.Name+" signature", SignClip(priv, v.Namespace, h, chunks), v.SignatureHex)
		if err := VerifyClipSignature(uh(t, v.SigningPublicKeyHex), v.Namespace, h, chunks, uh(t, v.SignatureHex)); err != nil {
			t.Errorf("%s: %v", v.Name, err)
		}
		pt, err := DecryptClip(uh(t, v.KeyHex), v.Namespace, h, chunks)
		if err != nil || !bytes.Equal(pt, uh(t, v.PlaintextHex)) {
			t.Errorf("%s: decrypt %v", v.Name, err)
		}
	}
	for _, v := range f.Negative {
		err := VerifyClipSignature(uh(t, v.SigningPublicKeyHex), v.Namespace, v.header(t), sigChunksOf(t, v.Chunks), uh(t, v.SignatureHex))
		if err == nil {
			t.Errorf("%s: verifies", v.Name)
		}
	}
}

func TestVectorsFileSignature(t *testing.T) {
	type vec struct {
		fileVec
		SigningSeedHex, SigningPublicKeyHex    string
		Chunks                                 []sigChunkV
		MetaHashHex, ChunksHashHex, MessageHex string
		SignatureHex                           string
	}
	var f struct{ Vectors, Negative []vec }
	load(t, "file_signature.json", &f)
	if len(f.Vectors) == 0 || len(f.Negative) == 0 {
		t.Fatal("no vectors")
	}
	for _, v := range f.Vectors {
		h := v.header(t)
		chunks := sigChunksOf(t, v.Chunks)
		aad := FileAADBase(v.Namespace, h)
		eqHex(t, v.Name+" aad_base", aad, v.AADBaseHex)
		mh := FileMetaHash(h.MetaNonce, h.EncryptedMeta)
		eqHex(t, v.Name+" meta_hash", mh, v.MetaHashHex)
		eqHex(t, v.Name+" chunks_hash", ChunksHash(chunks), v.ChunksHashHex)
		eqHex(t, v.Name+" message", FileSignatureMessage(aad, mh, ChunksHash(chunks)), v.MessageHex)
		priv, _ := SigningKeyFromSeed(uh(t, v.SigningSeedHex))
		eqHex(t, v.Name+" signature", SignFile(priv, v.Namespace, h, chunks), v.SignatureHex)
		if err := VerifyFileSignature(uh(t, v.SigningPublicKeyHex), v.Namespace, h, chunks, uh(t, v.SignatureHex)); err != nil {
			t.Errorf("%s: %v", v.Name, err)
		}
		var out bytes.Buffer
		if _, err := DecryptFile(uh(t, v.KeyHex), v.Namespace, h, 0, source(chunks), &out); err != nil || !bytes.Equal(out.Bytes(), uh(t, v.PlaintextHex)) {
			t.Errorf("%s: decrypt %v", v.Name, err)
		}
	}
	for _, v := range f.Negative {
		if err := VerifyFileSignature(uh(t, v.SigningPublicKeyHex), v.Namespace, v.header(t), sigChunksOf(t, v.Chunks), uh(t, v.SignatureHex)); err == nil {
			t.Errorf("%s: verifies", v.Name)
		}
	}
}

func TestVectorsOpaque(t *testing.T) {
	var f struct {
		Padding []struct{ L, Padme, PaddedSize uint64 }
		Vectors []struct {
			Name             string
			Kind             uint32
			Mime, ContentHex string
			UnpaddedLength   uint64
			PaddedSize       uint64
			EnvelopeHex      string
		}
		Invalid []struct{ Name, EnvelopeHex string }
		Clips   []clipVec
	}
	load(t, "opaque.json", &f)
	if len(f.Padding) == 0 || len(f.Vectors) == 0 || len(f.Invalid) == 0 || len(f.Clips) == 0 {
		t.Fatal("no vectors")
	}
	for _, p := range f.Padding {
		if Padme(p.L) != p.Padme || OpaquePaddedSize(p.L) != p.PaddedSize {
			t.Errorf("L=%d: padme %d padded %d", p.L, Padme(p.L), OpaquePaddedSize(p.L))
		}
	}
	for _, v := range f.Vectors {
		c := OpaqueContent{Kind: v.Kind, Mime: v.Mime, Content: uh(t, v.ContentHex)}
		env, err := EncodeOpaque(c)
		if err != nil {
			t.Fatal(err)
		}
		eqHex(t, v.Name+" envelope", env, v.EnvelopeHex)
		if uint64(len(env)) != v.PaddedSize || OpaquePaddedSize(v.UnpaddedLength) != v.PaddedSize {
			t.Errorf("%s: sizes", v.Name)
		}
		back, err := DecodeOpaque(env)
		if err != nil || back.Kind != c.Kind || back.Mime != c.Mime || !bytes.Equal(back.Content, c.Content) {
			t.Errorf("%s: decode %v", v.Name, err)
		}
	}
	for _, v := range f.Invalid {
		if _, err := DecodeOpaque(uh(t, v.EnvelopeHex)); !errors.Is(err, ErrMalformed) {
			t.Errorf("%s: %v", v.Name, err)
		}
	}
	for _, v := range f.Clips {
		h := v.header(t)
		if h.Kind != ClipKindOpaque || ValidateKindMime(h.Kind, h.Mime) != nil {
			t.Errorf("%s: header kind/mime", v.Name)
		}
		pt, err := DecryptClip(uh(t, v.KeyHex), v.Namespace, h, v.chunks(t))
		if err != nil {
			t.Fatal(err)
		}
		eqHex(t, v.Name+" plaintext", pt, v.PlaintextHex)
		if _, err := DecodeOpaque(pt); err != nil {
			t.Errorf("%s: %v", v.Name, err)
		}
	}
}
