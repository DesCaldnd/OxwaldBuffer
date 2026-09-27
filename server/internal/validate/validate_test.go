package validate

import (
	"strings"
	"testing"
)

func TestNamespace(t *testing.T) {
	for _, ok := range []string{"a", "family", "work.team_1-x", "0", strings.Repeat("a", 63)} {
		if !Namespace(ok) {
			t.Errorf("%q should be valid", ok)
		}
	}
	for _, bad := range []string{"", "Family", "-a", ".a", "a b", strings.Repeat("a", 64), "a/b", "é"} {
		if Namespace(bad) {
			t.Errorf("%q should be invalid", bad)
		}
	}
}

func TestUUIDv7(t *testing.T) {
	if !UUIDv7("01923f4e-6b7a-7c3d-8e9f-0a1b2c3d4e5f") {
		t.Error("valid id rejected")
	}
	for _, bad := range []string{
		"", "01923F4E-6B7A-7C3D-8E9F-0A1B2C3D4E5F", "01923f4e-6b7a-4c3d-8e9f-0a1b2c3d4e5f",
		"01923f4e-6b7a-7c3d-ce9f-0a1b2c3d4e5f", "01923f4e6b7a7c3d8e9f0a1b2c3d4e5f", "01923f4e-6b7a-7c3d-8e9f-0a1b2c3d4e5f ",
	} {
		if UUIDv7(bad) {
			t.Errorf("%q should be invalid", bad)
		}
	}
}

func TestDisplayName(t *testing.T) {
	cases := []struct {
		in   string
		out  string
		fail bool
	}{
		{"  MacBook Ивана ", "MacBook Ивана", false},
		{"x", "x", false},
		{strings.Repeat("я", 64), strings.Repeat("я", 64), false},
		{strings.Repeat("я", 65), "", true},
		{"   ", "", true},
		{"", "", true},
		{"a\x00b", "", true},
		{"a\nb", "", true},
		{"a\u0085b", "", true},
		{"bad\xffutf8", "", true},
	}
	for _, c := range cases {
		got, ok := DisplayName(c.in)
		if ok == c.fail || got != c.out {
			t.Errorf("DisplayName(%q) = %q,%v", c.in, got, ok)
		}
	}
}
