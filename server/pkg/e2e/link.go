package e2e

import (
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"net/netip"
	"regexp"
	"strconv"
	"strings"
)

// DefaultPort is the server port assumed when a link or address omits it.
const DefaultPort = 7443

// LinkScheme is the connect-link scheme (§9).
const LinkScheme = "buffer"

// NamespaceNameRe is the namespace name pattern (§9, README §6.1).
var NamespaceNameRe = regexp.MustCompile(`^[a-z0-9][a-z0-9._-]{0,62}$`)

var dnsLabelRe = regexp.MustCompile(`^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$`)

// ConnectLink is a parsed buffer://host:port/name#fp=<hex> link (§9).
type ConnectLink struct {
	Host      string // lowercase DNS name / IPv4, or IPv6 literal without brackets
	Port      uint16
	Namespace string
	// CertSHA256 is the pinned SHA-256 of the leaf certificate DER, or nil
	// if the link carries no fp (the client then falls back to TOFU).
	CertSHA256 []byte
}

// Address returns "host:port" suitable for dialing (IPv6 in brackets).
func (l ConnectLink) Address() string {
	h := l.Host
	if strings.Contains(h, ":") {
		h = "[" + h + "]"
	}
	return h + ":" + strconv.Itoa(int(l.Port))
}

// String formats the canonical link: buffer://<host>:<port>/<name>[#fp=<UPPERHEX>].
func (l ConnectLink) String() string {
	s := LinkScheme + "://" + l.Address() + "/" + l.Namespace
	if l.CertSHA256 != nil {
		s += "#fp=" + strings.ToUpper(hex.EncodeToString(l.CertSHA256))
	}
	return s
}

func linkErr(format string, a ...any) error {
	return fmt.Errorf("%w: connect link: "+format, append([]any{ErrMalformed}, a...)...)
}

// ParseConnectLink parses a connect link according to §9.
func ParseConnectLink(s string) (ConnectLink, error) {
	s = strings.Trim(s, " \t\r\n")
	for i := 0; i < len(s); i++ {
		if s[i] < 0x21 || s[i] > 0x7e {
			return ConnectLink{}, linkErr("only printable ASCII is allowed")
		}
	}
	const prefix = LinkScheme + "://"
	if len(s) < len(prefix) || !strings.EqualFold(s[:len(prefix)], prefix) {
		return ConnectLink{}, linkErr("must start with buffer://")
	}
	rest := s[len(prefix):]
	var frag string
	hasFrag := false
	if i := strings.IndexByte(rest, '#'); i >= 0 {
		rest, frag, hasFrag = rest[:i], rest[i+1:], true
	}
	if strings.ContainsAny(rest, "?@") {
		return ConnectLink{}, linkErr("query and userinfo are not allowed")
	}
	slash := strings.IndexByte(rest, '/')
	if slash < 0 {
		return ConnectLink{}, linkErr("missing /<namespace>")
	}
	authority, name := rest[:slash], rest[slash+1:]
	if !NamespaceNameRe.MatchString(name) {
		return ConnectLink{}, linkErr("invalid namespace name %q", name)
	}
	host, port, err := parseAuthority(authority)
	if err != nil {
		return ConnectLink{}, err
	}
	link := ConnectLink{Host: host, Port: port, Namespace: name}
	if hasFrag {
		fp, err := parseFragment(frag)
		if err != nil {
			return ConnectLink{}, err
		}
		link.CertSHA256 = fp
	}
	return link, nil
}

func parseAuthority(a string) (string, uint16, error) {
	var host, portStr string
	hasPort := false
	if strings.HasPrefix(a, "[") {
		end := strings.IndexByte(a, ']')
		if end < 0 {
			return "", 0, linkErr("unterminated IPv6 literal")
		}
		host = strings.ToLower(a[1:end])
		after := a[end+1:]
		if after != "" {
			if after[0] != ':' {
				return "", 0, linkErr("garbage after IPv6 literal")
			}
			portStr, hasPort = after[1:], true
		}
		addr, err := netip.ParseAddr(host)
		if err != nil || !addr.Is6() || addr.Zone() != "" {
			return "", 0, linkErr("invalid IPv6 literal %q", host)
		}
	} else {
		host = a
		if i := strings.IndexByte(a, ':'); i >= 0 {
			host, portStr, hasPort = a[:i], a[i+1:], true
		}
		host = strings.ToLower(host)
		if err := validateHostName(host); err != nil {
			return "", 0, err
		}
	}
	port := uint16(DefaultPort)
	if hasPort {
		p, err := parsePort(portStr)
		if err != nil {
			return "", 0, err
		}
		port = p
	}
	return host, port, nil
}

func validateHostName(h string) error {
	if h == "" || len(h) > 253 {
		return linkErr("invalid host")
	}
	for _, label := range strings.Split(h, ".") {
		if !dnsLabelRe.MatchString(label) {
			return linkErr("invalid host %q", h)
		}
	}
	return nil
}

func parsePort(p string) (uint16, error) {
	if p == "" || len(p) > 5 || p[0] == '0' {
		return 0, linkErr("invalid port %q", p)
	}
	for _, c := range p {
		if c < '0' || c > '9' {
			return 0, linkErr("invalid port %q", p)
		}
	}
	n, _ := strconv.Atoi(p)
	if n < 1 || n > 65535 {
		return 0, linkErr("port %d out of range", n)
	}
	return uint16(n), nil
}

func parseFragment(frag string) ([]byte, error) {
	if frag == "" {
		return nil, linkErr("empty fragment")
	}
	var fp []byte
	for _, kv := range strings.Split(frag, "&") {
		k, v, ok := strings.Cut(kv, "=")
		if !ok || k == "" {
			return nil, linkErr("malformed fragment parameter %q", kv)
		}
		if k != "fp" {
			continue // unknown parameters are ignored (forward compatibility)
		}
		if fp != nil {
			return nil, linkErr("duplicate fp")
		}
		if len(v) != 64 {
			return nil, linkErr("fp must be 64 hex characters")
		}
		b, err := hex.DecodeString(v)
		if err != nil {
			return nil, linkErr("fp is not hex")
		}
		fp = b
	}
	return fp, nil
}

// CertFingerprint returns SHA-256 of a DER-encoded certificate.
func CertFingerprint(der []byte) []byte {
	s := sha256.Sum256(der)
	return s[:]
}

// FormatCertFingerprint renders a 32-byte certificate fingerprint for humans
// (§9.3): uppercase hex in 16 groups of 4 separated by single spaces.
func FormatCertFingerprint(sum []byte) string {
	h := strings.ToUpper(hex.EncodeToString(sum))
	groups := make([]string, 0, len(h)/4)
	for i := 0; i+4 <= len(h); i += 4 {
		groups = append(groups, h[i:i+4])
	}
	return strings.Join(groups, " ")
}
