package token

import (
	"crypto/ed25519"
	"crypto/rand"
	"encoding/base64"
	"errors"
	"strings"
	"testing"
	"time"

	"github.com/golang-jwt/jwt/v5"

	"buffer/server/internal/store"
	"buffer/server/internal/store/memory"
)

type clock struct{ t time.Time }

func (c *clock) now() time.Time { return c.t }

func newSigner(t *testing.T) (*Signer, *clock) {
	_, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	c := &clock{t: time.Unix(1_800_000_000, 0)}
	return NewSigner(priv, c.now), c
}

func TestIssueVerify(t *testing.T) {
	s, c := newSigner(t)
	tok, claims, err := s.Issue("family", "dev", "0011223344556677", "fam", 15*time.Minute)
	if err != nil {
		t.Fatal(err)
	}
	if !claims.ExpiresAt.Equal(c.t.Add(15*time.Minute)) || claims.ID == "" {
		t.Fatalf("claims %+v", claims)
	}
	header, _, _ := strings.Cut(tok, ".")
	h, _ := base64.RawURLEncoding.DecodeString(header)
	if string(h) != `{"alg":"EdDSA","typ":"JWT"}` {
		t.Fatalf("header %s", h)
	}
	got, err := s.Verify(tok)
	if err != nil {
		t.Fatal(err)
	}
	if got.Namespace != "family" || got.DeviceID != "dev" || got.Pwv != "0011223344556677" || got.FamilyID != "fam" ||
		got.ID != claims.ID || !got.IssuedAt.Equal(c.t) || !got.ExpiresAt.Equal(claims.ExpiresAt) {
		t.Fatalf("verified %+v", got)
	}
	tok2, claims2, _ := s.Issue("family", "dev", "0011223344556677", "fam", time.Minute)
	if tok2 == tok || claims2.ID == claims.ID {
		t.Fatal("jti must be unique")
	}
}

func TestVerifyExpired(t *testing.T) {
	s, c := newSigner(t)
	tok, _, _ := s.Issue("a", "d", "p", "f", time.Minute)
	c.t = c.t.Add(time.Minute + time.Second)
	if _, err := s.Verify(tok); !errors.Is(err, ErrExpired) {
		t.Fatalf("expired: %v", err)
	}
}

func TestVerifyInvalid(t *testing.T) {
	s, _ := newSigner(t)
	other, _ := newSigner(t)
	tok, _, _ := other.Issue("a", "d", "p", "f", time.Minute)
	good, _, _ := s.Issue("a", "d", "p", "f", time.Minute)
	parts := strings.Split(good, ".")
	tampered := parts[0] + "." + base64.RawURLEncoding.EncodeToString([]byte(`{"iss":"buffer","sub":"x","ns":"a","exp":9999999999}`)) + "." + parts[2]

	hs := jwt.NewWithClaims(jwt.SigningMethodHS256, jwt.MapClaims{"iss": "buffer", "sub": "d", "ns": "a", "pwv": "p", "fam": "f", "exp": time.Now().Add(time.Hour).Unix()})
	hsTok, _ := hs.SignedString([]byte("secret"))
	none := jwt.NewWithClaims(jwt.SigningMethodNone, jwt.MapClaims{"iss": "buffer", "sub": "d", "exp": time.Now().Add(time.Hour).Unix()})
	noneTok, _ := none.SignedString(jwt.UnsafeAllowNoneSignatureType)

	sign := func(claims jwt.MapClaims) string {
		t := jwt.NewWithClaims(jwt.SigningMethodEdDSA, claims)
		str, err := t.SignedString(s.key)
		if err != nil {
			panic(err)
		}
		return str
	}
	exp := time.Unix(1_800_000_000, 0).Add(time.Hour).Unix()
	cases := map[string]string{
		"garbage":        "not-a-jwt",
		"empty":          "",
		"other key":      tok,
		"tampered":       tampered,
		"hs256":          hsTok,
		"none":           noneTok,
		"wrong issuer":   sign(jwt.MapClaims{"iss": "evil", "sub": "d", "ns": "a", "pwv": "p", "fam": "f", "exp": exp}),
		"no exp":         sign(jwt.MapClaims{"iss": "buffer", "sub": "d", "ns": "a", "pwv": "p", "fam": "f"}),
		"missing ns":     sign(jwt.MapClaims{"iss": "buffer", "sub": "d", "pwv": "p", "fam": "f", "exp": exp}),
		"missing sub":    sign(jwt.MapClaims{"iss": "buffer", "ns": "a", "pwv": "p", "fam": "f", "exp": exp}),
		"missing family": sign(jwt.MapClaims{"iss": "buffer", "sub": "d", "ns": "a", "pwv": "p", "exp": exp}),
	}
	for name, tok := range cases {
		if _, err := s.Verify(tok); !errors.Is(err, ErrInvalid) {
			t.Errorf("%s: got %v", name, err)
		}
	}
}

func newRefresher(t *testing.T) (*Refresher, *clock, store.Store) {
	st := memory.New()
	c := &clock{t: time.Unix(1_800_000_000, 0)}
	return &Refresher{Store: st, Now: c.now, Rand: rand.Reader}, c, st
}

func TestRefreshRotation(t *testing.T) {
	r, c, st := newRefresher(t)
	s1, err := r.NewFamily("ns", "dev", "pwv1", time.Hour)
	if err != nil {
		t.Fatal(err)
	}
	if len(s1.Token) != 43 || s1.FamilyID == "" || !s1.ExpiresAt.Equal(c.t.Add(time.Hour)) {
		t.Fatalf("session %+v", s1)
	}
	if _, err := base64.RawURLEncoding.DecodeString(s1.Token); err != nil {
		t.Fatal(err)
	}
	fam, err := st.GetFamily(s1.FamilyID)
	if err != nil || fam.DeviceID != "dev" || fam.Namespace != "ns" {
		t.Fatalf("family %+v %v", fam, err)
	}
	c.t = c.t.Add(30 * time.Minute)
	s2, old, err := r.Rotate(s1.Token, time.Hour, nil)
	if err != nil {
		t.Fatal(err)
	}
	if s2.FamilyID != s1.FamilyID || s2.Token == s1.Token || !s2.ExpiresAt.Equal(c.t.Add(time.Hour)) || old.Pwv != "pwv1" || old.DeviceID != "dev" {
		t.Fatalf("rotated %+v old %+v", s2, old)
	}
	if s2.Namespace != "ns" || s2.DeviceID != "dev" || s2.Pwv != "pwv1" {
		t.Fatalf("rotated session %+v", s2)
	}
	// Reuse of s1 revokes the family, s2 then fails too.
	_, _, err = r.Rotate(s1.Token, time.Hour, nil)
	var re *ReusedError
	if !errors.Is(err, ErrRefreshReused) || !errors.As(err, &re) || re.FamilyID != s1.FamilyID || re.DeviceID != "dev" || re.Namespace != "ns" {
		t.Fatalf("reuse: %v", err)
	}
	if fam, _ := st.GetFamily(s1.FamilyID); !fam.Revoked {
		t.Fatal("family not revoked")
	}
	if _, _, err := r.Rotate(s2.Token, time.Hour, nil); !errors.Is(err, ErrRefreshInvalid) {
		t.Fatalf("after revoke: %v", err)
	}
}

func TestRefreshInvalid(t *testing.T) {
	r, c, st := newRefresher(t)
	if _, _, err := r.Rotate("unknown", time.Hour, nil); !errors.Is(err, ErrRefreshInvalid) {
		t.Fatalf("unknown: %v", err)
	}
	s, _ := r.NewFamily("ns", "dev", "p", time.Hour)
	c.t = c.t.Add(2 * time.Hour)
	if _, _, err := r.Rotate(s.Token, time.Hour, nil); !errors.Is(err, ErrRefreshInvalid) {
		t.Fatalf("expired: %v", err)
	}
	s, _ = r.NewFamily("ns", "dev", "p", time.Hour)
	st.RevokeFamily(s.FamilyID)
	if _, _, err := r.Rotate(s.Token, time.Hour, nil); !errors.Is(err, ErrRefreshInvalid) {
		t.Fatalf("revoked family: %v", err)
	}
	// A deleted family (janitor) is invalid too.
	s, _ = r.NewFamily("ns", "dev", "p", time.Hour)
	st.DeleteNamespace("ns")
	st.PutRefreshToken(store.RefreshToken{Hash: Hash(s.Token), FamilyID: s.FamilyID, ExpiresAt: c.t.Add(time.Hour)})
	if _, _, err := r.Rotate(s.Token, time.Hour, nil); !errors.Is(err, ErrRefreshInvalid) {
		t.Fatalf("missing family: %v", err)
	}
	if (&ReusedError{FamilyID: "f"}).Error() == "" {
		t.Fatal("error text")
	}
}

func TestRefreshRandFailure(t *testing.T) {
	r, _, _ := newRefresher(t)
	r.Rand = strings.NewReader("short")
	if _, err := r.NewFamily("ns", "dev", "p", time.Hour); err == nil {
		t.Fatal("expected rand error")
	}
}

func TestRefreshCheck(t *testing.T) {
	r, _, _ := newRefresher(t)
	s, _ := r.NewFamily("ns", "dev", "p", time.Hour)
	boom := errors.New("pwv changed")
	var seen store.RefreshToken
	_, _, err := r.Rotate(s.Token, time.Hour, func(old store.RefreshToken) error { seen = old; return boom })
	if !errors.Is(err, boom) || seen.Pwv != "p" {
		t.Fatalf("check: %v %+v", err, seen)
	}
}
