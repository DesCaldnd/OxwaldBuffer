package config

import (
	"os"
	"path/filepath"
	"strings"
	"testing"

	"buffer/server/pkg/e2e"
)

const validHash = "$buffer$v1$argon2id$m=256,t=1,p=1$8CBlJIKYsoBQiEhY+sip2g$AjB9R9PdrO+b7bfsmM0Z8rfXH+njYKrci2JnkWefEcw"

func TestParseMinimalDefaults(t *testing.T) {
	src := `{"namespaces":[{"name":"family","password_hash":"` + validHash + `"}]}`
	c, err := Parse("config.json", []byte(src))
	if err != nil {
		t.Fatal(err)
	}
	if c.Listen != ":7443" || c.TLS.Mode != TLSSelfSigned || c.PublicAddress != "" {
		t.Fatalf("defaults %+v", c)
	}
	want := Limits{MaxClipMB: 20, MaxTextKB: 1024, HistorySize: 20, ClipTTLHours: 168, LoginAttemptsPerMinute: 5, MaxDevicesPerNamespace: 50,
		MaxFileMB: 100, FileTTLHours: 168, FilesQuotaMB: 2048, MaxPinned: 50, UploadResumeHours: 24}
	if c.Limits != want {
		t.Fatalf("limits %+v", c.Limits)
	}
	if c.Tokens.AccessTTLMinutes != 15 || c.Tokens.RefreshTTLDays != 30 || c.Log.Level != "info" || c.Log.Format != "text" {
		t.Fatalf("tokens/log %+v %+v", c.Tokens, c.Log)
	}
	ns := c.Namespace("family")
	if ns == nil || ns.PasswordHash != validHash || ns.Hash.Params.MemoryKiB != 256 {
		t.Fatalf("namespace %+v", ns)
	}
	if ns.Pwv != "2e4408b5d1f2f63c" {
		t.Fatalf("pwv %s", ns.Pwv)
	}
	if c.Namespace("nope") != nil {
		t.Fatal("unknown namespace")
	}
	if c.MaxClipBytes() != 20<<20 || c.MaxTextBytes() != 1<<20 {
		t.Fatal("byte limits")
	}
	if c.NeedsHashing() {
		t.Fatal("NeedsHashing")
	}
	// weak argon2 in hash triggers a warning
	if len(c.Warnings) == 0 || !strings.Contains(c.Warnings[0], "memory_kib") {
		t.Fatalf("warnings %v", c.Warnings)
	}
}

func TestParseExampleConfig(t *testing.T) {
	raw, err := os.ReadFile(filepath.Join("..", "..", "..", "config", "config.example.json"))
	if err != nil {
		t.Skip(err)
	}
	// the placeholder password is refused until edited
	if _, err := Parse("config.example.json", raw); err == nil || !strings.Contains(err.Error(), "weak password") {
		t.Fatalf("example password accepted: %v", err)
	}
	edited := strings.Replace(string(raw), "change-me-to-a-long-passphrase", "velvet-harbor-orbit-lantern", 1)
	c, err := Parse("config.example.json", []byte(edited))
	if err != nil {
		t.Fatal(err)
	}
	if c.PublicAddress != "clip.example.com:7443" || !c.NeedsHashing() {
		t.Fatalf("%+v", c)
	}
	ns := c.Namespace("family")
	if ns.Password == "" || ns.Argon2 != e2e.DefaultArgon2 || ns.Pwv != "" {
		t.Fatalf("%+v", ns)
	}
}

func TestParseFull(t *testing.T) {
	src := `{
  "$schema": "./config.schema.json",
  "listen": "0.0.0.0:9000",
  "public_address": "[::1]:9000",
  "tls": {"mode": "files", "cert_file": "/c.pem", "key_file": "/k.pem"},
  "limits": {"max_clip_mb": 5, "max_text_kb": 64, "history_size": 1, "clip_ttl_hours": 2,
             "login_attempts_per_minute": 9, "max_devices_per_namespace": 3,
             "max_file_mb": 7, "file_ttl_hours": 3, "files_quota_mb": 70},
  "tokens": {"access_ttl_minutes": 1, "refresh_ttl_days": 2},
  "log": {"level": "debug", "format": "json"},
  "namespaces": [
    {"name": "a", "password": "long enough passphrase here", "argon2": {"memory_kib": 32768, "iterations": 2, "parallelism": 1}},
    {"name": "b", "password": "tiny1", "allow_weak_password": true}
  ]
}`
	c, err := Parse("c.json", []byte(src))
	if err != nil {
		t.Fatal(err)
	}
	if c.Listen != "0.0.0.0:9000" || c.PublicAddress != "[::1]:9000" || c.TLS.CertFile != "/c.pem" || c.Log.Format != "json" {
		t.Fatalf("%+v", c)
	}
	if c.Limits.MaxFileMB != 7 || c.Limits.FileTTLHours != 3 || c.Limits.FilesQuotaMB != 70 ||
		c.MaxFileBytes() != 7<<20 || c.FilesQuotaBytes() != 70<<20 {
		t.Fatalf("file limits %+v", c.Limits)
	}
	if c.Limits.HistorySize != 1 || c.Tokens.RefreshTTLDays != 2 {
		t.Fatalf("%+v", c)
	}
	if c.Namespaces[0].Argon2.MemoryKiB != 32768 || c.Namespaces[1].Argon2 != e2e.DefaultArgon2 {
		t.Fatalf("%+v", c.Namespaces)
	}
	found := false
	for _, w := range c.Warnings {
		if strings.Contains(w, `"b"`) && strings.Contains(w, "weak") {
			found = true
		}
		if strings.Contains(w, "tiny1") {
			t.Fatalf("warning leaks the password: %s", w)
		}
	}
	if !found {
		t.Fatalf("expected weak password warning: %v", c.Warnings)
	}
}

func TestParseErrors(t *testing.T) {
	cases := []struct {
		name string
		src  string
		want string // substring of the error, including position
	}{
		{"syntax", "{\n  \"namespaces\": [}\n", `c.json:2:18: unexpected character`},
		{"not object", `[]`, `c.json:1:1: config must be a JSON object`},
		{"unknown top", "{\n  \"namespaces\": [],\n  \"lisen\": \":1\"\n}", `c.json:3:3: unknown field "lisen"`},
		{"missing namespaces", `{}`, `c.json:1:1: missing required field "namespaces"`},
		{"namespaces type", `{"namespaces": {}}`, `c.json:1:16: namespaces: expected array, got object`},
		{"schema type", `{"$schema": 1, "namespaces": []}`, `c.json:1:13: $schema: expected string, got number`},
		{"exactly one", "{\"namespaces\": [\n  {\"name\": \"a\", \"password\": \"x\"},\n  {\"name\": \"work\"}\n]}",
			`c.json:3:3: namespaces[1] "work": exactly one of "password" or "password_hash" is required`},
		{"both", `{"namespaces": [{"name": "a", "password": "x", "password_hash": "` + validHash + `"}]}`,
			`namespaces[0] "a": exactly one of "password" or "password_hash" is required`},
		{"argon2 with hash", `{"namespaces": [{"name": "a", "password_hash": "` + validHash + `", "argon2": {}}]}`,
			`namespaces[0] "a": "argon2" is only allowed together with "password"`},
		{"bad name", `{"namespaces": [{"name": "Bad", "password": "x"}]}`, `c.json:1:26: namespaces[0].name: must match ^[a-z0-9][a-z0-9._-]{0,62}$`},
		{"no name", `{"namespaces": [{"password": "x"}]}`, `c.json:1:17: namespaces[0]: missing required field "name"`},
		{"dup name", "{\"namespaces\": [{\"name\": \"a\", \"password\": \"x\"},\n {\"name\": \"a\", \"password\": \"y\"}]}", `c.json:2:11: namespaces[1].name: duplicate namespace "a"`},
		{"bad hash", `{"namespaces": [{"name": "a", "password_hash": "$buffer$v1$nope"}]}`, `namespaces[0] "a".password_hash: `},
		{"empty password", `{"namespaces": [{"name": "a", "password": ""}]}`, `namespaces[0] "a".password: must not be empty`},
		{"unknown ns field", `{"namespaces": [{"name": "a", "password": "x", "pass": 1}]}`, `namespaces[0] "a": unknown field "pass"`},
		{"argon2 parallelism", `{"namespaces": [{"name": "a", "password": "x", "argon2": {"parallelism": 2}}]}`, `namespaces[0] "a".argon2.parallelism: must be 1`},
		{"argon2 memory", `{"namespaces": [{"name": "a", "password": "x", "argon2": {"memory_kib": 4}}]}`, `argon2.memory_kib: must be between 8 and 4194304`},
		{"argon2 unknown", `{"namespaces": [{"name": "a", "password": "x", "argon2": {"m": 4}}]}`, `argon2: unknown field "m"`},
		{"limit range", `{"limits": {"history_size": 0}, "namespaces": []}`, `c.json:1:29: limits.history_size: must be between 1 and 1000`},
		{"limit float", `{"limits": {"max_clip_mb": 1.5}, "namespaces": []}`, `limits.max_clip_mb: expected integer`},
		{"limit big", `{"limits": {"max_clip_mb": 1e400}, "namespaces": []}`, `limits.max_clip_mb: expected integer`},
		{"limit unknown", `{"limits": {"foo": 1}, "namespaces": []}`, `limits: unknown field "foo"`},
		{"tokens range", `{"tokens": {"access_ttl_minutes": 2000}, "namespaces": []}`, `tokens.access_ttl_minutes: must be between 1 and 1440`},
		{"log level", `{"log": {"level": "trace"}, "namespaces": []}`, `log.level: must be one of debug, info, warn, error`},
		{"log format", `{"log": {"format": "xml"}, "namespaces": []}`, `log.format: must be one of text, json`},
		{"tls mode", `{"tls": {"mode": "none"}, "namespaces": []}`, `tls.mode: must be one of self-signed, acme, files`},
		{"acme fields", `{"tls": {"mode": "acme", "domain": "x.org"}, "namespaces": []}`, `tls: mode "acme" requires "domain" and "email"`},
		{"acme email", `{"tls": {"mode": "acme", "domain": "x.org", "email": "nope"}, "namespaces": []}`, `tls.email: invalid e-mail address`},
		{"files fields", `{"tls": {"mode": "files"}, "namespaces": []}`, `tls: mode "files" requires "cert_file" and "key_file"`},
		{"listen", `{"listen": "nope", "namespaces": []}`, `listen: must be host:port`},
		{"listen port", `{"listen": ":99999", "namespaces": []}`, `listen: must be host:port`},
		{"public address", `{"public_address": "a b:1", "namespaces": []}`, `public_address: must be host:port`},
		{"public port", `{"public_address": "a:0", "namespaces": []}`, `public_address: must be host:port`},
		{"null", `{"listen": null, "namespaces": []}`, `listen: expected string, got null`},
		{"ns item type", `{"namespaces": [1]}`, `namespaces[0]: expected object, got number`},
		{"negative", `{"limits": {"clip_ttl_hours": -1}, "namespaces": []}`, `limits.clip_ttl_hours: must be between 1 and`},
	}
	for _, c := range cases {
		_, err := Parse("c.json", []byte(c.src))
		if err == nil {
			t.Errorf("%s: expected error", c.name)
			continue
		}
		if !strings.Contains(err.Error(), c.want) {
			t.Errorf("%s:\n got: %v\nwant: %s", c.name, err, c.want)
		}
	}
}

func TestParseErrorListsAll(t *testing.T) {
	_, err := Parse("c.json", []byte(`{"listen": 1, "log": {"level": "x"}, "namespaces": []}`))
	if err == nil || strings.Count(err.Error(), "c.json:") != 2 {
		t.Fatalf("want two errors, got %v", err)
	}
	var list ErrorList
	if el, ok := err.(ErrorList); ok {
		list = el
	}
	if len(list) != 2 || list[0].Line != 1 || list[0].Col != 12 {
		t.Fatalf("list %+v", list)
	}
}

func TestParseWeakPassword(t *testing.T) {
	for _, c := range []struct {
		src, want string
	}{
		{`{"namespaces": [{"name": "a", "password": "tiny1"}]}`, `c.json:1:17: namespaces[0] "a": weak password (shorter than 12 characters`},
		{`{"namespaces": [{"name": "a", "password": "change-me-to-a-long-passphrase"}]}`, "placeholder password"},
		{`{"namespaces": [{"name": "a", "password": "coral-tiger-lamp-orbit-velvet"}]}`, "example password from the documentation"},
		{`{"namespaces": [{"name": "a", "password": "tiny1", "allow_weak_password": false}]}`, "weak password"},
		{`{"namespaces": [{"name": "a", "password": "tiny1", "allow_weak_password": 1}]}`, "allow_weak_password: expected boolean"},
	} {
		_, err := Parse("c.json", []byte(c.src))
		if err == nil || !strings.Contains(err.Error(), c.want) || strings.Contains(err.Error(), "tiny1") {
			t.Errorf("%s: %v", c.src, err)
		}
	}
	// opt-out: accepted with a warning; allowed (and ignored) with a hash
	c, err := Parse("c.json", []byte(`{"namespaces": [{"name": "a", "password": "tiny1", "allow_weak_password": true},
		{"name": "b", "password_hash": "`+validHash+`", "allow_weak_password": true}]}`))
	if err != nil || !c.Namespaces[0].AllowWeakPassword || len(c.Warnings) == 0 || !strings.Contains(c.Warnings[0], "weak password") {
		t.Fatalf("%v %v", err, c)
	}
}

func TestParseErrorNeverLeaksPassword(t *testing.T) {
	src := `{"namespaces": [{"name": "a", "password": "hunter2-secret", "password_hash": "x"}]}`
	_, err := Parse("c.json", []byte(src))
	if err == nil || strings.Contains(err.Error(), "hunter2-secret") {
		t.Fatalf("err %v", err)
	}
}

func TestLoad(t *testing.T) {
	dir := t.TempDir()
	if _, err := Load(filepath.Join(dir, "missing.json")); err == nil || !strings.Contains(err.Error(), "config.example.json") {
		t.Fatalf("missing file: %v", err)
	}
	p := filepath.Join(dir, "config.json")
	if err := os.WriteFile(p, []byte(`{"namespaces":[]}`), 0o600); err != nil {
		t.Fatal(err)
	}
	c, err := Load(p)
	if err != nil {
		t.Fatal(err)
	}
	if c.Path != p || len(c.Namespaces) != 0 || len(c.Warnings) == 0 {
		t.Fatalf("%+v", c)
	}
}
