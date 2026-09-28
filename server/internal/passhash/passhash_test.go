package passhash

import (
	"bytes"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"math"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"buffer/server/pkg/e2e"
)

var fastParams = e2e.Argon2Params{MemoryKiB: 64, Iterations: 1, Parallelism: 1}

func TestHashRoundTrip(t *testing.T) {
	h, err := Hash(rand.Reader, "correct horse battery staple", fastParams)
	if err != nil {
		t.Fatal(err)
	}
	parsed, err := e2e.ParsePasswordHash(h)
	if err != nil {
		t.Fatalf("hash %q does not parse: %v", h, err)
	}
	master, err := e2e.DeriveMaster("correct horse battery staple", parsed.Salt, parsed.Params)
	if err != nil {
		t.Fatal(err)
	}
	if !parsed.VerifyAuthSecret(e2e.AuthSecret(master)) {
		t.Fatal("verifier does not match derived auth_secret")
	}
	h2, err := Hash(rand.Reader, "correct horse battery staple", fastParams)
	if err != nil {
		t.Fatal(err)
	}
	if h == h2 {
		t.Fatal("two hashes with random salts must differ")
	}
}

func TestHashNFC(t *testing.T) {
	zero := bytes.NewReader(make([]byte, 64))
	a, err := Hash(zero, "café", fastParams)
	if err != nil {
		t.Fatal(err)
	}
	zero = bytes.NewReader(make([]byte, 64))
	b, err := Hash(zero, "café", fastParams)
	if err != nil {
		t.Fatal(err)
	}
	if a != b {
		t.Fatal("NFC and NFD inputs must hash identically")
	}
}

func TestHashErrors(t *testing.T) {
	if _, err := Hash(rand.Reader, "", fastParams); err == nil {
		t.Fatal("empty password must fail")
	}
	if _, err := Hash(rand.Reader, "x", e2e.Argon2Params{MemoryKiB: 1, Iterations: 1, Parallelism: 1}); err == nil {
		t.Fatal("invalid params must fail")
	}
	if _, err := Hash(bytes.NewReader(nil), "x", fastParams); err == nil {
		t.Fatal("rand failure must fail")
	}
}

// TestHashMatchesVectors checks Hash against testvectors/password.json by
// feeding the recorded salt as the random source.
func TestHashMatchesVectors(t *testing.T) {
	raw, err := os.ReadFile(filepath.Join("..", "..", "..", "testvectors", "password.json"))
	if err != nil {
		t.Skip("testvectors not available:", err)
	}
	var file struct {
		Vectors []struct {
			Name         string           `json:"name"`
			Password     string           `json:"password"`
			SaltHex      string           `json:"salt_hex"`
			Argon2       e2e.Argon2Params `json:"argon2"`
			PasswordHash string           `json:"password_hash"`
			Slow         bool             `json:"slow"`
		} `json:"vectors"`
	}
	if err := json.Unmarshal(raw, &file); err != nil {
		t.Fatal(err)
	}
	n := 0
	for _, v := range file.Vectors {
		if v.Slow || v.PasswordHash == "" {
			continue
		}
		salt := mustHex(t, v.SaltHex)
		got, err := Hash(bytes.NewReader(salt), v.Password, v.Argon2)
		if err != nil {
			t.Fatalf("%s: %v", v.Name, err)
		}
		if got != v.PasswordHash {
			t.Fatalf("%s: got %s want %s", v.Name, got, v.PasswordHash)
		}
		n++
	}
	if n == 0 {
		t.Fatal("no vectors checked")
	}
}

func TestStrength(t *testing.T) {
	cases := []struct {
		pw   string
		weak bool
	}{
		{"", true},
		{"short", true},
		{"password1234", true},     // dictionary-based
		{"aaaaaaaaaaaaaaaa", true}, // repeated character
		{"123456789012", true},     // digits only / sequence
		{"qwertyuiopas", true},     // keyboard run
		{"Tr0ub4dor&3xyz", false},  // long and mixed
		{"coral-tiger-lamp-orbit-other", false},
		{"coral-tiger-lamp-orbit-velvet", true},  // README example
		{"Coral-Tiger-Lamp-Orbit-Velvet", true},  // README example
		{"change-me-to-a-long-passphrase", true}, // config.example.json
		{"please-CHANGEME-violet-harbor", true},  // placeholder
		{"xchange-mex-violet-harbor-deck", true}, // placeholder
		{"абвгдежзийкл", false},                  // 12 code points, non-ASCII
	}
	for _, c := range cases {
		r := Strength(c.pw)
		if r.Weak != c.weak {
			t.Errorf("Strength(%q).Weak = %v, want %v (reasons %v)", c.pw, r.Weak, c.weak, r.Reasons)
		}
		if r.Weak && len(r.Reasons) == 0 {
			t.Errorf("Strength(%q): weak without reasons", c.pw)
		}
	}
}

func TestWordlist(t *testing.T) {
	w := Words()
	if len(w) != 7776 {
		t.Fatalf("wordlist has %d words, want 7776", len(w))
	}
	seen := map[string]bool{}
	for _, x := range w {
		if x == "" || strings.ContainsAny(x, " -\t\r") || seen[x] {
			t.Fatalf("bad or duplicate word %q", x)
		}
		seen[x] = true
	}
}

func TestGeneratePassphrase(t *testing.T) {
	p, bits, err := GeneratePassphrase(rand.Reader, 6)
	if err != nil {
		t.Fatal(err)
	}
	parts := strings.Split(p, "-")
	if len(parts) != 6 {
		t.Fatalf("passphrase %q: %d words", p, len(parts))
	}
	want := 6 * math.Log2(7776)
	if math.Abs(bits-want) > 1e-9 || bits < 77 {
		t.Fatalf("entropy %v, want %v", bits, want)
	}
	if Strength(p).Weak {
		t.Fatalf("generated passphrase considered weak: %v", Strength(p).Reasons)
	}
	q, _, _ := GeneratePassphrase(rand.Reader, 6)
	if p == q {
		t.Fatal("two passphrases equal")
	}
	if _, _, err := GeneratePassphrase(rand.Reader, 0); err == nil {
		t.Fatal("0 words must fail")
	}
	if _, _, err := GeneratePassphrase(bytes.NewReader(nil), 6); err == nil {
		t.Fatal("rand failure must fail")
	}
}

func TestGeneratePassphraseUniform(t *testing.T) {
	// Deterministic source: all-zero bytes map to the first word.
	p, _, err := GeneratePassphrase(bytes.NewReader(make([]byte, 64)), 3)
	if err != nil {
		t.Fatal(err)
	}
	if p != "abacus-abacus-abacus" {
		t.Fatalf("got %q", p)
	}
}

func mustHex(t *testing.T, s string) []byte {
	t.Helper()
	b, err := hex.DecodeString(s)
	if err != nil {
		t.Fatal(err)
	}
	return b
}
