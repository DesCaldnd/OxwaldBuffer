package e2e

import (
	"bytes"
	"crypto/rand"
	"errors"
	"strings"
	"testing"
)

var fastParams = Argon2Params{MemoryKiB: 64, Iterations: 1, Parallelism: 1}

func TestLP(t *testing.T) {
	got := LP([]byte("ab"))
	if !bytes.Equal(got, []byte{0, 0, 0, 2, 'a', 'b'}) {
		t.Fatalf("LP = %x", got)
	}
	if !bytes.Equal(LP(nil), []byte{0, 0, 0, 0}) {
		t.Fatal("LP(nil)")
	}
}

func TestArgon2ParamsValidate(t *testing.T) {
	for _, p := range []Argon2Params{
		{7, 1, 1}, {MaxArgon2MemoryKiB + 1, 1, 1}, {64, 0, 1}, {64, 1001, 1}, {64, 1, 2}, {64, 1, 0},
	} {
		if p.Validate() == nil {
			t.Errorf("%+v accepted", p)
		}
	}
	if err := DefaultArgon2.Validate(); err != nil {
		t.Fatal(err)
	}
}

func TestDeriveMasterRejectsBadInput(t *testing.T) {
	if _, err := DeriveMaster("", make([]byte, 16), fastParams); err == nil {
		t.Error("empty password accepted")
	}
	if _, err := DeriveMaster("pw", make([]byte, 15), fastParams); err == nil {
		t.Error("short salt accepted")
	}
	if _, err := DeriveMaster("pw", make([]byte, 16), Argon2Params{64, 1, 2}); err == nil {
		t.Error("p=2 accepted")
	}
}

func TestPasswordHashRoundTripAndVerify(t *testing.T) {
	salt := bytes.Repeat([]byte{7}, 16)
	h, err := HashPassword("correct horse", salt, fastParams)
	if err != nil {
		t.Fatal(err)
	}
	s := h.String()
	if !strings.HasPrefix(s, "$buffer$v1$argon2id$m=64,t=1,p=1$") {
		t.Fatalf("format: %s", s)
	}
	p, err := ParsePasswordHash(s)
	if err != nil {
		t.Fatal(err)
	}
	if p.String() != s {
		t.Fatal("re-format mismatch")
	}
	m, _ := DeriveMaster("correct horse", p.Salt, p.Params)
	if !p.VerifyAuthSecret(AuthSecret(m)) {
		t.Fatal("correct auth_secret rejected")
	}
	bad, _ := DeriveMaster("wrong horse", p.Salt, p.Params)
	if p.VerifyAuthSecret(AuthSecret(bad)) {
		t.Fatal("wrong auth_secret accepted")
	}
	if p.VerifyAuthSecret(ProofKey(m)) {
		t.Fatal("proof_key accepted as auth_secret")
	}
	if len(PasswordVersion(s)) != 8 {
		t.Fatal("pwv length")
	}
}

func TestNFC(t *testing.T) {
	salt := make([]byte, 16)
	a, _ := DeriveMaster("caf\u00e9", salt, fastParams)
	b, _ := DeriveMaster("cafe\u0301", salt, fastParams)
	if !bytes.Equal(a, b) {
		t.Fatal("NFC and NFD passwords differ")
	}
	c, _ := DeriveMaster("cafe", salt, fastParams)
	if bytes.Equal(a, c) {
		t.Fatal("different passwords collide")
	}
}

func TestAuthSecretAndProofKeyDiffer(t *testing.T) {
	m := bytes.Repeat([]byte{1}, 32)
	if bytes.Equal(AuthSecret(m), ProofKey(m)) {
		t.Fatal("domain separation broken")
	}
}

func TestDeviceProof(t *testing.T) {
	k, _ := GenerateDeviceKey(rand.Reader)
	pk := bytes.Repeat([]byte{9}, 32)
	pub := k.PublicKey().Bytes()
	proof := DeviceProof(pk, "family", "dev-1", pub)
	if !VerifyDeviceProof(pk, "family", "dev-1", pub, proof) {
		t.Fatal("valid proof rejected")
	}
	bad := append([]byte(nil), proof...)
	bad[0] ^= 1
	for name, ok := range map[string]bool{
		"bit flip":    VerifyDeviceProof(pk, "family", "dev-1", pub, bad),
		"other ns":    VerifyDeviceProof(pk, "work", "dev-1", pub, proof),
		"other id":    VerifyDeviceProof(pk, "family", "dev-2", pub, proof),
		"other key":   VerifyDeviceProof(bytes.Repeat([]byte{8}, 32), "family", "dev-1", pub, proof),
		"short pub":   VerifyDeviceProof(pk, "family", "dev-1", pub[:31], proof),
		"short proof": VerifyDeviceProof(pk, "family", "dev-1", pub, proof[:31]),
	} {
		if ok {
			t.Errorf("%s: bad proof accepted", name)
		}
	}
}

func TestFingerprintFormat(t *testing.T) {
	fp := Fingerprint(make([]byte, 32))
	parts := strings.Split(fp, FingerprintSep)
	if len(parts) != 4 {
		t.Fatalf("fingerprint %q", fp)
	}
	for _, p := range parts {
		if len(p) != 4 || strings.Trim(p, "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567") != "" {
			t.Fatalf("group %q", p)
		}
	}
	d := FormatCertFingerprint(bytes.Repeat([]byte{0xab}, 32))
	if len(strings.Split(d, " ")) != 16 || !strings.HasPrefix(d, "ABAB ABAB") {
		t.Fatalf("cert display %q", d)
	}
}

func TestEnvelopeRoundTripAndNegatives(t *testing.T) {
	a, _ := GenerateDeviceKey(rand.Reader)
	b, _ := GenerateDeviceKey(rand.Reader)
	c, _ := GenerateDeviceKey(rand.Reader)
	k := bytes.Repeat([]byte{0x42}, 32)
	env, err := WrapKey(rand.Reader, k, "family", 3, "A", a, "B", b.PublicKey().Bytes())
	if err != nil {
		t.Fatal(err)
	}
	got, err := UnwrapKey(env, "family", b, a.PublicKey().Bytes())
	if err != nil || !bytes.Equal(got, k) {
		t.Fatalf("unwrap: %v", err)
	}
	mut := func(f func(e *Envelope)) Envelope {
		e := env
		e.Ciphertext = append([]byte(nil), env.Ciphertext...)
		f(&e)
		return e
	}
	cases := map[string]func() error{
		"wrong ns":        func() error { _, err := UnwrapKey(env, "work", b, a.PublicKey().Bytes()); return err },
		"wrong recipient": func() error { _, err := UnwrapKey(env, "family", c, a.PublicKey().Bytes()); return err },
		"wrong sender":    func() error { _, err := UnwrapKey(env, "family", b, c.PublicKey().Bytes()); return err },
		"wrong epoch": func() error {
			_, err := UnwrapKey(mut(func(e *Envelope) { e.Epoch = 4 }), "family", b, a.PublicKey().Bytes())
			return err
		},
		"tampered": func() error {
			_, err := UnwrapKey(mut(func(e *Envelope) { e.Ciphertext[0] ^= 1 }), "family", b, a.PublicKey().Bytes())
			return err
		},
		"ids swapped": func() error {
			_, err := UnwrapKey(mut(func(e *Envelope) { e.SenderDeviceID, e.RecipientDeviceID = "B", "A" }), "family", b, a.PublicKey().Bytes())
			return err
		},
	}
	for name, f := range cases {
		if err := f(); !errors.Is(err, ErrAuth) {
			t.Errorf("%s: got %v, want ErrAuth", name, err)
		}
	}
	if _, err := UnwrapKey(env, "family", b, make([]byte, 32)); !errors.Is(err, ErrMalformed) {
		t.Errorf("low-order point: %v", err)
	}
	if _, err := WrapKey(rand.Reader, k[:31], "family", 3, "A", a, "B", b.PublicKey().Bytes()); err == nil {
		t.Error("short K_ns accepted")
	}
}

func newTestClip(t *testing.T, size int, chunk uint32) (ClipHeader, []byte, []byte) {
	t.Helper()
	pt := make([]byte, size)
	_, _ = rand.Read(pt)
	h, err := NewClipHeader(rand.Reader, "clip", 1, "A", ClipKindImage, "image/png", uint64(size), chunk, 1700000000, 5)
	if err != nil {
		t.Fatal(err)
	}
	key := make([]byte, 32)
	_, _ = rand.Read(key)
	return h, key, pt
}

func TestClipRoundTrip(t *testing.T) {
	for _, tc := range []struct {
		size  int
		chunk uint32
	}{{0, 16}, {1, 16}, {16, 16}, {17, 16}, {100, 7}, {3 << 20, DefaultChunkSize}, {(1 << 20) + 1, DefaultChunkSize}} {
		h, key, pt := newTestClip(t, tc.size, tc.chunk)
		chunks, err := EncryptClip(key, "family", h, pt)
		if err != nil {
			t.Fatal(err)
		}
		if uint32(len(chunks)) != h.ChunkCount || !chunks[len(chunks)-1].IsLast {
			t.Fatalf("size %d: chunk layout", tc.size)
		}
		got, err := DecryptClip(key, "family", h, chunks)
		if err != nil || !bytes.Equal(got, pt) {
			t.Fatalf("size %d: %v", tc.size, err)
		}
	}
}

func TestClipNegatives(t *testing.T) {
	h, key, pt := newTestClip(t, 50, 16) // 4 chunks
	chunks, err := EncryptClip(key, "family", h, pt)
	if err != nil {
		t.Fatal(err)
	}
	cp := func() []Chunk {
		out := make([]Chunk, len(chunks))
		for i, c := range chunks {
			out[i] = Chunk{c.Index, c.IsLast, append([]byte(nil), c.Ciphertext...)}
		}
		return out
	}
	type tc struct {
		name   string
		key    []byte
		ns     string
		h      ClipHeader
		chunks []Chunk
		want   error
	}
	tampered := cp()
	tampered[2].Ciphertext[3] ^= 1
	reordered := cp()
	reordered[1], reordered[2] = reordered[2], reordered[1]
	relabelled := cp()
	relabelled[1].Ciphertext, relabelled[2].Ciphertext = relabelled[2].Ciphertext, relabelled[1].Ciphertext
	extra := append(cp(), chunks[3])
	flag := cp()
	flag[3].IsLast = false
	otherKey := make([]byte, 32)
	hMime := h
	hMime.Mime = "image/gif"
	hBad := h
	hBad.ChunkCount = 3
	for _, c := range []tc{
		{"tampered", key, "family", h, tampered, ErrAuth},
		{"reordered", key, "family", h, reordered, ErrChunkSequence},
		{"relabelled", key, "family", h, relabelled, ErrAuth},
		{"truncated", key, "family", h, cp()[:3], ErrChunkSequence},
		{"extra", key, "family", h, extra, ErrChunkSequence},
		{"last flag", key, "family", h, flag, ErrChunkSequence},
		{"wrong key", otherKey, "family", h, cp(), ErrAuth},
		{"wrong ns (AAD)", key, "work", h, cp(), ErrAuth},
		{"header changed (AAD)", key, "family", hMime, cp(), ErrAuth},
		{"inconsistent header", key, "family", hBad, cp(), ErrMalformed},
		{"empty", key, "family", h, nil, ErrChunkSequence},
	} {
		_, err := DecryptClip(c.key, c.ns, c.h, c.chunks)
		if !errors.Is(err, c.want) {
			t.Errorf("%s: got %v, want %v", c.name, err, c.want)
		}
	}
}

func TestClipDecryptorPoisonedAfterError(t *testing.T) {
	h, key, pt := newTestClip(t, 40, 16)
	chunks, _ := EncryptClip(key, "family", h, pt)
	d, _ := NewClipDecryptor(key, "family", h)
	bad := chunks[0]
	bad.Ciphertext = append([]byte(nil), bad.Ciphertext...)
	bad.Ciphertext[0] ^= 1
	if _, err := d.Open(bad); err == nil {
		t.Fatal("tampered chunk accepted")
	}
	if _, err := d.Open(chunks[0]); err == nil {
		t.Fatal("decryptor accepted input after failure")
	}
	if d.Finish() == nil {
		t.Fatal("Finish succeeded after failure")
	}
}

func TestClipEncryptorEnforcesLengths(t *testing.T) {
	h, key, _ := newTestClip(t, 20, 16)
	e, _ := NewClipEncryptor(key, "family", h)
	if _, err := e.Seal(make([]byte, 15)); err == nil {
		t.Fatal("short chunk accepted")
	}
	if _, err := e.Seal(make([]byte, 16)); err != nil {
		t.Fatal(err)
	}
	if _, err := e.Seal(make([]byte, 4)); err != nil {
		t.Fatal(err)
	}
	if _, err := e.Seal(nil); err == nil {
		t.Fatal("extra chunk accepted")
	}
	if _, err := EncryptClip(key, "family", h, make([]byte, 21)); err == nil {
		t.Fatal("size mismatch accepted")
	}
}

func TestValidateKindMime(t *testing.T) {
	ok := [][2]any{{ClipKindText, MimeText}, {ClipKindImage, "image/png"}, {ClipKindImage, "image/webp"},
		{ClipKindText, MimeHTML}, {ClipKindText, MimeMarkdown}, {ClipKindOpaque, MimeOpaque}}
	for _, c := range ok {
		if err := ValidateKindMime(c[0].(uint32), c[1].(string)); err != nil {
			t.Error(err)
		}
	}
	bad := [][2]any{{ClipKindText, "text/plain"}, {ClipKindImage, "image/bmp"}, {uint32(0), MimeText}, {ClipKindText, "image/png"},
		{ClipKindText, "text/html;charset=utf-8"}, {ClipKindText, MimeOpaque}, {ClipKindOpaque, MimeText}, {uint32(4), MimeOpaque}}
	for _, c := range bad {
		if ValidateKindMime(c[0].(uint32), c[1].(string)) == nil {
			t.Errorf("%v accepted", c)
		}
	}
}

func TestConnectLinkRoundTrip(t *testing.T) {
	l := ConnectLink{Host: "clip.home.lan", Port: 7443, Namespace: "family", CertSHA256: bytes.Repeat([]byte{0xa1}, 32)}
	p, err := ParseConnectLink(l.String())
	if err != nil {
		t.Fatal(err)
	}
	if p.String() != l.String() || p.Address() != "clip.home.lan:7443" {
		t.Fatalf("round trip: %s", p.String())
	}
}
