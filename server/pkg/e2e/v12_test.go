package e2e

import (
	"bytes"
	"crypto/rand"
	"errors"
	"testing"
)

func testClip(t *testing.T, key []byte, ns string, ttl uint32, pt []byte, chunk uint32) (ClipHeader, []Chunk) {
	t.Helper()
	h, err := NewClipHeader(rand.Reader, "01923f60-aaaa-7bbb-8ccc-dddddddddddd", 1, "01923f4e-6b7a-7c3d-8e9f-0a1b2c3d4e5f",
		ClipKindText, MimeText, uint64(len(pt)), chunk, 1767225600, 5)
	if err != nil {
		t.Fatal(err)
	}
	h.SensitiveTTLSeconds = ttl
	chunks, err := EncryptClip(key, ns, h, pt)
	if err != nil {
		t.Fatal(err)
	}
	return h, chunks
}

func TestCanonicalHeaderSensitiveExtension(t *testing.T) {
	key := bytes.Repeat([]byte{7}, 32)
	h, _ := testClip(t, key, "family", 0, []byte("hello"), 16)
	v1 := CanonicalHeader("family", h)
	h.SensitiveTTLSeconds = 60
	ext := CanonicalHeader("family", h)
	want := append(append(append([]byte(nil), v1...), LP([]byte("sensitive"))...), 0, 0, 0, 60)
	if !bytes.Equal(ext, want) {
		t.Fatalf("extension encoding:\n got %x\nwant %x", ext, want)
	}
	if bytes.Equal(AADBase("family", h), AADBase("family", ClipHeader{})) {
		t.Fatal("aad_base collision")
	}
	// A sensitive clip must not decrypt with the ttl stripped.
	hs, chunks := testClip(t, key, "family", 30, []byte("secret"), 4)
	if _, err := DecryptClip(key, "family", hs, chunks); err != nil {
		t.Fatal(err)
	}
	hs.SensitiveTTLSeconds = 0
	if _, err := DecryptClip(key, "family", hs, chunks); !errors.Is(err, ErrAuth) {
		t.Fatalf("stripped ttl: %v", err)
	}
}

func TestValidateSensitiveTTL(t *testing.T) {
	for _, ok := range []uint32{0, 10, 60, 86400} {
		if ValidateSensitiveTTL(ok) != nil {
			t.Errorf("%d rejected", ok)
		}
	}
	for _, bad := range []uint32{1, 9, 86401, 1 << 31} {
		if ValidateSensitiveTTL(bad) == nil {
			t.Errorf("%d accepted", bad)
		}
	}
}

func TestSigningKeyProof(t *testing.T) {
	pk := bytes.Repeat([]byte{1}, 32)
	priv, err := GenerateSigningKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	pub := SigningPublicKey(priv)
	proof := SigningKeyProof(pk, "family", "dev", pub)
	if !VerifySigningKeyProof(pk, "family", "dev", pub, proof) {
		t.Fatal("proof does not verify")
	}
	if VerifySigningKeyProof(pk, "family", "dev", pub, DeviceProof(pk, "family", "dev", pub)) {
		t.Fatal("device proof accepted as signing key proof")
	}
	if VerifySigningKeyProof(pk, "family", "dev", pub[:31], proof) || VerifySigningKeyProof(pk, "family", "dev", pub, proof[:31]) {
		t.Fatal("short input accepted")
	}
	if _, err := SigningKeyFromSeed(make([]byte, 31)); !errors.Is(err, ErrMalformed) {
		t.Fatal("short seed accepted")
	}
}

func TestClipSignatureRoundTrip(t *testing.T) {
	key := bytes.Repeat([]byte{9}, 32)
	priv, _ := GenerateSigningKey(rand.Reader)
	pub := SigningPublicKey(priv)
	h, chunks := testClip(t, key, "family", 0, bytes.Repeat([]byte("abc"), 20), 16)
	sig := SignClip(priv, "family", h, chunks)
	if len(sig) != SignatureSize {
		t.Fatal("signature size")
	}
	if err := VerifyClipSignature(pub, "family", h, chunks, sig); err != nil {
		t.Fatal(err)
	}
	// Streaming hasher over persisted per-chunk hashes equals ChunksHash.
	hs := NewChunkHasher()
	for _, c := range chunks {
		hs.AddHash(ChunkHash(c.Ciphertext))
	}
	if err := VerifyClipSignatureHash(pub, "family", h, hs.Sum(), sig); err != nil {
		t.Fatal(err)
	}
	// Tampering, reordering, truncation, other header -> ErrAuth.
	swapped := append([]Chunk(nil), chunks...)
	swapped[0], swapped[1] = swapped[1], swapped[0]
	h2 := h
	h2.SensitiveTTLSeconds = 10
	for name, err := range map[string]error{
		"reordered": VerifyClipSignature(pub, "family", h, swapped, sig),
		"truncated": VerifyClipSignature(pub, "family", h, chunks[:len(chunks)-1], sig),
		"header":    VerifyClipSignature(pub, "family", h2, chunks, sig),
		"ns":        VerifyClipSignature(pub, "work", h, chunks, sig),
	} {
		if !errors.Is(err, ErrAuth) {
			t.Errorf("%s: %v", name, err)
		}
	}
	if err := VerifyClipSignature(pub[:31], "family", h, chunks, sig); !errors.Is(err, ErrMalformed) {
		t.Errorf("short key: %v", err)
	}
	if err := VerifyClipSignature(pub, "family", h, chunks, sig[:63]); !errors.Is(err, ErrMalformed) {
		t.Errorf("short sig: %v", err)
	}
}

func TestFileSignatureRoundTrip(t *testing.T) {
	key := bytes.Repeat([]byte{3}, 32)
	priv, _ := GenerateSigningKey(rand.Reader)
	pub := SigningPublicKey(priv)
	h, err := NewFileHeader(rand.Reader, "01923f70-5555-7666-8777-888899990000", 2, "d", 40, 16, 1, 0)
	if err != nil {
		t.Fatal(err)
	}
	if err := EncryptFileMeta(rand.Reader, key, "family", &h, FileMeta{Name: "a.txt", Mime: "text/plain"}); err != nil {
		t.Fatal(err)
	}
	var chunks []Chunk
	if err := EncryptFile(key, "family", h, bytes.NewReader(make([]byte, 40)), func(c Chunk) error {
		chunks = append(chunks, c)
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	sig := SignFile(priv, "family", h, chunks)
	if err := VerifyFileSignature(pub, "family", h, chunks, sig); err != nil {
		t.Fatal(err)
	}
	h2 := h
	if err := EncryptFileMeta(rand.Reader, key, "family", &h2, FileMeta{Name: "a.txt", Mime: "text/plain"}); err != nil {
		t.Fatal(err)
	}
	if err := VerifyFileSignature(pub, "family", h2, chunks, sig); !errors.Is(err, ErrAuth) {
		t.Fatalf("re-encrypted meta: %v", err)
	}
	// A clip signature message never equals a file signature message.
	if bytes.Equal(ClipSignatureMessage(make([]byte, 32), make([]byte, 32)), FileSignatureMessage(make([]byte, 32), nil, make([]byte, 32))) {
		t.Fatal("domain separation")
	}
}

func TestPadme(t *testing.T) {
	prev := uint64(0)
	for l := uint64(0); l < 200000; l++ {
		p := Padme(l)
		if p < l || p < prev {
			t.Fatalf("Padme(%d) = %d not monotone/covering", l, p)
		}
		// Overhead is below 12% for L >= 256 (Padmé bound).
		if l >= 256 && float64(p-l) > 0.12*float64(l) {
			t.Fatalf("Padme(%d) = %d overhead too large", l, p)
		}
		prev = p
	}
	if OpaquePaddedSize(1) != 256 || OpaquePaddedSize(256) != 256 || OpaquePaddedSize(257) != 272 {
		t.Fatal("OpaquePaddedSize")
	}
}

func TestOpaqueRoundTrip(t *testing.T) {
	for _, c := range []OpaqueContent{
		{ClipKindText, MimeText, []byte("x")},
		{ClipKindText, MimeHTML, bytes.Repeat([]byte("<p>"), 1000)},
		{ClipKindImage, "image/gif", bytes.Repeat([]byte{1}, 70000)},
	} {
		env, err := EncodeOpaque(c)
		if err != nil {
			t.Fatal(err)
		}
		if uint64(len(env)) != OpaquePaddedSize(uint64(OpaqueOverhead+len(c.Mime)+len(c.Content))) {
			t.Fatal("padded length")
		}
		back, err := DecodeOpaque(env)
		if err != nil || back.Kind != c.Kind || back.Mime != c.Mime || !bytes.Equal(back.Content, c.Content) {
			t.Fatalf("roundtrip: %v", err)
		}
	}
	for _, bad := range []OpaqueContent{
		{ClipKindOpaque, MimeOpaque, []byte("x")},
		{ClipKindText, "text/plain", []byte("x")},
		{ClipKindImage, "image/png", nil},
	} {
		if _, err := EncodeOpaque(bad); !errors.Is(err, ErrMalformed) {
			t.Errorf("%+v accepted", bad)
		}
	}
}
