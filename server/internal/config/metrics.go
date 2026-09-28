package config

import (
	"fmt"
	"net"
	"os"
	"path/filepath"
	"strings"
)

// Metrics configures the optional observability HTTP listener (README §6.5):
// /healthz, /readyz and Prometheus /metrics. Changes require a restart.
type Metrics struct {
	// Listen is the HTTP listen address ("" = disabled), e.g. "0.0.0.0:9464".
	Listen string
	// Token, if set, is required as "Authorization: Bearer <token>" on
	// /metrics. Never log it.
	Token string
	// TokenFile is an absolute path of a file holding the token (read at
	// startup; surrounding whitespace is trimmed). Exclusive with Token.
	TokenFile string
	// NamespaceLabels adds a "namespace" label to per-namespace metrics
	// (default true); false aggregates them over all namespaces.
	NamespaceLabels bool
}

// MinMetricsTokenLen is the shortest accepted metrics bearer token.
const MinMetricsTokenLen = 16

func (d *decoder) metrics(m member, mc *Metrics) {
	if !d.expect(m.val, kindObject, "metrics") {
		return
	}
	d.fields(m.val, "metrics", map[string]func(member){
		"listen": func(f member) {
			d.str(f, "metrics.listen", &mc.Listen)
			if f.val.kind == kindString && mc.Listen != "" {
				if _, port, err := net.SplitHostPort(mc.Listen); err != nil || !validPort(port) {
					d.errAt(f.val.start, "metrics.listen: must be host:port (e.g. \"0.0.0.0:9464\") or empty")
				}
			}
		},
		"token": func(f member) {
			d.str(f, "metrics.token", &mc.Token)
			if f.val.kind == kindString && len(mc.Token) < MinMetricsTokenLen {
				// The message never contains the token.
				d.errAt(f.val.start, "metrics.token: must be at least %d characters", MinMetricsTokenLen)
			}
			if strings.TrimSpace(mc.Token) != mc.Token {
				d.errAt(f.val.start, "metrics.token: must not start or end with whitespace")
			}
		},
		"token_file": func(f member) {
			if !d.expect(f.val, kindString, "metrics.token_file") {
				return
			}
			if !filepath.IsAbs(f.val.str) {
				d.errAt(f.val.start, "metrics.token_file: must be an absolute path")
				return
			}
			mc.TokenFile = filepath.Clean(f.val.str)
		},
		"namespace_labels": func(f member) {
			if d.expect(f.val, kindBool, "metrics.namespace_labels") {
				mc.NamespaceLabels = f.val.b
			}
		},
	})
	if mc.Token != "" && mc.TokenFile != "" {
		d.errAt(m.val.start, "metrics: \"token\" and \"token_file\" are mutually exclusive")
	}
}

// ResolveToken returns the /metrics bearer token: Token, or the trimmed
// content of TokenFile ("" = no authentication). Errors never contain the
// token.
func (m Metrics) ResolveToken() (string, error) {
	if m.TokenFile == "" {
		return m.Token, nil
	}
	raw, err := os.ReadFile(m.TokenFile)
	if err != nil {
		return "", fmt.Errorf("metrics.token_file: %w", err)
	}
	tok := strings.TrimSpace(string(raw))
	if len(tok) < MinMetricsTokenLen {
		return "", fmt.Errorf("metrics.token_file %s: token must be at least %d characters", m.TokenFile, MinMetricsTokenLen)
	}
	return tok, nil
}
