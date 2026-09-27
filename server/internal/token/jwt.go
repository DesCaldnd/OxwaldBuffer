// Package token issues and verifies access tokens (JWT, EdDSA/Ed25519,
// spec/crypto.md §10) and manages rotating refresh token families with
// reuse detection (README §4).
package token

import (
	"crypto/ed25519"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"time"

	"github.com/golang-jwt/jwt/v5"
)

// Issuer is the JWT "iss" claim.
const Issuer = "buffer"

// Errors returned by Verify.
var (
	ErrExpired = errors.New("token: access token expired")
	ErrInvalid = errors.New("token: access token invalid")
)

// Claims of an access token.
type Claims struct {
	Namespace string
	DeviceID  string
	Pwv       string
	FamilyID  string
	ID        string
	IssuedAt  time.Time
	ExpiresAt time.Time
}

type jwtClaims struct {
	NS  string `json:"ns"`
	Pwv string `json:"pwv"`
	// Fam is the refresh family the token was issued for; revoking the
	// family (logout, re-login, reuse) invalidates its access tokens too.
	Fam string `json:"fam"`
	jwt.RegisteredClaims
}

// Signer issues and verifies access tokens.
type Signer struct {
	key ed25519.PrivateKey
	pub ed25519.PublicKey
	now func() time.Time
}

// NewSigner returns a Signer; now defaults to time.Now.
func NewSigner(key ed25519.PrivateKey, now func() time.Time) *Signer {
	if now == nil {
		now = time.Now
	}
	return &Signer{key: key, pub: key.Public().(ed25519.PublicKey), now: now}
}

// Issue signs a new access token valid for ttl.
func (s *Signer) Issue(ns, deviceID, pwv, familyID string, ttl time.Duration) (string, Claims, error) {
	var jti [16]byte
	if _, err := rand.Read(jti[:]); err != nil {
		return "", Claims{}, err
	}
	now := s.now().Truncate(time.Second)
	c := Claims{
		Namespace: ns, DeviceID: deviceID, Pwv: pwv, FamilyID: familyID, ID: hex.EncodeToString(jti[:]),
		IssuedAt: now, ExpiresAt: now.Add(ttl),
	}
	tok := jwt.NewWithClaims(jwt.SigningMethodEdDSA, jwtClaims{
		NS: ns, Pwv: pwv, Fam: familyID,
		RegisteredClaims: jwt.RegisteredClaims{
			Issuer: Issuer, Subject: deviceID, ID: c.ID,
			IssuedAt: jwt.NewNumericDate(c.IssuedAt), ExpiresAt: jwt.NewNumericDate(c.ExpiresAt),
		},
	})
	str, err := tok.SignedString(s.key)
	if err != nil {
		return "", Claims{}, fmt.Errorf("token: signing: %w", err)
	}
	return str, c, nil
}

// Verify checks signature (EdDSA only), issuer and expiry and returns the
// claims. Errors are ErrExpired or ErrInvalid.
func (s *Signer) Verify(tokenString string) (Claims, error) {
	var jc jwtClaims
	_, err := jwt.ParseWithClaims(tokenString, &jc, func(*jwt.Token) (any, error) { return s.pub, nil },
		jwt.WithValidMethods([]string{jwt.SigningMethodEdDSA.Alg()}),
		jwt.WithIssuer(Issuer),
		jwt.WithExpirationRequired(),
		jwt.WithTimeFunc(s.now),
	)
	if err != nil {
		if errors.Is(err, jwt.ErrTokenExpired) {
			return Claims{}, ErrExpired
		}
		return Claims{}, ErrInvalid
	}
	if jc.NS == "" || jc.Subject == "" || jc.Fam == "" {
		return Claims{}, ErrInvalid
	}
	c := Claims{Namespace: jc.NS, DeviceID: jc.Subject, Pwv: jc.Pwv, FamilyID: jc.Fam, ID: jc.ID, ExpiresAt: jc.ExpiresAt.Time}
	if jc.IssuedAt != nil {
		c.IssuedAt = jc.IssuedAt.Time
	}
	return c, nil
}
