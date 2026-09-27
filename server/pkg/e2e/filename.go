package e2e

import (
	"strconv"
	"strings"
	"unicode/utf8"
)

// MaxSavedFileNameBytes is the maximum UTF-8 length of a sanitized file name (§13.6).
const MaxSavedFileNameBytes = 255

// maxExtBytes is the longest suffix (including the dot) treated as an extension.
const maxExtBytes = 16

// FallbackFileName replaces names that sanitize to the empty string.
const FallbackFileName = "file"

var reservedWindowsNames = func() map[string]bool {
	m := map[string]bool{"CON": true, "PRN": true, "AUX": true, "NUL": true}
	for i := 0; i <= 9; i++ {
		m["COM"+strconv.Itoa(i)] = true
		m["LPT"+strconv.Itoa(i)] = true
	}
	return m
}()

// replacedRune reports whether r must be replaced by '_' (§13.6 step 1).
func replacedRune(r rune) bool {
	switch {
	case r < 0x20, r >= 0x7f && r <= 0x9f: // Cc
		return true
	case r == 0x200e, r == 0x200f, r >= 0x202a && r <= 0x202e, r >= 0x2066 && r <= 0x2069: // bidi controls
		return true
	case r == utf8.RuneError:
		return true
	}
	return strings.ContainsRune(`/\<>:"|?*`, r)
}

// SanitizeFileName turns the (untrusted) name from a decrypted FileMeta into
// a safe single path component for saving on any OS (§13.6). The result is
// deterministic and identical on every platform.
func SanitizeFileName(name string) string {
	var b strings.Builder
	for _, r := range name { // invalid UTF-8 bytes arrive as RuneError
		if replacedRune(r) {
			b.WriteByte('_')
		} else {
			b.WriteRune(r)
		}
	}
	s := strings.TrimLeft(b.String(), " ")
	s = strings.TrimRight(s, " .")
	if s == "" {
		return FallbackFileName
	}
	stem := s
	if i := strings.IndexByte(s, '.'); i >= 0 {
		stem = s[:i]
	}
	if reservedWindowsNames[asciiUpper(strings.TrimRight(stem, " "))] {
		s = "_" + s
	}
	if len(s) > MaxSavedFileNameBytes {
		stem, ext := splitExt(s)
		stem = strings.TrimRight(truncateUTF8(stem, MaxSavedFileNameBytes-len(ext)), " .")
		if stem == "" {
			stem = FallbackFileName
		}
		s = stem + ext
	}
	return s
}

// FileNameWithSuffix returns the n-th collision alternative of a sanitized
// name: "report.pdf", 1 -> "report (1).pdf"; ".bashrc", 2 -> ".bashrc (2)"
// (§13.6). The stem is shortened if needed to stay within 255 bytes.
func FileNameWithSuffix(name string, n int) string {
	stem, ext := splitExt(name)
	suffix := " (" + strconv.Itoa(n) + ")"
	if len(stem)+len(suffix)+len(ext) > MaxSavedFileNameBytes {
		stem = truncateUTF8(stem, MaxSavedFileNameBytes-len(suffix)-len(ext))
	}
	return stem + suffix + ext
}

// splitExt splits at the last '.' when it is not the first byte and the
// extension (with the dot) is at most maxExtBytes bytes.
func splitExt(s string) (stem, ext string) {
	i := strings.LastIndexByte(s, '.')
	if i <= 0 || len(s)-i > maxExtBytes {
		return s, ""
	}
	return s[:i], s[i:]
}

// truncateUTF8 returns the longest prefix of s of at most max bytes that
// does not split a code point.
func truncateUTF8(s string, max int) string {
	if max <= 0 {
		return ""
	}
	if len(s) <= max {
		return s
	}
	for max > 0 && !utf8.RuneStart(s[max]) {
		max--
	}
	return s[:max]
}

func asciiUpper(s string) string {
	b := []byte(s)
	for i, c := range b {
		if c >= 'a' && c <= 'z' {
			b[i] = c - 32
		}
	}
	return string(b)
}
