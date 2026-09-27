// Package validate holds the shared input validation rules of CONTRACT.md §9.
package validate

import (
	"regexp"
	"strings"
	"unicode"
	"unicode/utf8"
)

var (
	namespaceRe = regexp.MustCompile(`^[a-z0-9][a-z0-9._-]{0,62}$`)
	uuidV7Re    = regexp.MustCompile(`^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$`)
)

// MaxDisplayNameRunes is the maximum display name length in code points.
const MaxDisplayNameRunes = 64

// Namespace reports whether s is a valid namespace name.
func Namespace(s string) bool { return namespaceRe.MatchString(s) }

// UUIDv7 reports whether s is a canonical lowercase UUIDv7.
func UUIDv7(s string) bool { return uuidV7Re.MatchString(s) }

// DisplayName trims surrounding whitespace and checks 1..64 code points,
// valid UTF-8 and no Cc characters. It returns the trimmed name.
func DisplayName(s string) (string, bool) {
	if !utf8.ValidString(s) {
		return "", false
	}
	s = strings.TrimSpace(s)
	n := utf8.RuneCountInString(s)
	if n < 1 || n > MaxDisplayNameRunes {
		return "", false
	}
	for _, c := range s {
		if unicode.Is(unicode.Cc, c) {
			return "", false
		}
	}
	return s, true
}
