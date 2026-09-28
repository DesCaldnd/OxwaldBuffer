package passhash

import (
	"strings"
	"unicode"
	"unicode/utf8"
)

// MinRecommendedLength is the length (in code points) below which a
// password is reported as weak (README §6.2).
const MinRecommendedLength = 12

// StrengthReport is the result of Strength.
type StrengthReport struct {
	Weak    bool
	Reasons []string
}

// commonPasswords are frequent password stems; a password that is mostly
// made of them is considered dictionary-based.
var commonPasswords = []string{
	"password", "passw0rd", "p@ssword", "qwerty", "letmein", "welcome", "admin", "iloveyou",
	"monkey", "dragon", "master", "sunshine", "princess", "football", "baseball", "shadow",
	"superman", "batman", "trustno1", "abc123", "123456", "111111", "000000", "login",
	"secret", "changeme", "change-me", "default", "buffer", "family", "qazwsx", "zaq12wsx",
	"hello", "freedom", "whatever", "starwars", "pokemon", "computer", "internet", "michael",
	"jennifer", "charlie", "hunter", "killer", "summer", "winter", "spring", "autumn",
	"parol", "пароль", "qwerty123", "1q2w3e4r", "asdf", "zxcv",
}

// examplePasswords are passwords printed in the documentation and the
// example config; lowercase.
var examplePasswords = map[string]bool{
	"change-me-to-a-long-passphrase": true,
	"coral-tiger-lamp-orbit-velvet":  true,
}

// sequences are character runs that make weak passwords when a password is
// just a slice of one of them.
var sequences = []string{
	"01234567890123456789", "abcdefghijklmnopqrstuvwxyz", "qwertyuiopasdfghjklzxcvbnm",
	"1qaz2wsx3edc4rfv5tgb", "йцукенгшщзхъфывапролджэячсмитьбю", "абвгдеёжзийклмнопрстуфхцчшщъыьэюя",
}

// Strength estimates whether a password is weak: shorter than 12 code
// points, too few distinct characters, digits only, a slice of a keyboard or
// alphabet sequence, mostly made of common passwords, a "change me"
// placeholder or an example password from the documentation. It is a heuristic
// warning for operators, not a guarantee.
func Strength(pw string) StrengthReport {
	var r StrengthReport
	add := func(s string) { r.Weak = true; r.Reasons = append(r.Reasons, s) }
	n := utf8.RuneCountInString(pw)
	if n < MinRecommendedLength {
		add("shorter than 12 characters")
	}
	if n == 0 {
		return r
	}
	distinct := map[rune]bool{}
	digits := true
	for _, c := range pw {
		distinct[c] = true
		if !unicode.IsDigit(c) {
			digits = false
		}
	}
	if len(distinct) < 5 {
		add("too few distinct characters")
	}
	if digits {
		add("digits only")
	}
	lower := strings.ToLower(pw)
	if strings.Contains(lower, "change-me") || strings.Contains(lower, "changeme") {
		add("placeholder password")
	}
	if examplePasswords[lower] {
		add("example password from the documentation")
	}
	for _, s := range sequences {
		if strings.Contains(s, lower) || strings.Contains(reverse(s), lower) {
			add("keyboard or alphabet sequence")
			break
		}
	}
	rest := lower
	matched := false
	for _, w := range commonPasswords {
		if strings.Contains(rest, w) {
			rest = strings.ReplaceAll(rest, w, "")
			matched = true
		}
	}
	if matched && utf8.RuneCountInString(stripSequences(rest)) < 8 {
		add("based on a common password")
	}
	return r
}

// stripSequences removes digits and symbols that typically pad dictionary
// passwords ("password1234!").
func stripSequences(s string) string {
	return strings.Map(func(c rune) rune {
		if unicode.IsLetter(c) {
			return c
		}
		return -1
	}, s)
}

func reverse(s string) string {
	r := []rune(s)
	for i, j := 0, len(r)-1; i < j; i, j = i+1, j-1 {
		r[i], r[j] = r[j], r[i]
	}
	return string(r)
}
