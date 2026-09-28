package e2e

import (
	"bytes"
	"encoding/hex"
	"encoding/json"
	"io"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// These tests consume testvectors/*.json exactly like an independent
// implementation would (only through the JSON), so they also validate that
// the files are self-contained.

// argonV is Argon2Params without JSON tags (see load).
type argonV struct{ MemoryKiB, Iterations, Parallelism uint32 }

func load(t *testing.T, name string, v any) {
	t.Helper()
	b, err := os.ReadFile(filepath.Join("..", "..", "..", "testvectors", name))
	if err != nil {
		t.Fatal(err)
	}
	// Keys are snake_case; strip underscores so Go's case-insensitive field
	// matching maps e.g. "cert_sha256_hex" onto CertSHA256Hex.
	var raw any
	if err := json.Unmarshal(b, &raw); err != nil {
		t.Fatal(err)
	}
	b, _ = json.Marshal(stripUnderscores(raw))
	if err := json.Unmarshal(b, v); err != nil {
		t.Fatal(err)
	}
}

func stripUnderscores(v any) any {
	switch x := v.(type) {
	case map[string]any:
		out := map[string]any{}
		for k, val := range x {
			out[strings.ReplaceAll(k, "_", "")] = stripUnderscores(val)
		}
		return out
	case []any:
		for i := range x {
			x[i] = stripUnderscores(x[i])
		}
	}
	return v
}

func uh(t *testing.T, s string) []byte {
	t.Helper()
	b, err := hex.DecodeString(s)
	if err != nil {
		t.Fatal(err)
	}
	return b
}

func eqHex(t *testing.T, what string, got []byte, want string) {
	t.Helper()
	if hex.EncodeToString(got) != want {
		t.Errorf("%s: got %x want %s", what, got, want)
	}
}

func TestVectorsPassword(t *testing.T) {
	var f struct {
		Vectors []struct {
			Name, Password, PasswordNFCUTF8Hex, SaltHex        string
			Argon2                                             argonV
			Slow                                               bool
			MasterHex, AuthSecretHex, ProofKeyHex, VerifierHex string
			PasswordHash, PwvHex                               string
		}
	}
	load(t, "password.json", &f)
	for _, v := range f.Vectors {
		if v.Slow && testing.Short() {
			continue
		}
		m, err := DeriveMaster(v.Password, uh(t, v.SaltHex), Argon2Params(v.Argon2))
		if err != nil {
			t.Fatal(v.Name, err)
		}
		eqHex(t, v.Name+" master", m, v.MasterHex)
		eqHex(t, v.Name+" auth", AuthSecret(m), v.AuthSecretHex)
		eqHex(t, v.Name+" proof", ProofKey(m), v.ProofKeyHex)
		eqHex(t, v.Name+" verifier", Verifier(AuthSecret(m)), v.VerifierHex)
		ph, err := ParsePasswordHash(v.PasswordHash)
		if err != nil || !ph.VerifyAuthSecret(AuthSecret(m)) {
			t.Errorf("%s: password_hash %v", v.Name, err)
		}
		eqHex(t, v.Name+" pwv", PasswordVersion(v.PasswordHash), v.PwvHex)
	}
	if len(f.Vectors) == 0 {
		t.Fatal("no vectors")
	}
}

func TestVectorsPasswordHashParse(t *testing.T) {
	var f struct {
		Valid []struct {
			Name, Input, SaltHex, VerifierHex, PwvHex string
			Argon2                                    argonV
		}
		Invalid []struct{ Name, Input string }
	}
	load(t, "password_hash_parse.json", &f)
	for _, v := range f.Valid {
		h, err := ParsePasswordHash(v.Input)
		if err != nil {
			t.Errorf("%s: %v", v.Name, err)
			continue
		}
		if h.Params != Argon2Params(v.Argon2) || hex.EncodeToString(h.Salt) != v.SaltHex || hex.EncodeToString(h.Verifier) != v.VerifierHex || h.String() != v.Input {
			t.Errorf("%s: parsed %+v", v.Name, h)
		}
	}
	for _, v := range f.Invalid {
		if _, err := ParsePasswordHash(v.Input); err == nil {
			t.Errorf("%s accepted", v.Name)
		}
	}
}

func TestVectorsDeviceProof(t *testing.T) {
	var f struct {
		Vectors, Negative []struct {
			Name, ProofKeyHex, Namespace, DeviceID, PublicKeyHex, InputHex, ProofHex string
			Valid                                                                    bool
		}
	}
	load(t, "device_proof.json", &f)
	for _, v := range f.Vectors {
		pub := uh(t, v.PublicKeyHex)
		eqHex(t, v.Name+" input", DeviceProofInput(v.Namespace, v.DeviceID, pub), v.InputHex)
		eqHex(t, v.Name+" proof", DeviceProof(uh(t, v.ProofKeyHex), v.Namespace, v.DeviceID, pub), v.ProofHex)
	}
	for _, v := range f.Negative {
		if VerifyDeviceProof(uh(t, v.ProofKeyHex), v.Namespace, v.DeviceID, uh(t, v.PublicKeyHex), uh(t, v.ProofHex)) {
			t.Errorf("%s verified", v.Name)
		}
	}
}

func TestVectorsFingerprint(t *testing.T) {
	var f struct {
		Device      []struct{ PublicKeyHex, SHA256Hex, Fingerprint string }
		Certificate []struct{ DerHex, SHA256Hex, Display string }
	}
	load(t, "fingerprint.json", &f)
	for _, v := range f.Device {
		if got := Fingerprint(uh(t, v.PublicKeyHex)); got != v.Fingerprint {
			t.Errorf("fingerprint %q want %q", got, v.Fingerprint)
		}
	}
	for _, v := range f.Certificate {
		sum := CertFingerprint(uh(t, v.DerHex))
		eqHex(t, "cert sha", sum, v.SHA256Hex)
		if FormatCertFingerprint(sum) != v.Display {
			t.Errorf("display %q", FormatCertFingerprint(sum))
		}
	}
}

type envJSON struct {
	Name, Namespace                                string
	Epoch                                          uint32
	SenderDeviceID, RecipientDeviceID              string
	SenderPrivateHex, SenderPublicHex              string
	RecipientPrivateHex, RecipientPublicHex        string
	SharedSecretHex, KNsHex, HKDFSaltHex, NonceHex string
	ContextHex, WrapKeyHex, CiphertextHex, Error   string
}

func TestVectorsEnvelope(t *testing.T) {
	var f struct{ Vectors, Negative []envJSON }
	load(t, "envelope.json", &f)
	for _, v := range f.Vectors {
		s, _ := DeviceKeyFromBytes(uh(t, v.SenderPrivateHex))
		r, _ := DeviceKeyFromBytes(uh(t, v.RecipientPrivateHex))
		eqHex(t, v.Name+" sender pub", s.PublicKey().Bytes(), v.SenderPublicHex)
		eqHex(t, v.Name+" recipient pub", r.PublicKey().Bytes(), v.RecipientPublicHex)
		shared, _ := s.ECDH(r.PublicKey())
		eqHex(t, v.Name+" shared", shared, v.SharedSecretHex)
		ctx := EnvelopeContext(v.Namespace, v.Epoch, v.SenderDeviceID, v.RecipientDeviceID, s.PublicKey().Bytes(), r.PublicKey().Bytes())
		eqHex(t, v.Name+" context", ctx, v.ContextHex)
		wk, _ := HKDF32(shared, uh(t, v.HKDFSaltHex), ctx)
		eqHex(t, v.Name+" wrap key", wk, v.WrapKeyHex)
		env, err := WrapKeyWith(uh(t, v.KNsHex), v.Namespace, v.Epoch, v.SenderDeviceID, s, v.RecipientDeviceID, r.PublicKey().Bytes(), uh(t, v.HKDFSaltHex), uh(t, v.NonceHex))
		if err != nil {
			t.Fatal(err)
		}
		eqHex(t, v.Name+" ciphertext", env.Ciphertext, v.CiphertextHex)
		k, err := UnwrapKey(env, v.Namespace, r, s.PublicKey().Bytes())
		if err != nil || hex.EncodeToString(k) != v.KNsHex {
			t.Errorf("%s: unwrap %v", v.Name, err)
		}
	}
	for _, v := range f.Negative {
		r, _ := DeviceKeyFromBytes(uh(t, v.RecipientPrivateHex))
		env := Envelope{v.Epoch, v.SenderDeviceID, v.RecipientDeviceID, uh(t, v.HKDFSaltHex), uh(t, v.NonceHex), uh(t, v.CiphertextHex)}
		if _, err := UnwrapKey(env, v.Namespace, r, uh(t, v.SenderPublicHex)); err == nil {
			t.Errorf("%s: unwrapped", v.Name)
		}
	}
}

type clipVec struct {
	Name, KeyHex, Namespace string
	Header                  struct {
		ClipID           string
		Epoch            uint32
		SenderDeviceID   string
		Kind             uint32
		Mime             string
		PlaintextSize    uint64
		ChunkSize        uint32
		ChunkCount       uint32
		NoncePrefixHex   string
		CreatedAtSeconds int64
		CreatedAtNanos   int32
		// v1.2 (clip_sensitive.json); absent in clip.json.
		SensitiveTTLSeconds uint32
	}
	PlaintextHex       string
	CanonicalHeaderHex string
	AADBaseHex         string
	Chunks             []struct {
		Index         uint32
		IsLast        bool
		NonceHex      string
		AADHex        string
		CiphertextHex string
	}
	Error string
}

func (c clipVec) header(t *testing.T) ClipHeader {
	h := c.Header
	return ClipHeader{h.ClipID, h.Epoch, h.SenderDeviceID, h.Kind, h.Mime, h.PlaintextSize, h.ChunkSize, h.ChunkCount,
		uh(t, h.NoncePrefixHex), h.CreatedAtSeconds, h.CreatedAtNanos, h.SensitiveTTLSeconds}
}

func (c clipVec) chunks(t *testing.T) []Chunk {
	var out []Chunk
	for _, ch := range c.Chunks {
		out = append(out, Chunk{ch.Index, ch.IsLast, uh(t, ch.CiphertextHex)})
	}
	return out
}

func TestVectorsClip(t *testing.T) {
	for _, name := range []string{"clip.json", "clip_sensitive.json"} {
		t.Run(name, func(t *testing.T) { testClipVectors(t, name) })
	}
}

func testClipVectors(t *testing.T, file string) {
	var f struct{ Vectors, Negative []clipVec }
	load(t, file, &f)
	if len(f.Vectors) == 0 || len(f.Negative) == 0 {
		t.Fatalf("%s: no vectors", file)
	}
	for _, v := range f.Vectors {
		h := v.header(t)
		key := uh(t, v.KeyHex)
		eqHex(t, v.Name+" canonical", CanonicalHeader(v.Namespace, h), v.CanonicalHeaderHex)
		aad := AADBase(v.Namespace, h)
		eqHex(t, v.Name+" aad_base", aad, v.AADBaseHex)
		for _, ch := range v.Chunks {
			eqHex(t, v.Name+" nonce", ChunkNonce(h.NoncePrefix, ch.Index), ch.NonceHex)
			eqHex(t, v.Name+" aad", ChunkAAD(aad, ch.Index, ch.IsLast), ch.AADHex)
		}
		chunks, err := EncryptClip(key, v.Namespace, h, uh(t, v.PlaintextHex))
		if err != nil {
			t.Fatal(err)
		}
		for i, ch := range chunks {
			eqHex(t, v.Name+" chunk", ch.Ciphertext, v.Chunks[i].CiphertextHex)
		}
		pt, err := DecryptClip(key, v.Namespace, h, v.chunks(t))
		if err != nil || !bytes.Equal(pt, uh(t, v.PlaintextHex)) {
			t.Errorf("%s: decrypt %v", v.Name, err)
		}
	}
	for _, v := range f.Negative {
		if _, err := DecryptClip(uh(t, v.KeyHex), v.Namespace, v.header(t), v.chunks(t)); err == nil {
			t.Errorf("%s: decrypted", v.Name)
		}
	}
}

func TestVectorsConnectLink(t *testing.T) {
	var f struct {
		Valid []struct {
			Input, Host   string
			Port          uint16
			Namespace     string
			CertSHA256Hex *string
			Address       string
			Canonical     string
		}
		Invalid []struct{ Name, Input string }
	}
	load(t, "connect_link.json", &f)
	for _, v := range f.Valid {
		l, err := ParseConnectLink(v.Input)
		if err != nil {
			t.Errorf("%q: %v", v.Input, err)
			continue
		}
		if l.Host != v.Host || l.Port != v.Port || l.Namespace != v.Namespace || l.Address() != v.Address || l.String() != v.Canonical {
			t.Errorf("%q parsed as %+v", v.Input, l)
		}
		if (v.CertSHA256Hex == nil) != (l.CertSHA256 == nil) || (v.CertSHA256Hex != nil && hex.EncodeToString(l.CertSHA256) != *v.CertSHA256Hex) {
			t.Errorf("%q fp mismatch", v.Input)
		}
	}
	for _, v := range f.Invalid {
		if _, err := ParseConnectLink(v.Input); err == nil {
			t.Errorf("%s accepted", v.Name)
		}
	}
}

type fileVec struct {
	Name, KeyHex, Namespace string
	Header                  struct {
		FileID           string
		Epoch            uint32
		SenderDeviceID   string
		PlaintextSize    uint64
		ChunkSize        uint32
		ChunkCount       uint32
		NoncePrefixHex   string
		CreatedAtSeconds int64
		CreatedAtNanos   int32
		MetaNonceHex     string
		EncryptedMetaHex string
	}
	Meta *struct {
		Name, Mime string
		MtimeMs    uint64
	}
	MetaPlaintextHex, MetaAADHex, PlaintextHex, CanonicalHeaderHex, AADBaseHex string
	FromChunk                                                                  uint32
	ResumePlaintextHex                                                         string
	Chunks                                                                     []struct {
		Index                           uint32
		IsLast                          bool
		NonceHex, AADHex, CiphertextHex string
	}
	Target string
}

func (v fileVec) header(t *testing.T) FileHeader {
	h := v.Header
	return FileHeader{h.FileID, h.Epoch, h.SenderDeviceID, h.PlaintextSize, h.ChunkSize, h.ChunkCount,
		uh(t, h.NoncePrefixHex), h.CreatedAtSeconds, h.CreatedAtNanos, uh(t, h.MetaNonceHex), uh(t, h.EncryptedMetaHex)}
}

func (v fileVec) chunks(t *testing.T, from uint32) []Chunk {
	var out []Chunk
	for _, ch := range v.Chunks {
		if ch.Index >= from {
			out = append(out, Chunk{ch.Index, ch.IsLast, uh(t, ch.CiphertextHex)})
		}
	}
	return out
}

func TestVectorsFile(t *testing.T) {
	var f struct {
		Vectors, Negative []fileVec
		MetaDecodeInvalid []struct{ Name, MetaPlaintextHex string }
		Sanitize          []struct{ Input, Output string }
		Collision         []struct {
			Input  string
			N      int
			Output string
		}
	}
	load(t, "file.json", &f)
	if len(f.Vectors) == 0 || len(f.Negative) == 0 || len(f.Sanitize) == 0 || len(f.Collision) == 0 || len(f.MetaDecodeInvalid) == 0 {
		t.Fatal("file.json incomplete")
	}
	for _, v := range f.Vectors {
		h, key := v.header(t), uh(t, v.KeyHex)
		eqHex(t, v.Name+" canonical", CanonicalFileHeader(v.Namespace, h), v.CanonicalHeaderHex)
		aad := FileAADBase(v.Namespace, h)
		eqHex(t, v.Name+" aad_base", aad, v.AADBaseHex)
		eqHex(t, v.Name+" meta aad", FileMetaAAD(aad), v.MetaAADHex)
		m := FileMeta{v.Meta.Name, v.Meta.Mime, v.Meta.MtimeMs}
		enc, err := EncodeFileMeta(m)
		if err != nil {
			t.Fatal(err)
		}
		eqHex(t, v.Name+" meta plaintext", enc, v.MetaPlaintextHex)
		ct, err := SealFileMeta(key, v.Namespace, h, h.MetaNonce, m)
		if err != nil {
			t.Fatal(err)
		}
		eqHex(t, v.Name+" encrypted_meta", ct, v.Header.EncryptedMetaHex)
		if got, err := DecryptFileMeta(key, v.Namespace, h); err != nil || got != m {
			t.Errorf("%s: meta %+v %v", v.Name, got, err)
		}
		var i int
		if err := EncryptFile(key, v.Namespace, h, bytes.NewReader(uh(t, v.PlaintextHex)), func(c Chunk) error {
			eqHex(t, v.Name+" chunk", c.Ciphertext, v.Chunks[i].CiphertextHex)
			eqHex(t, v.Name+" nonce", ChunkNonce(h.NoncePrefix, c.Index), v.Chunks[i].NonceHex)
			eqHex(t, v.Name+" aad", ChunkAAD(aad, c.Index, c.IsLast), v.Chunks[i].AADHex)
			i++
			return nil
		}); err != nil {
			t.Fatal(err)
		}
		var out bytes.Buffer
		if _, err := DecryptFile(key, v.Namespace, h, 0, source(v.chunks(t, 0)), &out); err != nil {
			t.Errorf("%s: %v", v.Name, err)
		}
		eqHex(t, v.Name+" plaintext", out.Bytes(), v.PlaintextHex)
		out.Reset()
		if _, err := DecryptFile(key, v.Namespace, h, v.FromChunk, source(v.chunks(t, v.FromChunk)), &out); err != nil {
			t.Errorf("%s resume: %v", v.Name, err)
		}
		eqHex(t, v.Name+" resume plaintext", out.Bytes(), v.ResumePlaintextHex)
	}
	for _, v := range f.Negative {
		h, key := v.header(t), uh(t, v.KeyHex)
		var err error
		if v.Target == "meta" {
			_, err = DecryptFileMeta(key, v.Namespace, h)
		} else {
			var cs []Chunk
			for _, ch := range v.Chunks {
				cs = append(cs, Chunk{ch.Index, ch.IsLast, uh(t, ch.CiphertextHex)})
			}
			_, err = DecryptFile(key, v.Namespace, h, v.FromChunk, source(cs), io.Discard)
		}
		if err == nil {
			t.Errorf("%s: accepted", v.Name)
		}
	}
	for _, c := range f.MetaDecodeInvalid {
		if _, err := DecodeFileMeta(uh(t, c.MetaPlaintextHex)); err == nil {
			t.Errorf("%s: decoded", c.Name)
		}
	}
	for _, c := range f.Sanitize {
		if got := SanitizeFileName(c.Input); got != c.Output {
			t.Errorf("sanitize %q = %q, want %q", c.Input, got, c.Output)
		}
	}
	for _, c := range f.Collision {
		if got := FileNameWithSuffix(c.Input, c.N); got != c.Output {
			t.Errorf("collision %q %d = %q, want %q", c.Input, c.N, got, c.Output)
		}
	}
}
