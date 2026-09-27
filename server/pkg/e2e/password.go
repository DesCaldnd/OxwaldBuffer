package e2e

import (
	"crypto/hkdf"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"fmt"
	"regexp"
	"strconv"

	"golang.org/x/crypto/argon2"
	"golang.org/x/text/unicode/norm"
)

// HKDF info strings (§4).
const (
	InfoAuth        = "buffer/v1/auth"
	InfoDeviceProof = "buffer/v1/device-proof"
)

// Argon2 parameter bounds accepted by the protocol (§3.2).
const (
	MinArgon2MemoryKiB  = 8
	MaxArgon2MemoryKiB  = 4 * 1024 * 1024 // 4 GiB
	MinArgon2Iterations = 1
	MaxArgon2Iterations = 1000
)

// Argon2Params are the Argon2id cost parameters (§3).
type Argon2Params struct {
	MemoryKiB   uint32 `json:"memory_kib"`
	Iterations  uint32 `json:"iterations"`
	Parallelism uint32 `json:"parallelism"`
}

// DefaultArgon2 are the default parameters (m=64 MiB, t=3, p=1).
var DefaultArgon2 = Argon2Params{MemoryKiB: 65536, Iterations: 3, Parallelism: 1}

// Validate checks the protocol bounds of §3.2.
func (p Argon2Params) Validate() error {
	switch {
	case p.MemoryKiB < MinArgon2MemoryKiB || p.MemoryKiB > MaxArgon2MemoryKiB:
		return fmt.Errorf("%w: argon2 memory_kib %d out of range [%d, %d]", ErrMalformed, p.MemoryKiB, MinArgon2MemoryKiB, MaxArgon2MemoryKiB)
	case p.Iterations < MinArgon2Iterations || p.Iterations > MaxArgon2Iterations:
		return fmt.Errorf("%w: argon2 iterations %d out of range [%d, %d]", ErrMalformed, p.Iterations, MinArgon2Iterations, MaxArgon2Iterations)
	case p.Parallelism != 1:
		return fmt.Errorf("%w: argon2 parallelism must be 1, got %d", ErrMalformed, p.Parallelism)
	}
	return nil
}

// NormalizePassword returns the password bytes fed to Argon2id: the UTF-8
// encoding of the Unicode NFC normalization of the password, with no trimming
// or other changes (§3.1).
func NormalizePassword(password string) []byte {
	return []byte(norm.NFC.String(password))
}

// DeriveMaster computes master = Argon2id(NFC(password), salt, params), 32 bytes (§3).
func DeriveMaster(password string, salt []byte, p Argon2Params) ([]byte, error) {
	if password == "" {
		return nil, fmt.Errorf("%w: empty password", ErrMalformed)
	}
	if len(salt) != SaltSize {
		return nil, fmt.Errorf("%w: salt must be %d bytes, got %d", ErrMalformed, SaltSize, len(salt))
	}
	if err := p.Validate(); err != nil {
		return nil, err
	}
	return argon2.IDKey(NormalizePassword(password), salt, p.Iterations, p.MemoryKiB, uint8(p.Parallelism), KeySize), nil
}

// HKDF32 = HKDF-SHA-256(ikm, salt, info, L=32) (RFC 5869).
func HKDF32(ikm, salt, info []byte) ([]byte, error) {
	return hkdf.Key(sha256.New, ikm, salt, string(info), KeySize)
}

func hkdf32(ikm, salt []byte, info string) []byte {
	out, err := hkdf.Key(sha256.New, ikm, salt, info, KeySize)
	if err != nil { // only possible for absurd output lengths
		panic(err)
	}
	return out
}

// zeroSalt is the HKDF salt used for auth_secret and proof_key (§4):
// 32 zero bytes (equivalent to an absent salt per RFC 5869).
var zeroSalt = make([]byte, 32)

// AuthSecret = HKDF-SHA-256(ikm=master, salt=0^32, info="buffer/v1/auth", L=32) (§4).
func AuthSecret(master []byte) []byte { return hkdf32(master, zeroSalt, InfoAuth) }

// ProofKey = HKDF-SHA-256(ikm=master, salt=0^32, info="buffer/v1/device-proof", L=32) (§4).
func ProofKey(master []byte) []byte { return hkdf32(master, zeroSalt, InfoDeviceProof) }

// Verifier = SHA-256(auth_secret) (§4).
func Verifier(authSecret []byte) []byte {
	s := sha256.Sum256(authSecret)
	return s[:]
}

// PasswordHash is the parsed form of
// "$buffer$v1$argon2id$m=<m>,t=<t>,p=<p>$<salt>$<verifier>" (§3.3).
type PasswordHash struct {
	Params   Argon2Params
	Salt     []byte // 16 bytes
	Verifier []byte // 32 bytes
}

var b64 = base64.RawStdEncoding.Strict()

var passwordHashRe = regexp.MustCompile(`^\$buffer\$v1\$argon2id\$m=([1-9][0-9]{0,9}),t=([1-9][0-9]{0,9}),p=([1-9][0-9]{0,9})\$([A-Za-z0-9+/]{22})\$([A-Za-z0-9+/]{43})$`)

// String formats the hash in its canonical string form.
func (h PasswordHash) String() string {
	return fmt.Sprintf("$buffer$v1$argon2id$m=%d,t=%d,p=%d$%s$%s",
		h.Params.MemoryKiB, h.Params.Iterations, h.Params.Parallelism,
		b64.EncodeToString(h.Salt), b64.EncodeToString(h.Verifier))
}

// ParsePasswordHash parses and validates a password_hash string (§3.3).
func ParsePasswordHash(s string) (PasswordHash, error) {
	m := passwordHashRe.FindStringSubmatch(s)
	if m == nil {
		return PasswordHash{}, fmt.Errorf("%w: password_hash does not match $buffer$v1$argon2id$m=..,t=..,p=..$<salt>$<verifier>", ErrMalformed)
	}
	var nums [3]uint32
	for i := range 3 {
		v, err := strconv.ParseUint(m[i+1], 10, 32)
		if err != nil {
			return PasswordHash{}, fmt.Errorf("%w: password_hash parameter %q out of range", ErrMalformed, m[i+1])
		}
		nums[i] = uint32(v)
	}
	p := Argon2Params{MemoryKiB: nums[0], Iterations: nums[1], Parallelism: nums[2]}
	if err := p.Validate(); err != nil {
		return PasswordHash{}, err
	}
	salt, err := b64.DecodeString(m[4])
	if err != nil || len(salt) != SaltSize {
		return PasswordHash{}, fmt.Errorf("%w: password_hash salt is not canonical base64 of %d bytes", ErrMalformed, SaltSize)
	}
	ver, err := b64.DecodeString(m[5])
	if err != nil || len(ver) != VerifierSize {
		return PasswordHash{}, fmt.Errorf("%w: password_hash verifier is not canonical base64 of %d bytes", ErrMalformed, VerifierSize)
	}
	h := PasswordHash{Params: p, Salt: salt, Verifier: ver}
	if h.String() != s { // guards against any non-canonical form
		return PasswordHash{}, fmt.Errorf("%w: password_hash is not canonical", ErrMalformed)
	}
	return h, nil
}

// HashPassword computes the password_hash for a password with the given salt
// and parameters (what `buffer-server hash-password` does with a random salt).
func HashPassword(password string, salt []byte, p Argon2Params) (PasswordHash, error) {
	master, err := DeriveMaster(password, salt, p)
	if err != nil {
		return PasswordHash{}, err
	}
	return PasswordHash{
		Params:   p,
		Salt:     append([]byte(nil), salt...),
		Verifier: Verifier(AuthSecret(master)),
	}, nil
}

// VerifyAuthSecret reports, in constant time, whether SHA-256(authSecret)
// equals the stored verifier.
func (h PasswordHash) VerifyAuthSecret(authSecret []byte) bool {
	v := Verifier(authSecret)
	return subtle.ConstantTimeCompare(v, h.Verifier) == 1
}

// PasswordVersion returns pwv = first 8 bytes of SHA-256(UTF-8 password_hash string) (§3.4).
func PasswordVersion(passwordHash string) []byte {
	s := sha256.Sum256([]byte(passwordHash))
	return s[:PwvSize]
}
