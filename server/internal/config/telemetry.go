package config

import (
	"net/url"
	"strings"
)

// Telemetry configures the client telemetry service (CONTRACT.md §15,
// README §6.5): aggregated client metrics on /metrics and client error
// reports forwarded to Loki (or the server log).
type Telemetry struct {
	// Enabled accepts reports (default true). false: Report answers
	// disabled=true and records nothing. Applied on the fly.
	Enabled bool
	// LokiURL is the base URL of a Loki server ("" = error reports go to
	// the server log), e.g. "http://loki:3100". Changes require a restart.
	LokiURL string
	// LokiTenant, if set, is sent as X-Scope-OrgID. Changes require a
	// restart.
	LokiTenant string
}

// MaxLokiTenantLen is the longest accepted telemetry.loki_tenant.
const MaxLokiTenantLen = 128

func (d *decoder) telemetry(m member, t *Telemetry) {
	if !d.expect(m.val, kindObject, "telemetry") {
		return
	}
	d.fields(m.val, "telemetry", map[string]func(member){
		"enabled": func(f member) {
			if d.expect(f.val, kindBool, "telemetry.enabled") {
				t.Enabled = f.val.b
			}
		},
		"loki_url": func(f member) {
			d.str(f, "telemetry.loki_url", &t.LokiURL)
			if f.val.kind == kindString && t.LokiURL != "" && !validLokiURL(t.LokiURL) {
				d.errAt(f.val.start, "telemetry.loki_url: must be an absolute http(s) URL without credentials, query or fragment (e.g. \"http://loki:3100\") or empty")
			}
		},
		"loki_tenant": func(f member) {
			d.str(f, "telemetry.loki_tenant", &t.LokiTenant)
			if f.val.kind == kindString && (len(t.LokiTenant) > MaxLokiTenantLen || strings.ContainsAny(t.LokiTenant, "| \t\r\n")) {
				d.errAt(f.val.start, "telemetry.loki_tenant: must be at most %d characters without whitespace or \"|\"", MaxLokiTenantLen)
			}
		},
	})
}

func validLokiURL(s string) bool {
	u, err := url.Parse(s)
	if err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" {
		return false
	}
	return u.User == nil && u.RawQuery == "" && !u.ForceQuery && u.Fragment == ""
}
