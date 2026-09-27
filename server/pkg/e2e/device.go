package e2e

import (
	"crypto/ecdh"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/base32"
	"fmt"
	"io"
	"strings"
)

// Domain separation labels (§5, §7, §8).
const (
	LabelDevice      = "buffer/v1/device"
	LabelEnvelope    = "buffer/v1/envelope"
	LabelClip        = "buffer/v1/clip"
	FingerprintBytes = 10
	FingerprintSep   = " · " // space, U+00B7 MIDDLE DOT, space
)

// DeviceProofInput returns the HMAC message of §5:
// lp("buffer/v1/device") || lp(ns) || lp(device_id) || lp(public_key).
func DeviceProofInput(ns, deviceID string, publicKey []byte) []byte {
	b := appendLPString(nil, LabelDevice)
	b = appendLPString(b, ns)
	b = appendLPString(b, deviceID)
	return appendLP(b, publicKey)
}

// DeviceProof = HMAC-SHA-256(proof_key, DeviceProofInput(...)) (§5).
func DeviceProof(proofKey []byte, ns, deviceID string, publicKey []byte) []byte {
	m := hmac.New(sha256.New, proofKey)
	m.Write(DeviceProofInput(ns, deviceID, publicKey))
	return m.Sum(nil)
}

// VerifyDeviceProof checks a device proof in constant time. It also rejects
// public keys that are not exactly 32 bytes.
func VerifyDeviceProof(proofKey []byte, ns, deviceID string, publicKey, proof []byte) bool {
	if len(publicKey) != PublicKeySize || len(proof) != ProofSize {
		return false
	}
	return hmac.Equal(DeviceProof(proofKey, ns, deviceID, publicKey), proof)
}

var b32 = base32.StdEncoding.WithPadding(base32.NoPadding)

// Fingerprint returns the human-readable device fingerprint (§6.2):
// base32(SHA-256(public_key)[0:10]) in groups of 4 joined by " · ",
// e.g. "KQ7M · 4ZTD · 9HXA · B2PN".
func Fingerprint(publicKey []byte) string {
	sum := sha256.Sum256(publicKey)
	s := b32.EncodeToString(sum[:FingerprintBytes]) // 16 chars
	return strings.Join([]string{s[0:4], s[4:8], s[8:12], s[12:16]}, FingerprintSep)
}

// GenerateDeviceKey creates a new X25519 key pair from rand (§6.1).
func GenerateDeviceKey(rand io.Reader) (*ecdh.PrivateKey, error) {
	return ecdh.X25519().GenerateKey(rand)
}

// DeviceKeyFromBytes loads an X25519 private key from its 32 raw bytes.
// Any 32-byte string is valid; clamping happens inside X25519 (RFC 7748).
func DeviceKeyFromBytes(priv []byte) (*ecdh.PrivateKey, error) {
	if len(priv) != PrivateKeySize {
		return nil, fmt.Errorf("%w: X25519 private key must be %d bytes", ErrMalformed, PrivateKeySize)
	}
	return ecdh.X25519().NewPrivateKey(priv)
}
