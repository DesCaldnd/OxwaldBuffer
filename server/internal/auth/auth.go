// Package auth implements login checks: constant-time verifier comparison,
// deterministic fake salts for unknown namespaces and rate limiting with
// exponential backoff (README §3.2, CONTRACT.md §10).
package auth

import (
	"crypto/hmac"
	"crypto/sha256"
	"crypto/subtle"

	"buffer/server/pkg/e2e"
)

// FakeSaltLabel is the HMAC label of fake salts (spec §4).
const FakeSaltLabel = "buffer/v1/fake-salt"

// FakeSalt = HMAC(secret, lp("buffer/v1/fake-salt") || lp(ns))[0:16]: a
// stable salt for namespaces that do not exist, so GetNamespaceParams does
// not reveal which namespaces exist.
func FakeSalt(secret []byte, ns string) []byte {
	m := hmac.New(sha256.New, secret)
	m.Write(e2e.LP([]byte(FakeSaltLabel)))
	m.Write(e2e.LP([]byte(ns)))
	return m.Sum(nil)[:e2e.SaltSize]
}

// dummyVerifier is compared against when the namespace is unknown, so both
// paths do the same work.
var dummyVerifier = make([]byte, e2e.VerifierSize)

// CheckSecret reports whether SHA-256(authSecret) equals the verifier of h
// using a constant-time comparison. h == nil (unknown namespace) always
// fails after doing the same amount of work.
func CheckSecret(h *e2e.PasswordHash, authSecret []byte) bool {
	want := dummyVerifier
	if h != nil {
		want = h.Verifier
	}
	got := sha256.Sum256(authSecret)
	ok := subtle.ConstantTimeCompare(got[:], want) == 1
	return ok && h != nil && len(authSecret) == e2e.KeySize
}
