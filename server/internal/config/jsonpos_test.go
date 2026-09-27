package config

import (
	"strings"
	"testing"
)

func TestParseJSONTree(t *testing.T) {
	src := "\ufeff{\n  \"a\": [1, -2.5e3, true, false, null],\n  \"b\": {\"c\": \"x\\u00e9\\n\"}\n}\n"
	n, err := parseJSON([]byte(src))
	if err != nil {
		t.Fatal(err)
	}
	if n.kind != kindObject || len(n.members) != 2 {
		t.Fatalf("root %+v", n)
	}
	a := n.members[0]
	if a.key != "a" || a.val.kind != kindArray || len(a.val.items) != 5 {
		t.Fatalf("a %+v", a)
	}
	if src[a.keyStart:a.keyStart+3] != `"a"` {
		t.Fatalf("keyStart points at %q", src[a.keyStart:])
	}
	if got := src[a.val.start:a.val.end]; got != "[1, -2.5e3, true, false, null]" {
		t.Fatalf("array span %q", got)
	}
	if a.val.items[1].num != "-2.5e3" || a.val.items[2].kind != kindBool || !a.val.items[2].b || a.val.items[4].kind != kindNull {
		t.Fatalf("items %+v", a.val.items)
	}
	c := n.members[1].val.members[0]
	if c.val.str != "xé\n" {
		t.Fatalf("string %q", c.val.str)
	}
}

func TestParseJSONErrors(t *testing.T) {
	cases := []struct {
		src  string
		line int
		col  int
		msg  string
	}{
		{"", 1, 1, "unexpected end"},
		{"{", 1, 2, "unexpected end"},
		{"{\n  \"a\" 1}", 2, 7, "expected ':'"},
		{"{\"a\":1,}", 1, 8, "expected string"},
		{"[1 2]", 1, 4, "expected ',' or ']'"},
		{"{\"a\":1} x", 1, 9, "unexpected data"},
		{"{\"a\":tru}", 1, 6, "invalid literal"},
		{"{\"a\":\"x\ny\"}", 1, 6, "invalid string"},
		{"{\"a\":\"unterminated}", 1, 6, "unterminated string"},
		{"{\"a\":01}", 1, 6, "invalid number"},
		{"{\"a\":-}", 1, 6, "invalid number"},
		{"{\"a\":1,\"a\":2}", 1, 8, "duplicate key"},
		{"{\"a\":@}", 1, 6, "unexpected character"},
		{"{1:2}", 1, 2, "expected string"},
		{strings.Repeat("[", 100) + strings.Repeat("]", 100), 1, 65, "nested too deeply"},
	}
	for _, c := range cases {
		_, err := parseJSON([]byte(c.src))
		if err == nil {
			t.Errorf("%q: expected error", c.src)
			continue
		}
		pe, ok := err.(*posError)
		if !ok {
			t.Errorf("%q: error type %T", c.src, err)
			continue
		}
		line, col := lineCol([]byte(c.src), pe.off)
		if line != c.line || col != c.col || !strings.Contains(pe.msg, c.msg) {
			t.Errorf("%q: got %d:%d %q, want %d:%d %q", c.src, line, col, pe.msg, c.line, c.col, c.msg)
		}
	}
}

func TestLineCol(t *testing.T) {
	src := []byte("ab\ncдe\n")
	cases := []struct{ off, line, col int }{
		{0, 1, 1}, {2, 1, 3}, {3, 2, 1}, {4, 2, 2}, {6, 2, 3}, {100, 3, 1},
	}
	for _, c := range cases {
		l, co := lineCol(src, c.off)
		if l != c.line || co != c.col {
			t.Errorf("off %d: %d:%d want %d:%d", c.off, l, co, c.line, c.col)
		}
	}
}
