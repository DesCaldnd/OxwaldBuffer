package config

import (
	"strings"
	"testing"
)

func TestParseTelemetryDefaults(t *testing.T) {
	c, err := Parse("c.json", []byte(`{"namespaces": []}`))
	if err != nil {
		t.Fatal(err)
	}
	if c.Telemetry != (Telemetry{Enabled: true}) {
		t.Fatalf("%+v", c.Telemetry)
	}
}

func TestParseTelemetry(t *testing.T) {
	c, err := Parse("c.json", []byte(`{"telemetry": {"enabled": false, "loki_url": "http://loki:3100", "loki_tenant": "buffer"}, "namespaces": []}`))
	if err != nil {
		t.Fatal(err)
	}
	if want := (Telemetry{LokiURL: "http://loki:3100", LokiTenant: "buffer"}); c.Telemetry != want {
		t.Fatalf("%+v", c.Telemetry)
	}
	for _, u := range []string{"", "https://logs.example.com/loki-prefix", "http://[::1]:3100/"} {
		c, err := Parse("c.json", []byte(`{"telemetry": {"loki_url": "`+u+`"}, "namespaces": []}`))
		if err != nil || c.Telemetry.LokiURL != u || !c.Telemetry.Enabled {
			t.Errorf("%q: %+v %v", u, c, err)
		}
	}
}

func TestParseTelemetryErrors(t *testing.T) {
	cases := []struct{ name, src, want string }{
		{"type", `{"telemetry": true, "namespaces": []}`, `c.json:1:15: telemetry: expected object, got bool`},
		{"unknown", `{"telemetry": {"url": "x"}, "namespaces": []}`, `telemetry: unknown field "url"`},
		{"enabled", `{"telemetry": {"enabled": "yes"}, "namespaces": []}`, `telemetry.enabled: expected bool`},
		{"url type", `{"telemetry": {"loki_url": 1}, "namespaces": []}`, `telemetry.loki_url: expected string`},
		{"url scheme", `{"telemetry": {"loki_url": "ftp://loki:3100"}, "namespaces": []}`, `telemetry.loki_url: must be an absolute http(s) URL`},
		{"url relative", `{"telemetry": {"loki_url": "loki:3100"}, "namespaces": []}`, `telemetry.loki_url: must be an absolute http(s) URL`},
		{"url no host", `{"telemetry": {"loki_url": "http:///x"}, "namespaces": []}`, `telemetry.loki_url: must be an absolute http(s) URL`},
		{"url creds", `{"telemetry": {"loki_url": "http://u:p@loki:3100"}, "namespaces": []}`, `telemetry.loki_url: must be an absolute http(s) URL`},
		{"url query", `{"telemetry": {"loki_url": "http://loki:3100?x=1"}, "namespaces": []}`, `telemetry.loki_url: must be an absolute http(s) URL`},
		{"tenant space", `{"telemetry": {"loki_tenant": "a b"}, "namespaces": []}`, `telemetry.loki_tenant: must be at most 128 printable ASCII characters`},
		{"tenant long", `{"telemetry": {"loki_tenant": "` + strings.Repeat("a", 129) + `"}, "namespaces": []}`, `telemetry.loki_tenant: must be at most 128 printable ASCII characters`},
		{"tenant control char", `{"telemetry": {"loki_tenant": "a\u0000b"}, "namespaces": []}`, `telemetry.loki_tenant: must be at most 128 printable ASCII characters`},
		{"tenant DEL", `{"telemetry": {"loki_tenant": "a\u007fb"}, "namespaces": []}`, `telemetry.loki_tenant: must be at most 128 printable ASCII characters`},
		{"tenant pipe", `{"telemetry": {"loki_tenant": "a|b"}, "namespaces": []}`, `telemetry.loki_tenant: must be at most 128 printable ASCII characters`},
		{"tenant non-ASCII", `{"telemetry": {"loki_tenant": "ä"}, "namespaces": []}`, `telemetry.loki_tenant: must be at most 128 printable ASCII characters`},
	}
	for _, tc := range cases {
		_, err := Parse("c.json", []byte(tc.src))
		if err == nil || !strings.Contains(err.Error(), tc.want) {
			t.Errorf("%s: got %v, want %s", tc.name, err, tc.want)
		}
		if err != nil && strings.Contains(err.Error(), "u:p@") {
			t.Errorf("%s: error leaks credentials: %v", tc.name, err)
		}
	}
}
