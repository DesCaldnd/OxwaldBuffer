package token

import (
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"time"

	"buffer/server/internal/store"
)

// Refresh errors.
var (
	// ErrRefreshInvalid: unknown, expired or revoked refresh token.
	ErrRefreshInvalid = errors.New("token: refresh token invalid")
	// ErrRefreshReused: an already used token was presented; its family has
	// been revoked. The concrete error is *ReusedError.
	ErrRefreshReused = errors.New("token: refresh token reused")
)

// ReusedError identifies the family revoked because of token reuse.
type ReusedError struct {
	FamilyID  string
	Namespace string
	DeviceID  string
}

func (e *ReusedError) Error() string {
	return fmt.Sprintf("%v (family %s revoked)", ErrRefreshReused, e.FamilyID)
}
func (e *ReusedError) Unwrap() error { return ErrRefreshReused }

// Session is a freshly issued refresh token.
type Session struct {
	Token     string // 32 random bytes, base64url without padding
	FamilyID  string
	Namespace string
	DeviceID  string
	Pwv       string
	ExpiresAt time.Time
}

// Refresher manages refresh token families.
type Refresher struct {
	Store store.Store
	Now   func() time.Time
	Rand  io.Reader
}

// Hash returns the stored form of a refresh token: hex(SHA-256(token)).
func Hash(token string) string {
	s := sha256.Sum256([]byte(token))
	return hex.EncodeToString(s[:])
}

func (r *Refresher) random(n int) ([]byte, error) {
	b := make([]byte, n)
	if _, err := io.ReadFull(r.Rand, b); err != nil {
		return nil, fmt.Errorf("token: reading randomness: %w", err)
	}
	return b, nil
}

func (r *Refresher) issue(familyID, ns, deviceID, pwv string, ttl time.Duration) (Session, error) {
	raw, err := r.random(32)
	if err != nil {
		return Session{}, err
	}
	now := r.Now()
	s := Session{
		Token: base64.RawURLEncoding.EncodeToString(raw), FamilyID: familyID,
		Namespace: ns, DeviceID: deviceID, Pwv: pwv, ExpiresAt: now.Add(ttl),
	}
	err = r.Store.PutRefreshToken(store.RefreshToken{
		Hash: Hash(s.Token), FamilyID: familyID, Namespace: ns, DeviceID: deviceID, Pwv: pwv,
		CreatedAt: now, ExpiresAt: s.ExpiresAt,
	})
	return s, err
}

// NewFamily starts a new family (login) and returns its first token.
func (r *Refresher) NewFamily(ns, deviceID, pwv string, ttl time.Duration) (Session, error) {
	id, err := r.random(16)
	if err != nil {
		return Session{}, err
	}
	f := store.Family{ID: hex.EncodeToString(id), Namespace: ns, DeviceID: deviceID, CreatedAt: r.Now()}
	if err := r.Store.CreateFamily(f); err != nil {
		return Session{}, err
	}
	return r.issue(f.ID, ns, deviceID, pwv, ttl)
}

// Rotate consumes token and issues the next token of its family (sliding
// expiry ttl). check (optional) is called with the consumed token record
// before a new token is issued; its error is returned as is. Presenting a
// used token revokes the family and returns *ReusedError.
func (r *Refresher) Rotate(token string, ttl time.Duration, check func(store.RefreshToken) error) (Session, store.RefreshToken, error) {
	old, err := r.Store.UseRefreshToken(Hash(token))
	if errors.Is(err, store.ErrNotFound) {
		return Session{}, old, ErrRefreshInvalid
	}
	if err != nil {
		return Session{}, old, err
	}
	fam, err := r.Store.GetFamily(old.FamilyID)
	if errors.Is(err, store.ErrNotFound) || (err == nil && fam.Revoked) {
		return Session{}, old, ErrRefreshInvalid
	}
	if err != nil {
		return Session{}, old, err
	}
	if old.Used {
		if err := r.Store.RevokeFamily(fam.ID); err != nil {
			return Session{}, old, err
		}
		return Session{}, old, &ReusedError{FamilyID: fam.ID, Namespace: fam.Namespace, DeviceID: fam.DeviceID}
	}
	if !r.Now().Before(old.ExpiresAt) {
		return Session{}, old, ErrRefreshInvalid
	}
	if check != nil {
		if err := check(old); err != nil {
			return Session{}, old, err
		}
	}
	s, err := r.issue(fam.ID, old.Namespace, old.DeviceID, old.Pwv, ttl)
	return s, old, err
}
