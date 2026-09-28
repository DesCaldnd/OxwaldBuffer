package config

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestParseMetricsDefaults(t *testing.T) {
	c, err := Parse("c.json", []byte(`{"namespaces": []}`))
	if err != nil {
		t.Fatal(err)
	}
	if c.Metrics != (Metrics{NamespaceLabels: true}) {
		t.Fatalf("%+v", c.Metrics)
	}
	tok, err := c.Metrics.ResolveToken()
	if err != nil || tok != "" {
		t.Fatalf("%q %v", tok, err)
	}
}

func TestParseMetrics(t *testing.T) {
	c, err := Parse("c.json", []byte(`{"metrics": {"listen": "0.0.0.0:9464", "token": "0123456789abcdef-token",
		"namespace_labels": false}, "namespaces": []}`))
	if err != nil {
		t.Fatal(err)
	}
	want := Metrics{Listen: "0.0.0.0:9464", Token: "0123456789abcdef-token"}
	if c.Metrics != want {
		t.Fatalf("%+v", c.Metrics)
	}
	if tok, err := c.Metrics.ResolveToken(); err != nil || tok != want.Token {
		t.Fatalf("%q %v", tok, err)
	}
	c, err = Parse("c.json", []byte(winAbs(`{"metrics": {"listen": "", "token_file": "/run/secrets/../secrets/metrics"}, "namespaces": []}`)))
	if err != nil {
		t.Fatal(err)
	}
	if c.Metrics.Listen != "" || c.Metrics.TokenFile != osAbs("/run/secrets/metrics") || !c.Metrics.NamespaceLabels {
		t.Fatalf("%+v", c.Metrics)
	}
}

func TestParseMetricsErrors(t *testing.T) {
	cases := []struct{ name, src, want string }{
		{"type", `{"metrics": 1, "namespaces": []}`, `c.json:1:13: metrics: expected object, got number`},
		{"unknown", `{"metrics": {"port": 1}, "namespaces": []}`, `metrics: unknown field "port"`},
		{"listen", `{"metrics": {"listen": "9464"}, "namespaces": []}`, `metrics.listen: must be host:port`},
		{"listen port", `{"metrics": {"listen": ":70000"}, "namespaces": []}`, `metrics.listen: must be host:port`},
		{"token short", `{"metrics": {"token": "short-secret"}, "namespaces": []}`, `metrics.token: must be at least 16 characters`},
		{"token space", `{"metrics": {"token": " 0123456789abcdefgh"}, "namespaces": []}`, `metrics.token: must not start or end with whitespace`},
		{"token file rel", `{"metrics": {"token_file": "tok"}, "namespaces": []}`, `metrics.token_file: must be an absolute path`},
		{"token file type", `{"metrics": {"token_file": 1}, "namespaces": []}`, `metrics.token_file: expected string, got number`},
		{"both", `{"metrics": {"token": "0123456789abcdefgh", "token_file": "/t"}, "namespaces": []}`, `metrics: "token" and "token_file" are mutually exclusive`},
		{"labels", `{"metrics": {"namespace_labels": "no"}, "namespaces": []}`, `metrics.namespace_labels: expected bool`},
	}
	for _, tc := range cases {
		_, err := Parse("c.json", []byte(winAbs(tc.src)))
		if err == nil || !strings.Contains(err.Error(), tc.want) {
			t.Errorf("%s: got %v, want %s", tc.name, err, tc.want)
		}
		if err != nil && strings.Contains(err.Error(), "short-secret") {
			t.Errorf("%s: error leaks the token: %v", tc.name, err)
		}
	}
}

func TestMetricsResolveTokenFile(t *testing.T) {
	dir := t.TempDir()
	good := filepath.Join(dir, "good")
	os.WriteFile(good, []byte("  0123456789abcdef-from-file\n"), 0o600)
	short := filepath.Join(dir, "short")
	os.WriteFile(short, []byte("tiny-secret\n"), 0o600)

	tok, err := Metrics{TokenFile: good}.ResolveToken()
	if err != nil || tok != "0123456789abcdef-from-file" {
		t.Fatalf("%q %v", tok, err)
	}
	if _, err := (Metrics{TokenFile: short}).ResolveToken(); err == nil || strings.Contains(err.Error(), "tiny-secret") ||
		!strings.Contains(err.Error(), "at least 16") {
		t.Fatalf("short: %v", err)
	}
	if _, err := (Metrics{TokenFile: filepath.Join(dir, "missing")}).ResolveToken(); err == nil {
		t.Fatal("missing file accepted")
	}
}
