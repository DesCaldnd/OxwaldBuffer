// Package e2e is the reference Go implementation of the Buffer client-side
// cryptography specified normatively in spec/crypto.md. Section numbers in
// comments ("§N") refer to that document.
//
// The package is used by integration tests (pkg/testclient), by the server
// for the password_hash format, and by cmd/gen-testvectors to produce
// testvectors/*.json, which the Dart client must reproduce byte for byte.
//
// The package has no dependency on the generated protobuf code; callers map
// proto messages to the plain structs defined here.
package e2e

import (
	"encoding/binary"
	"errors"
)

// ProtocolVersion is the protocol version described by spec/crypto.md.
const ProtocolVersion = 1

// Sizes in bytes (§2).
const (
	KeySize         = 32 // AES-256 keys, HKDF outputs, master, K_ns
	SaltSize        = 16 // salt_ns
	PublicKeySize   = 32 // X25519 public key
	PrivateKeySize  = 32 // X25519 private key (scalar before clamping)
	ProofSize       = 32 // device_proof (HMAC-SHA-256)
	EnvelopeSalt    = 32 // envelope hkdf_salt
	NonceSize       = 12 // AES-GCM nonce
	TagSize         = 16 // AES-GCM tag
	NoncePrefixSize = 8  // clip nonce_prefix
	VerifierSize    = 32 // SHA-256(auth_secret)
	PwvSize         = 8  // password version
)

// ErrMalformed is wrapped by all input validation errors.
var ErrMalformed = errors.New("e2e: malformed input")

// ErrAuth is returned when an AEAD open or proof check fails.
var ErrAuth = errors.New("e2e: authentication failed")

// LP returns the length-prefixed encoding lp(x) = uint32_be(len(x)) || x (§2.1).
func LP(x []byte) []byte { return appendLP(nil, x) }

func appendLP(dst, x []byte) []byte {
	dst = binary.BigEndian.AppendUint32(dst, uint32(len(x)))
	return append(dst, x...)
}

func appendLPString(dst []byte, s string) []byte { return appendLP(dst, []byte(s)) }

func appendU32(dst []byte, v uint32) []byte { return binary.BigEndian.AppendUint32(dst, v) }

func appendU64(dst []byte, v uint64) []byte { return binary.BigEndian.AppendUint64(dst, v) }
