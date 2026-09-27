package config

import (
	"encoding/json"
	"fmt"
	"regexp"
	"unicode/utf8"
)

// A minimal JSON parser that keeps byte offsets of every value and object
// key. It is used for error positions (file:line:col) and for rewriting the
// config file byte-for-byte (auto-hash) without disturbing formatting or
// field order.

type kind int

const (
	kindNull kind = iota
	kindBool
	kindNumber
	kindString
	kindObject
	kindArray
)

func (k kind) String() string {
	return [...]string{"null", "boolean", "number", "string", "object", "array"}[k]
}

type node struct {
	kind       kind
	start, end int // byte span of the value
	str        string
	num        string // raw number literal
	b          bool
	members    []member // objects, in source order
	items      []*node  // arrays
}

type member struct {
	key      string
	keyStart int
	val      *node
}

type posError struct {
	off int
	msg string
}

func (e *posError) Error() string { return fmt.Sprintf("offset %d: %s", e.off, e.msg) }

const maxDepth = 64

type jsonParser struct {
	src []byte
	pos int
}

var numberRe = regexp.MustCompile(`^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?`)

func parseJSON(src []byte) (*node, error) {
	p := &jsonParser{src: src}
	if len(src) >= 3 && src[0] == 0xef && src[1] == 0xbb && src[2] == 0xbf {
		p.pos = 3 // UTF-8 BOM written by some editors
	}
	n, err := p.value(0)
	if err != nil {
		return nil, err
	}
	p.ws()
	if p.pos < len(p.src) {
		return nil, p.errf("unexpected data after the top-level value")
	}
	return n, nil
}

func (p *jsonParser) errf(format string, a ...any) error {
	return &posError{off: p.pos, msg: fmt.Sprintf(format, a...)}
}

func (p *jsonParser) ws() {
	for p.pos < len(p.src) {
		switch p.src[p.pos] {
		case ' ', '\t', '\n', '\r':
			p.pos++
		default:
			return
		}
	}
}

func (p *jsonParser) value(depth int) (*node, error) {
	if depth >= maxDepth {
		return nil, p.errf("JSON nested too deeply")
	}
	p.ws()
	if p.pos >= len(p.src) {
		return nil, p.errf("unexpected end of input")
	}
	start := p.pos
	switch c := p.src[p.pos]; {
	case c == '{':
		return p.object(depth)
	case c == '[':
		return p.array(depth)
	case c == '"':
		s, err := p.stringLit()
		if err != nil {
			return nil, err
		}
		return &node{kind: kindString, start: start, end: p.pos, str: s}, nil
	case c == '-' || (c >= '0' && c <= '9'):
		m := numberRe.Find(p.src[p.pos:])
		if m == nil {
			return nil, p.errf("invalid number")
		}
		if end := p.pos + len(m); end < len(p.src) && p.src[end] >= '0' && p.src[end] <= '9' {
			return nil, p.errf("invalid number (leading zero)")
		}
		p.pos += len(m)
		return &node{kind: kindNumber, start: start, end: p.pos, num: string(m)}, nil
	case c == 't' || c == 'f' || c == 'n':
		for _, lit := range []string{"true", "false", "null"} {
			if len(p.src)-p.pos >= len(lit) && string(p.src[p.pos:p.pos+len(lit)]) == lit {
				p.pos += len(lit)
				n := &node{kind: kindBool, start: start, end: p.pos, b: lit == "true"}
				if lit == "null" {
					n.kind = kindNull
				}
				return n, nil
			}
		}
		return nil, p.errf("invalid literal")
	default:
		r, _ := utf8.DecodeRune(p.src[p.pos:])
		return nil, p.errf("unexpected character %q", r)
	}
}

func (p *jsonParser) stringLit() (string, error) {
	start := p.pos
	i := p.pos + 1
	for i < len(p.src) {
		switch p.src[i] {
		case '\\':
			i += 2
			continue
		case '"':
			var s string
			if err := json.Unmarshal(p.src[start:i+1], &s); err != nil {
				return "", p.errf("invalid string: %v", err)
			}
			p.pos = i + 1
			return s, nil
		}
		i++
	}
	return "", p.errf("unterminated string")
}

func (p *jsonParser) object(depth int) (*node, error) {
	n := &node{kind: kindObject, start: p.pos}
	p.pos++ // {
	seen := map[string]bool{}
	p.ws()
	if p.pos < len(p.src) && p.src[p.pos] == '}' {
		p.pos++
		n.end = p.pos
		return n, nil
	}
	for {
		p.ws()
		if p.pos >= len(p.src) {
			return nil, p.errf("unexpected end of input")
		}
		if p.src[p.pos] != '"' {
			return nil, p.errf("expected string (object key)")
		}
		keyStart := p.pos
		key, err := p.stringLit()
		if err != nil {
			return nil, err
		}
		if seen[key] {
			return nil, &posError{off: keyStart, msg: fmt.Sprintf("duplicate key %q", key)}
		}
		seen[key] = true
		p.ws()
		if p.pos >= len(p.src) {
			return nil, p.errf("unexpected end of input")
		}
		if p.src[p.pos] != ':' {
			return nil, p.errf("expected ':' after object key")
		}
		p.pos++
		v, err := p.value(depth + 1)
		if err != nil {
			return nil, err
		}
		n.members = append(n.members, member{key: key, keyStart: keyStart, val: v})
		p.ws()
		if p.pos >= len(p.src) {
			return nil, p.errf("unexpected end of input")
		}
		switch p.src[p.pos] {
		case ',':
			p.pos++
		case '}':
			p.pos++
			n.end = p.pos
			return n, nil
		default:
			return nil, p.errf("expected ',' or '}'")
		}
	}
}

func (p *jsonParser) array(depth int) (*node, error) {
	n := &node{kind: kindArray, start: p.pos}
	p.pos++ // [
	p.ws()
	if p.pos < len(p.src) && p.src[p.pos] == ']' {
		p.pos++
		n.end = p.pos
		return n, nil
	}
	for {
		v, err := p.value(depth + 1)
		if err != nil {
			return nil, err
		}
		n.items = append(n.items, v)
		p.ws()
		if p.pos >= len(p.src) {
			return nil, p.errf("unexpected end of input")
		}
		switch p.src[p.pos] {
		case ',':
			p.pos++
		case ']':
			p.pos++
			n.end = p.pos
			return n, nil
		default:
			return nil, p.errf("expected ',' or ']'")
		}
	}
}

// lineCol converts a byte offset into a 1-based line and column (columns
// count code points).
func lineCol(src []byte, off int) (int, int) {
	if off > len(src) {
		off = len(src)
	}
	line, col := 1, 1
	for i := 0; i < off; {
		r, size := utf8.DecodeRune(src[i:])
		i += size
		if r == '\n' {
			line++
			col = 1
		} else {
			col++
		}
	}
	return line, col
}
