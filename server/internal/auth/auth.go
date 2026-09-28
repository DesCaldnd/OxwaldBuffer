// Package auth implements login checks: constant-time verifier comparison,
// deterministic fake salts for unknown namespaces and rate limiting with
// exponential backoff (README §3.2, CONTRACT.md §10).
package auth

import (
	"cmp"
	"crypto/hmac"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/binary"
	"slices"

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

// FakeParamsLabel is the HMAC label that picks fake Argon2 parameters.
const FakeParamsLabel = "buffer/v1/fake-params"

// FakeParams returns Argon2 parameters for a namespace that does not exist:
// one of the distinct parameter sets used by configured namespaces, picked
// deterministically by HMAC(secret, ns), or e2e.DefaultArgon2 if none. A
// fixed default would single out every configured namespace with other
// parameters.
//
// Remaining leak: the fake salt of a name is fixed, so an observer who sees
// the salt of a name change over time (a password change, or a namespace
// added/removed) learns that the name is real.
func FakeParams(secret []byte, ns string, configured []e2e.Argon2Params) e2e.Argon2Params {
	set := map[e2e.Argon2Params]bool{}
	var distinct []e2e.Argon2Params
	for _, p := range configured {
		if !set[p] {
			set[p] = true
			distinct = append(distinct, p)
		}
	}
	if len(distinct) == 0 {
		return e2e.DefaultArgon2
	}
	slices.SortFunc(distinct, func(a, b e2e.Argon2Params) int {
		return cmp.Or(cmp.Compare(a.MemoryKiB, b.MemoryKiB), cmp.Compare(a.Iterations, b.Iterations), cmp.Compare(a.Parallelism, b.Parallelism))
	})
	m := hmac.New(sha256.New, secret)
	m.Write(e2e.LP([]byte(FakeParamsLabel)))
	m.Write(e2e.LP([]byte(ns)))
	return distinct[binary.BigEndian.Uint64(m.Sum(nil))%uint64(len(distinct))]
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
