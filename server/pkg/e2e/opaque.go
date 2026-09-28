package e2e

import (
	"fmt"
	"math/bits"
)

// Opaque clip inner envelope (§14, contract v1.2).
const (
	// OpaqueVersion is the first byte of the inner envelope.
	OpaqueVersion = 1
	// OpaqueOverhead is the unpadded envelope size without mime and content:
	// u8(version) + u32(kind) + u32(len(mime)) + u32(len(content)).
	OpaqueOverhead = 1 + 4 + 4 + 4
	// OpaqueMinPadded is the smallest padded plaintext size: every envelope
	// shorter than this is padded to exactly OpaqueMinPadded bytes.
	OpaqueMinPadded = 256
)

// OpaqueContent is the decoded inner envelope of a CLIP_KIND_OPAQUE clip.
type OpaqueContent struct {
	Kind    uint32 // ClipKindText or ClipKindImage
	Mime    string // allowed for Kind (§8.5)
	Content []byte // the real clip plaintext, >= 1 byte
}

// Padme returns the Padmé padded length of L (Nikitin et al., "Reducing
// Metadata Leakage from Encrypted Files and Communication with PURBs",
// PETS 2019, Algorithm 1): with E = floor(log2 L) and S = floor(log2 E) + 1,
// the low E - S bits of L are rounded up. Padme(L) = L for L < 2.
func Padme(l uint64) uint64 {
	if l < 2 {
		return l
	}
	e := uint(bits.Len64(l) - 1) // floor(log2 L)
	s := uint(bits.Len64(uint64(e)))
	if e < s { // only e == 1: s == 1
		return l
	}
	mask := uint64(1)<<(e-s) - 1
	return (l + mask) &^ mask
}

// OpaquePaddedSize = max(OpaqueMinPadded, Padme(L)) for an unpadded
// envelope of L bytes (§14.2).
func OpaquePaddedSize(l uint64) uint64 {
	if l <= OpaqueMinPadded {
		return OpaqueMinPadded
	}
	return Padme(l)
}

// EncodeOpaque builds the padded inner envelope (§14.1):
//
//	u8(1) || u32(kind) || lp(mime) || lp(content) || 0x00 * (OpaquePaddedSize(L) - L)
//
// where L = 13 + len(mime) + len(content). The result is the plaintext of
// the opaque clip; its length is ClipHeader.plaintext_size.
func EncodeOpaque(c OpaqueContent) ([]byte, error) {
	if err := c.validate(); err != nil {
		return nil, err
	}
	l := uint64(OpaqueOverhead + len(c.Mime) + len(c.Content))
	out := make([]byte, 0, OpaquePaddedSize(l))
	out = append(out, OpaqueVersion)
	out = appendU32(out, c.Kind)
	out = appendLPString(out, c.Mime)
	out = appendLP(out, c.Content)
	return out[:OpaquePaddedSize(l)], nil // capacity bytes are zero
}

func (c OpaqueContent) validate() error {
	if c.Kind != ClipKindText && c.Kind != ClipKindImage {
		return fmt.Errorf("%w: opaque inner kind %d must be text or image", ErrMalformed, c.Kind)
	}
	if err := ValidateKindMime(c.Kind, c.Mime); err != nil {
		return err
	}
	if len(c.Content) == 0 {
		return fmt.Errorf("%w: opaque content must not be empty", ErrMalformed)
	}
	if uint64(len(c.Content)) > 0xFFFFFFFF {
		return fmt.Errorf("%w: opaque content too large", ErrMalformed)
	}
	return nil
}

// DecodeOpaque parses a decrypted opaque plaintext strictly (§14.3): version
// 1, inner kind TEXT/IMAGE with an allowed mime, non-empty content, total
// length exactly OpaquePaddedSize(L) and all padding bytes zero.
func DecodeOpaque(b []byte) (OpaqueContent, error) {
	if len(b) < 5 || b[0] != OpaqueVersion {
		return OpaqueContent{}, fmt.Errorf("%w: opaque envelope version", ErrMalformed)
	}
	kind := uint32(b[1])<<24 | uint32(b[2])<<16 | uint32(b[3])<<8 | uint32(b[4])
	mime, rest, ok := readLP(b[5:])
	if !ok {
		return OpaqueContent{}, fmt.Errorf("%w: opaque mime truncated", ErrMalformed)
	}
	content, pad, ok := readLP(rest)
	if !ok {
		return OpaqueContent{}, fmt.Errorf("%w: opaque content truncated", ErrMalformed)
	}
	c := OpaqueContent{Kind: kind, Mime: string(mime), Content: content}
	if err := c.validate(); err != nil {
		return OpaqueContent{}, err
	}
	l := uint64(OpaqueOverhead + len(mime) + len(content))
	if uint64(len(b)) != OpaquePaddedSize(l) {
		return OpaqueContent{}, fmt.Errorf("%w: opaque padded length %d, expected %d", ErrMalformed, len(b), OpaquePaddedSize(l))
	}
	for _, x := range pad {
		if x != 0 {
			return OpaqueContent{}, fmt.Errorf("%w: opaque padding not zero", ErrMalformed)
		}
	}
	return c, nil
}
