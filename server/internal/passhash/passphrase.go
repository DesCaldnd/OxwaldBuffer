package passhash

import (
	_ "embed"
	"encoding/binary"
	"fmt"
	"io"
	"math"
	"strings"
	"sync"
)

// eff_large_wordlist.txt is the EFF Long Wordlist (7776 words, one per line; hyphens removed from the four hyphenated entries, "yo-yo" became "yoyos"
// so "-" can separate words; https://www.eff.org/dice, CC BY 3.0 US). Each word carries
// log2(7776) ≈ 12.925 bits of entropy, so 6 words ≈ 77.5 bits.
//
//go:embed eff_large_wordlist.txt
var wordlistRaw string

var (
	wordsOnce sync.Once
	words     []string
)

// Words returns the embedded wordlist.
func Words() []string {
	wordsOnce.Do(func() {
		words = strings.Fields(wordlistRaw)
	})
	return words
}

// DefaultPassphraseWords is the number of words produced by
// "hash-password --generate".
const DefaultPassphraseWords = 6

// GeneratePassphrase returns n words chosen uniformly (rejection sampling)
// from the embedded wordlist, joined with "-", and its entropy in bits
// (n·log2(len(wordlist))).
func GeneratePassphrase(rand io.Reader, n int) (string, float64, error) {
	if n < 1 {
		return "", 0, fmt.Errorf("passhash: passphrase needs at least 1 word")
	}
	w := Words()
	size := uint32(len(w))
	// Largest multiple of size that fits in uint32: values above it are
	// rejected to avoid modulo bias.
	limit := math.MaxUint32 - math.MaxUint32%size
	out := make([]string, 0, n)
	var buf [4]byte
	for len(out) < n {
		if _, err := io.ReadFull(rand, buf[:]); err != nil {
			return "", 0, fmt.Errorf("passhash: reading randomness: %w", err)
		}
		v := binary.BigEndian.Uint32(buf[:])
		if v >= limit {
			continue
		}
		out = append(out, w[v%size])
	}
	return strings.Join(out, "-"), float64(n) * math.Log2(float64(size)), nil
}
