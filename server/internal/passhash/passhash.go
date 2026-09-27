// Package passhash wraps the reference password hashing of pkg/e2e for the
// server: random-salt hashing ("hash-password", config auto-hash), a simple
// password strength estimate and passphrase generation.
package passhash

import (
	"fmt"
	"io"

	"buffer/server/pkg/e2e"
)

// Hash computes the canonical password_hash string
// ($buffer$v1$argon2id$m=..,t=..,p=..$salt$verifier, spec/crypto.md §3.3)
// for password with a fresh 16-byte salt read from rand. The password is
// NFC-normalized by e2e.
func Hash(rand io.Reader, password string, p e2e.Argon2Params) (string, error) {
	if password == "" {
		return "", fmt.Errorf("passhash: empty password")
	}
	if err := p.Validate(); err != nil {
		return "", err
	}
	salt := make([]byte, e2e.SaltSize)
	if _, err := io.ReadFull(rand, salt); err != nil {
		return "", fmt.Errorf("passhash: reading random salt: %w", err)
	}
	h, err := e2e.HashPassword(password, salt, p)
	if err != nil {
		return "", err
	}
	return h.String(), nil
}
