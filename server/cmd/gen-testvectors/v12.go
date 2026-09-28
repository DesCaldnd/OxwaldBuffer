package main

// Contract v1.2 vectors: sensitive clips (extended canonical header), signing
// key proof, clip/file signatures, opaque clips (inner envelope + Padmé).

import (
	"bytes"
	"crypto/ed25519"
	"errors"
	"fmt"

	"buffer/server/pkg/e2e"
)

// ---- helpers ---------------------------------------------------------------

type clipBuild struct {
	name, desc string
	ns, id     string
	epoch      uint32
	kind       uint32
	mime       string
	pt         []byte
	isText     bool
	chunk      uint32
	sec        int64
	nanos      int32
	ttl        uint32
	prefix     string
}

func buildClip(key []byte, c clipBuild) (e2e.ClipHeader, []e2e.Chunk, error) {
	h, err := e2e.NewClipHeader(bytes.NewReader(fixed(c.prefix, 8)), c.id, c.epoch, devA, c.kind, c.mime, uint64(len(c.pt)), c.chunk, c.sec, c.nanos)
	if err != nil {
		return h, nil, err
	}
	h.SensitiveTTLSeconds = c.ttl
	chunks, err := e2e.EncryptClip(key, c.ns, h, c.pt)
	return h, chunks, err
}

func clipVectorOf(key []byte, c clipBuild, h e2e.ClipHeader, chunks []e2e.Chunk) clipVector {
	aad := e2e.AADBase(c.ns, h)
	v := clipVector{Name: c.name, Description: c.desc, KeyHex: hx(key), Namespace: c.ns, Header: hj(h),
		PlaintextHex: hx(c.pt), CanonicalHeaderHex: hx(e2e.CanonicalHeader(c.ns, h)), AADBaseHex: hx(aad)}
	if c.isText {
		s := string(c.pt)
		v.PlaintextUTF8 = &s
	}
	for _, ch := range chunks {
		v.Chunks = append(v.Chunks, chunkJSON{ch.Index, ch.IsLast, hx(e2e.ChunkNonce(h.NoncePrefix, ch.Index)),
			hx(e2e.ChunkAAD(aad, ch.Index, ch.IsLast)), hx(ch.Ciphertext)})
	}
	return v
}

func copyChunks(in []e2e.Chunk) []e2e.Chunk {
	out := make([]e2e.Chunk, len(in))
	for i, c := range in {
		out[i] = e2e.Chunk{Index: c.Index, IsLast: c.IsLast, Ciphertext: append([]byte(nil), c.Ciphertext...)}
	}
	return out
}

func signingKey(label string) ed25519.PrivateKey {
	k, _ := e2e.SigningKeyFromSeed(fixed(label, 32))
	return k
}

func mustOpaque(c e2e.OpaqueContent) []byte {
	b, err := e2e.EncodeOpaque(c)
	if err != nil {
		panic(err)
	}
	return b
}

// ---- clip_sensitive.json ------------------------------------------------------

func genClipSensitive() (any, error) {
	f := clipFile{fileHeader: fileHeader{
		Description: "Contract v1.2 clip headers: sensitive clips append lp(\"sensitive\") || u32(sensitive_ttl_seconds) to the canonical " +
			"header when sensitive_ttl_seconds != 0 (a header with 0 encodes exactly as in clip.json); rich-text mimes; an opaque " +
			"sensitive clip. Same shape and rules as clip.json. Negatives: the ttl stripped, changed or added in transit MUST fail " +
			"(error class advisory).",
		Spec: "spec/crypto.md §8.2, §8.5, §14",
	}}
	key := fixed("clip_key/1", 32)
	opq := mustOpaque(e2e.OpaqueContent{Kind: e2e.ClipKindText, Mime: e2e.MimeText, Content: []byte("PIN 4921")})
	cases := []clipBuild{
		{"sensitive_text", "sensitive text, ttl 60 s, 16-byte chunks", nsFamily, clipID1, 3, e2e.ClipKindText, e2e.MimeText,
			[]byte("Пароль от Wi-Fi: correct horse battery staple"), true, 16, fixedSecond, 123456789, 60, "nonce_prefix/s1"},
		{"sensitive_html_max_ttl", "sensitive HTML text with the maximum ttl 86400 and the production chunk size", nsFamily, clipID2, 1,
			e2e.ClipKindText, e2e.MimeHTML, []byte("<p><b>Код:</b> 123-456</p>"), true, e2e.DefaultChunkSize, fixedSecond, 0, 86400, "nonce_prefix/s2"},
		{"markdown_not_sensitive", "Markdown text, not sensitive: canonical header has no extension (v1 encoding)", "work", clipID1, 2,
			e2e.ClipKindText, e2e.MimeMarkdown, []byte("# Список\n\n- [x] молоко\n- [ ] хлеб\n"), true, 16, fixedSecond + 5, 42, 0, "nonce_prefix/s3"},
		{"sensitive_opaque", "opaque (hidden metadata) sensitive clip, ttl 300, 64-byte chunks over the 256-byte padded envelope", nsFamily, clipID2, 4,
			e2e.ClipKindOpaque, e2e.MimeOpaque, opq, false, 64, fixedSecond, 7, 300, "nonce_prefix/s4"},
	}
	var base, plain e2e.ClipHeader
	var baseC, plainC []e2e.Chunk
	for _, c := range cases {
		h, chunks, err := buildClip(key, c)
		if err != nil {
			return nil, fmt.Errorf("%s: %w", c.name, err)
		}
		if err := e2e.ValidateSensitiveTTL(h.SensitiveTTLSeconds); err != nil {
			return nil, err
		}
		switch c.name {
		case "sensitive_text":
			base, baseC = h, chunks
		case "markdown_not_sensitive":
			plain, plainC = h, chunks
		}
		f.Vectors = append(f.Vectors, clipVectorOf(key, c, h, chunks))
	}
	neg := func(name, desc, ns string, h e2e.ClipHeader, chunks []e2e.Chunk) error {
		if _, err := e2e.DecryptClip(key, ns, h, chunks); err == nil {
			return fmt.Errorf("negative %q decrypted", name)
		}
		v := clipVector{Name: name, Description: desc, KeyHex: hx(key), Namespace: ns, Header: hj(h), Error: "auth"}
		for _, ch := range chunks {
			v.Chunks = append(v.Chunks, chunkJSON{Index: ch.Index, IsLast: ch.IsLast, CiphertextHex: hx(ch.Ciphertext)})
		}
		f.Negative = append(f.Negative, v)
		return nil
	}
	h1 := base
	h1.SensitiveTTLSeconds = 0
	h2 := base
	h2.SensitiveTTLSeconds = 61
	h3 := plain
	h3.SensitiveTTLSeconds = 60
	if err := errors.Join(
		neg("sensitive_ttl_stripped", "sensitive_ttl_seconds removed in transit (e.g. by a pre-v1.2 relay)", nsFamily, h1, copyChunks(baseC)),
		neg("sensitive_ttl_changed", "sensitive_ttl_seconds changed 60 -> 61", nsFamily, h2, copyChunks(baseC)),
		neg("sensitive_ttl_added", "sensitive_ttl_seconds added to a non-sensitive clip", "work", h3, copyChunks(plainC)),
	); err != nil {
		return nil, err
	}
	return f, nil
}

// ---- signing_key_proof.json ---------------------------------------------------

type signingProofVector struct {
	Name                string `json:"name"`
	ProofKeyHex         string `json:"proof_key_hex"`
	Namespace           string `json:"namespace"`
	DeviceID            string `json:"device_id"`
	SigningSeedHex      string `json:"signing_seed_hex,omitempty"`
	SigningPublicKeyHex string `json:"signing_public_key_hex"`
	InputHex            string `json:"input_hex,omitempty"`
	ProofHex            string `json:"proof_hex"`
	Valid               bool   `json:"valid"`
}

type signingProofFile struct {
	fileHeader
	Vectors  []signingProofVector `json:"vectors"`
	Negative []signingProofVector `json:"negative"`
}

func genSigningKeyProof() (any, error) {
	f := signingProofFile{fileHeader: fileHeader{
		Description: "Ed25519 signing key (RFC 8032; public key derived from the 32-byte seed) and signing_key_proof = " +
			"HMAC-SHA-256(proof_key, lp(\"buffer/v1/signing-key\") || lp(ns) || lp(device_id) || lp(signing_public_key)). " +
			"Negative vectors must verify as invalid.",
		Spec: "spec/crypto.md §15.1",
	}}
	pk := fixed("proof_key/1", 32)
	add := func(name, seedLabel, ns, id string) {
		seed := fixed(seedLabel, 32)
		pub := ed25519.NewKeyFromSeed(seed).Public().(ed25519.PublicKey)
		f.Vectors = append(f.Vectors, signingProofVector{name, hx(pk), ns, id, hx(seed), hx(pub),
			hx(e2e.SigningKeyProofInput(ns, id, pub)), hx(e2e.SigningKeyProof(pk, ns, id, pub)), true})
	}
	add("device_a", "signing/A", nsFamily, devA)
	add("device_b", "signing/B", nsFamily, devB)
	add("device_a_work", "signing/A", "work", devA)
	good := f.Vectors[0]
	pubA := unhex(good.SigningPublicKeyHex)
	proof := unhex(good.ProofHex)
	flipped := append([]byte(nil), proof...)
	flipped[0] ^= 0x80
	neg := func(name string, key []byte, ns, id string, pub, pr []byte) {
		f.Negative = append(f.Negative, signingProofVector{Name: name, ProofKeyHex: hx(key), Namespace: ns, DeviceID: id,
			SigningPublicKeyHex: hx(pub), ProofHex: hx(pr)})
	}
	neg("flipped_proof_bit", pk, nsFamily, devA, pubA, flipped)
	neg("wrong_proof_key", fixed("proof_key/2", 32), nsFamily, devA, pubA, proof)
	neg("other_namespace", pk, "work", devA, pubA, proof)
	neg("other_device_id", pk, nsFamily, devB, pubA, proof)
	neg("other_signing_key", pk, nsFamily, devA, unhex(f.Vectors[1].SigningPublicKeyHex), proof)
	neg("truncated_proof", pk, nsFamily, devA, pubA, proof[:31])
	neg("short_signing_key", pk, nsFamily, devA, pubA[:31], e2e.SigningKeyProof(pk, nsFamily, devA, pubA[:31]))
	// A device_proof (label "buffer/v1/device") over the same 32 bytes MUST NOT
	// verify as a signing key proof: domain separation.
	neg("device_proof_label", pk, nsFamily, devA, pubA, e2e.DeviceProof(pk, nsFamily, devA, pubA))
	for _, n := range f.Negative {
		if e2e.VerifySigningKeyProof(unhex(n.ProofKeyHex), n.Namespace, n.DeviceID, unhex(n.SigningPublicKeyHex), unhex(n.ProofHex)) {
			return nil, fmt.Errorf("negative signing proof %q verifies", n.Name)
		}
	}
	return f, nil
}

// ---- clip_signature.json / file_signature.json --------------------------------

type sigChunkJSON struct {
	Index         uint32 `json:"index"`
	IsLast        bool   `json:"is_last"`
	CiphertextHex string `json:"ciphertext_hex"`
	ChunkHashHex  string `json:"chunk_hash_hex,omitempty"`
}

func sigChunks(chunks []e2e.Chunk, withHash bool) []sigChunkJSON {
	out := make([]sigChunkJSON, 0, len(chunks))
	for _, c := range chunks {
		j := sigChunkJSON{Index: c.Index, IsLast: c.IsLast, CiphertextHex: hx(c.Ciphertext)}
		if withHash {
			j.ChunkHashHex = hx(e2e.ChunkHash(c.Ciphertext))
		}
		out = append(out, j)
	}
	return out
}

type clipSigVector struct {
	Name                string         `json:"name"`
	Description         string         `json:"description,omitempty"`
	Namespace           string         `json:"namespace"`
	KeyHex              string         `json:"key_hex,omitempty"`
	SigningSeedHex      string         `json:"signing_seed_hex,omitempty"`
	SigningPublicKeyHex string         `json:"signing_public_key_hex"`
	Header              headerJSON     `json:"header"`
	PlaintextHex        string         `json:"plaintext_hex,omitempty"`
	Chunks              []sigChunkJSON `json:"chunks"`
	AADBaseHex          string         `json:"aad_base_hex,omitempty"`
	ChunksHashHex       string         `json:"chunks_hash_hex,omitempty"`
	MessageHex          string         `json:"message_hex,omitempty"`
	SignatureHex        string         `json:"signature_hex"`
	Error               string         `json:"error,omitempty"`
}

type clipSigFile struct {
	fileHeader
	Vectors  []clipSigVector `json:"vectors"`
	Negative []clipSigVector `json:"negative"`
}

func genClipSignature() (any, error) {
	f := clipSigFile{fileHeader: fileHeader{
		Description: "Clip signatures (Ed25519, RFC 8032): chunk_hash_i = SHA-256(ct_i) over the transport ciphertext (ciphertext || tag); " +
			"chunks_hash = SHA-256(chunk_hash_0 || ... || chunk_hash_{n-1}); message = lp(\"buffer/v1/clip-signature\") || lp(aad_base) || " +
			"lp(chunks_hash); signature = Ed25519(signing seed, message). Negative vectors MUST fail verification with the given public key " +
			"(error class advisory: \"auth\" = signature mismatch, \"malformed\" = wrong key/signature length).",
		Spec: "spec/crypto.md §15.2",
	}}
	key := fixed("clip_key/1", 32)
	priv := signingKey("signing/A")
	pub := priv.Public().(ed25519.PublicKey)
	cases := []clipBuild{
		{"signed_text", "text clip, 16-byte chunks", nsFamily, clipID1, 3, e2e.ClipKindText, e2e.MimeText,
			[]byte("Подписанный текст: встреча в 15:00"), true, 16, fixedSecond, 123456789, 0, "nonce_prefix/g1"},
		{"signed_sensitive_opaque", "opaque sensitive clip (extended canonical header), 128-byte chunks", nsFamily, clipID2, 5, e2e.ClipKindOpaque, e2e.MimeOpaque,
			mustOpaque(e2e.OpaqueContent{Kind: e2e.ClipKindImage, Mime: "image/png", Content: append([]byte{0x89, 'P', 'N', 'G'}, fixed("sig_png", 300)...)}),
			false, 128, fixedSecond + 1, 0, 120, "nonce_prefix/g2"},
	}
	var baseH e2e.ClipHeader
	var baseC []e2e.Chunk
	for i, c := range cases {
		h, chunks, err := buildClip(key, c)
		if err != nil {
			return nil, err
		}
		sig := e2e.SignClip(priv, c.ns, h, chunks)
		if err := e2e.VerifyClipSignature(pub, c.ns, h, chunks, sig); err != nil {
			return nil, err
		}
		if i == 0 {
			baseH, baseC = h, chunks
		}
		aad := e2e.AADBase(c.ns, h)
		ch := e2e.ChunksHash(chunks)
		f.Vectors = append(f.Vectors, clipSigVector{Name: c.name, Description: c.desc, Namespace: c.ns, KeyHex: hx(key),
			SigningSeedHex: hx(fixed("signing/A", 32)), SigningPublicKeyHex: hx(pub), Header: hj(h), PlaintextHex: hx(c.pt),
			Chunks: sigChunks(chunks, true), AADBaseHex: hx(aad), ChunksHashHex: hx(ch),
			MessageHex: hx(e2e.ClipSignatureMessage(aad, ch)), SignatureHex: hx(sig)})
	}
	sig := e2e.SignClip(priv, nsFamily, baseH, baseC)
	var errs []error
	neg := func(name, desc, class, ns string, pk []byte, h e2e.ClipHeader, chunks []e2e.Chunk, s []byte) {
		if err := e2e.VerifyClipSignature(pk, ns, h, chunks, s); err == nil {
			errs = append(errs, fmt.Errorf("negative clip signature %q verifies", name))
		}
		f.Negative = append(f.Negative, clipSigVector{Name: name, Description: desc, Namespace: ns, SigningPublicKeyHex: hx(pk),
			Header: hj(h), Chunks: sigChunks(chunks, false), SignatureHex: hx(s), Error: class})
	}
	c := copyChunks(baseC)
	c[1].Ciphertext[3] ^= 1
	neg("tampered_chunk", "one ciphertext bit of chunk 1 flipped", "auth", nsFamily, pub, baseH, c, sig)
	// A member holding K_ns re-encrypts other content under the same header:
	// AEAD-valid, but the signature does not cover it.
	forged, _ := e2e.EncryptClip(key, nsFamily, baseH, bytes.Repeat([]byte("X"), int(baseH.PlaintextSize)))
	neg("reencrypted_by_member", "other plaintext re-encrypted with K_ns under the same header (AEAD-valid)", "auth", nsFamily, pub, baseH, forged, sig)
	h2 := baseH
	h2.CreatedAtNanos++
	neg("header_changed", "created_at nanos altered", "auth", nsFamily, pub, h2, copyChunks(baseC), sig)
	h3 := baseH
	h3.SensitiveTTLSeconds = 60
	neg("sensitive_added", "sensitive_ttl_seconds added to the header", "auth", nsFamily, pub, h3, copyChunks(baseC), sig)
	neg("other_namespace", "verified under another namespace", "auth", "work", pub, baseH, copyChunks(baseC), sig)
	neg("dropped_last_chunk", "last chunk missing", "auth", nsFamily, pub, baseH, copyChunks(baseC)[:len(baseC)-1], sig)
	bad := append([]byte(nil), sig...)
	bad[10] ^= 1
	neg("flipped_signature_bit", "signature bit flipped", "auth", nsFamily, pub, baseH, copyChunks(baseC), bad)
	neg("other_signer", "verified with device B's signing key", "auth", nsFamily, signingKey("signing/B").Public().(ed25519.PublicKey), baseH, copyChunks(baseC), sig)
	neg("truncated_signature", "63-byte signature", "malformed", nsFamily, pub, baseH, copyChunks(baseC), sig[:63])
	// The same bytes signed with the file label must not verify as a clip signature.
	fileLabelSig := ed25519.Sign(priv, append(append([]byte{0, 0, 0, byte(len(e2e.LabelFileSignature))}, e2e.LabelFileSignature...),
		e2e.ClipSignatureMessage(e2e.AADBase(nsFamily, baseH), e2e.ChunksHash(baseC))[4+len(e2e.LabelClipSignature):]...))
	neg("file_label", "signature over the same fields with the \"buffer/v1/file-signature\" label", "auth", nsFamily, pub, baseH, copyChunks(baseC), fileLabelSig)
	if err := errors.Join(errs...); err != nil {
		return nil, err
	}
	return f, nil
}

type fileSigVector struct {
	Name                string         `json:"name"`
	Description         string         `json:"description,omitempty"`
	Namespace           string         `json:"namespace"`
	KeyHex              string         `json:"key_hex,omitempty"`
	SigningSeedHex      string         `json:"signing_seed_hex,omitempty"`
	SigningPublicKeyHex string         `json:"signing_public_key_hex"`
	Header              fileHeaderJSON `json:"header"`
	PlaintextHex        string         `json:"plaintext_hex,omitempty"`
	Chunks              []sigChunkJSON `json:"chunks"`
	AADBaseHex          string         `json:"aad_base_hex,omitempty"`
	MetaHashHex         string         `json:"meta_hash_hex,omitempty"`
	ChunksHashHex       string         `json:"chunks_hash_hex,omitempty"`
	MessageHex          string         `json:"message_hex,omitempty"`
	SignatureHex        string         `json:"signature_hex"`
	Error               string         `json:"error,omitempty"`
}

type fileSigFile struct {
	fileHeader
	Vectors  []fileSigVector `json:"vectors"`
	Negative []fileSigVector `json:"negative"`
}

func buildFile(key []byte, ns, id, label string, pt []byte, chunk uint32, meta e2e.FileMeta) (e2e.FileHeader, []e2e.Chunk, error) {
	h, err := e2e.NewFileHeader(bytes.NewReader(fixed("file_nonce_prefix/"+label, 8)), id, 3, devA, uint64(len(pt)), chunk, fixedSecond, 5)
	if err != nil {
		return h, nil, err
	}
	if err := e2e.EncryptFileMeta(bytes.NewReader(fixed("file_meta_nonce/"+label, 12)), key, ns, &h, meta); err != nil {
		return h, nil, err
	}
	var chunks []e2e.Chunk
	err = e2e.EncryptFile(key, ns, h, bytes.NewReader(pt), func(c e2e.Chunk) error {
		chunks = append(chunks, c)
		return nil
	})
	return h, chunks, err
}

func genFileSignature() (any, error) {
	f := fileSigFile{fileHeader: fileHeader{
		Description: "File signatures (Ed25519): meta_hash = SHA-256(lp(meta_nonce) || lp(encrypted_meta)); chunks_hash as in " +
			"clip_signature.json; message = lp(\"buffer/v1/file-signature\") || lp(aad_base) || lp(meta_hash) || lp(chunks_hash). " +
			"chunk_hash_hex lets a resumed download/upload finish chunks_hash from persisted per-chunk hashes. Negative vectors MUST fail.",
		Spec: "spec/crypto.md §15.3",
	}}
	key := fixed("file_key/1", 32)
	priv := signingKey("signing/A")
	pub := priv.Public().(ed25519.PublicKey)
	meta := e2e.FileMeta{Name: "Отчёт.pdf", Mime: "application/pdf", MtimeMs: 1767225600123}
	pt := append([]byte("%PDF-1.7\n"), fixed("sig_pdf", 40)...)
	h, chunks, err := buildFile(key, nsFamily, fileID1, "sig1", pt, 16, meta)
	if err != nil {
		return nil, err
	}
	he, chunksE, err := buildFile(key, "work", fileID2, "sig2", nil, e2e.DefaultChunkSize, e2e.FileMeta{Name: "empty.txt", Mime: "text/plain"})
	if err != nil {
		return nil, err
	}
	for _, c := range []struct {
		name, desc, ns string
		h              e2e.FileHeader
		pt             []byte
		chunks         []e2e.Chunk
	}{
		{"signed_pdf", "binary file, 16-byte chunks", nsFamily, h, pt, chunks},
		{"signed_empty_file", "empty file: one empty chunk (16-byte tag)", "work", he, nil, chunksE},
	} {
		sig := e2e.SignFile(priv, c.ns, c.h, c.chunks)
		if err := e2e.VerifyFileSignature(pub, c.ns, c.h, c.chunks, sig); err != nil {
			return nil, err
		}
		aad := e2e.FileAADBase(c.ns, c.h)
		mh := e2e.FileMetaHash(c.h.MetaNonce, c.h.EncryptedMeta)
		ch := e2e.ChunksHash(c.chunks)
		f.Vectors = append(f.Vectors, fileSigVector{Name: c.name, Description: c.desc, Namespace: c.ns, KeyHex: hx(key),
			SigningSeedHex: hx(fixed("signing/A", 32)), SigningPublicKeyHex: hx(pub), Header: fhj(c.h), PlaintextHex: hx(c.pt),
			Chunks: sigChunks(c.chunks, true), AADBaseHex: hx(aad), MetaHashHex: hx(mh), ChunksHashHex: hx(ch),
			MessageHex: hx(e2e.FileSignatureMessage(aad, mh, ch)), SignatureHex: hx(sig)})
	}
	sig := e2e.SignFile(priv, nsFamily, h, chunks)
	var errs []error
	neg := func(name, desc, class string, pk []byte, fh e2e.FileHeader, cs []e2e.Chunk, s []byte) {
		if err := e2e.VerifyFileSignature(pk, nsFamily, fh, cs, s); err == nil {
			errs = append(errs, fmt.Errorf("negative file signature %q verifies", name))
		}
		f.Negative = append(f.Negative, fileSigVector{Name: name, Description: desc, Namespace: nsFamily, SigningPublicKeyHex: hx(pk),
			Header: fhj(fh), Chunks: sigChunks(cs, false), SignatureHex: hx(s), Error: class})
	}
	c := copyChunks(chunks)
	c[2].Ciphertext[0] ^= 1
	neg("tampered_chunk", "chunk 2 bit flipped", "auth", pub, h, c, sig)
	// A member re-encrypts the meta (other name) with K_ns: AEAD-valid, signature fails.
	h2 := h
	if err := e2e.EncryptFileMeta(bytes.NewReader(fixed("file_meta_nonce/sig-forged", 12)), key, nsFamily, &h2,
		e2e.FileMeta{Name: "invoice.pdf.exe", Mime: "application/pdf", MtimeMs: meta.MtimeMs}); err != nil {
		return nil, err
	}
	neg("meta_replaced_by_member", "encrypted meta replaced by a valid re-encryption with another name", "auth", pub, h2, copyChunks(chunks), sig)
	h3 := h
	h3.MetaNonce = fixed("file_meta_nonce/other", 12)
	neg("meta_nonce_changed", "meta_nonce altered", "auth", pub, h3, copyChunks(chunks), sig)
	neg("other_signer", "verified with device B's signing key", "auth", signingKey("signing/B").Public().(ed25519.PublicKey), h, copyChunks(chunks), sig)
	// A clip signature over the same aad_base/chunks_hash must not verify as a file signature.
	clipSig := ed25519.Sign(priv, e2e.ClipSignatureMessage(e2e.FileAADBase(nsFamily, h), e2e.ChunksHash(chunks)))
	neg("clip_label", "clip-signature message over the file's aad_base and chunks_hash", "auth", pub, h, copyChunks(chunks), clipSig)
	if err := errors.Join(errs...); err != nil {
		return nil, err
	}
	return f, nil
}

// ---- opaque.json ----------------------------------------------------------------

type padCase struct {
	L          uint64 `json:"l"`
	Padme      uint64 `json:"padme"`
	PaddedSize uint64 `json:"padded_size"`
}

type opaqueVector struct {
	Name           string  `json:"name"`
	Kind           uint32  `json:"kind"`
	Mime           string  `json:"mime"`
	ContentHex     string  `json:"content_hex"`
	ContentUTF8    *string `json:"content_utf8,omitempty"`
	UnpaddedLength uint64  `json:"unpadded_length"`
	PaddedSize     uint64  `json:"padded_size"`
	EnvelopeHex    string  `json:"envelope_hex"`
}

type opaqueInvalid struct {
	Name        string `json:"name"`
	EnvelopeHex string `json:"envelope_hex"`
}

type opaqueFile struct {
	fileHeader
	Padding []padCase       `json:"padding"`
	Vectors []opaqueVector  `json:"vectors"`
	Invalid []opaqueInvalid `json:"invalid"`
	Clips   []clipVector    `json:"clips"`
}

func genOpaque() (any, error) {
	f := opaqueFile{fileHeader: fileHeader{
		Description: "Opaque clips (CLIP_KIND_OPAQUE, mime application/octet-stream): plaintext = u8(1) || u32(kind) || lp(mime) || " +
			"lp(content) || zero padding up to padded_size(L), L = 13 + len(mime) + len(content), padded_size(L) = 256 if L <= 256 " +
			"else Padmé(L). padding: L -> Padmé(L), padded_size(L). vectors: inner (kind, mime, content) -> envelope. invalid: " +
			"envelopes the decoder MUST reject. clips: encrypted opaque clips (clip.json shape); decrypting and decoding MUST yield " +
			"the inner content given in the description.",
		Spec: "spec/crypto.md §14",
	}}
	for _, l := range []uint64{0, 1, 2, 3, 9, 13, 100, 255, 256, 257, 300, 1000, 1023, 1024, 1025, 4097, 65537, 1048600, 20971520, 20971521, 1 << 32} {
		f.Padding = append(f.Padding, padCase{l, e2e.Padme(l), e2e.OpaquePaddedSize(l)})
	}
	str := func(s string) *string { return &s }
	for _, c := range []struct {
		name  string
		kind  uint32
		mime  string
		cont  []byte
		utf8s *string
	}{
		{"text_short", e2e.ClipKindText, e2e.MimeText, []byte("hi"), str("hi")},
		{"text_exactly_256", e2e.ClipKindText, e2e.MimeText, bytes.Repeat([]byte("a"), 256-13-25), nil},
		{"text_257", e2e.ClipKindText, e2e.MimeText, bytes.Repeat([]byte("b"), 257-13-25), nil},
		{"html", e2e.ClipKindText, e2e.MimeHTML, []byte("<i>скрыто</i>"), str("<i>скрыто</i>")},
		{"markdown", e2e.ClipKindText, e2e.MimeMarkdown, []byte("**bold**"), str("**bold**")},
		{"png_300", e2e.ClipKindImage, "image/png", append([]byte{0x89, 'P', 'N', 'G'}, fixed("opaque_png", 296)...), nil},
		{"jpeg_5000", e2e.ClipKindImage, "image/jpeg", append([]byte{0xff, 0xd8, 0xff}, fixed("opaque_jpeg", 4997)...), nil},
	} {
		env, err := e2e.EncodeOpaque(e2e.OpaqueContent{Kind: c.kind, Mime: c.mime, Content: c.cont})
		if err != nil {
			return nil, fmt.Errorf("%s: %w", c.name, err)
		}
		back, err := e2e.DecodeOpaque(env)
		if err != nil || !bytes.Equal(back.Content, c.cont) {
			return nil, fmt.Errorf("%s: roundtrip %v", c.name, err)
		}
		l := uint64(e2e.OpaqueOverhead + len(c.mime) + len(c.cont))
		f.Vectors = append(f.Vectors, opaqueVector{c.name, c.kind, c.mime, hx(c.cont), c.utf8s, l, uint64(len(env)), hx(env)})
	}
	good := mustOpaque(e2e.OpaqueContent{Kind: e2e.ClipKindText, Mime: e2e.MimeText, Content: []byte("hi")})
	mod := func(fn func(b []byte) []byte) []byte { return fn(append([]byte(nil), good...)) }
	raw := func(kind uint32, mime string, content []byte) []byte { // unvalidated encoder
		b := append([]byte{1, byte(kind >> 24), byte(kind >> 16), byte(kind >> 8), byte(kind)}, e2e.LP([]byte(mime))...)
		b = append(b, e2e.LP(content)...)
		return append(b, make([]byte, e2e.OpaquePaddedSize(uint64(len(b)))-uint64(len(b)))...)
	}
	for _, c := range []struct {
		name string
		env  []byte
	}{
		{"empty", nil},
		{"version_0", mod(func(b []byte) []byte { b[0] = 0; return b })},
		{"version_2", mod(func(b []byte) []byte { b[0] = 2; return b })},
		{"nonzero_padding", mod(func(b []byte) []byte { b[len(b)-1] = 1; return b })},
		{"extra_padding", append(append([]byte(nil), good...), make([]byte, 16)...)},
		{"missing_padding", good[:e2e.OpaqueOverhead+25+2]},
		{"short_padding", good[:len(good)-1]},
		{"content_length_overrun", mod(func(b []byte) []byte { b[5+4+25+3] = 0xff; return b })},
		{"truncated_header", good[:4]},
		{"kind_opaque", raw(e2e.ClipKindOpaque, e2e.MimeOpaque, []byte("x"))},
		{"kind_unknown", raw(7, e2e.MimeText, []byte("x"))},
		{"mime_not_allowed_for_kind", raw(e2e.ClipKindText, "image/png", []byte("x"))},
		{"mime_unknown", raw(e2e.ClipKindImage, "image/bmp", []byte("BM"))},
		{"empty_content", raw(e2e.ClipKindText, e2e.MimeText, nil)},
	} {
		if _, err := e2e.DecodeOpaque(c.env); !errors.Is(err, e2e.ErrMalformed) {
			return nil, fmt.Errorf("opaque invalid %q decoded (%v)", c.name, err)
		}
		f.Invalid = append(f.Invalid, opaqueInvalid{c.name, hx(c.env)})
	}
	key := fixed("clip_key/1", 32)
	cb := clipBuild{"opaque_png", "opaque clip hiding an image/png of 300 bytes (padded envelope 336 bytes), 128-byte chunks; inner = opaque.json vectors[png_300]",
		nsFamily, clipID1, 2, e2e.ClipKindOpaque, e2e.MimeOpaque, unhex(f.Vectors[5].EnvelopeHex), false, 128, fixedSecond, 999, 0, "nonce_prefix/o1"}
	h, chunks, err := buildClip(key, cb)
	if err != nil {
		return nil, err
	}
	f.Clips = append(f.Clips, clipVectorOf(key, cb, h, chunks))
	return f, nil
}
