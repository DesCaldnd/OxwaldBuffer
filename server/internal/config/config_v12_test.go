package config

import (
	"encoding/json"
	"os"
	"path/filepath"
	"reflect"
	"sort"
	"strings"
	"testing"
	"time"

	"buffer/server/pkg/e2e"
)

func v12Config(extra, nsExtra string) string {
	if extra != "" {
		extra += ","
	}
	if nsExtra != "" {
		nsExtra = "," + nsExtra
	}
	return `{` + extra + `"namespaces":[{"name":"a","password_hash":"` + validHash + `"` + nsExtra + `},` +
		`{"name":"b","password_hash":"` + validHash + `"}]}`
}

func TestNamespaceSettingsDefaults(t *testing.T) {
	c, err := Parse("c.json", []byte(v12Config("", "")))
	if err != nil {
		t.Fatal(err)
	}
	for _, name := range []string{"a", "b", "unknown"} {
		if got := c.EffectiveLimits(name); got != c.Limits {
			t.Fatalf("%s: %+v != %+v", name, got, c.Limits)
		}
	}
	a := c.Namespace("a")
	if a.HideMetadata || a.KeyRotationDays != 0 {
		t.Fatalf("%+v", a)
	}
	if c.Limits.MaxPinned != 50 || c.Limits.UploadResumeHours != 24 || c.Limits.UploadResume() != 24*time.Hour {
		t.Fatalf("%+v", c.Limits)
	}
}

func TestNamespaceOverrides(t *testing.T) {
	// The global object comes after the namespaces: overrides still apply on
	// top of it, and non-overridden keys inherit it.
	src := `{"namespaces":[{"name":"a","password_hash":"` + validHash + `","hide_metadata":true,"key_rotation_days":30,
	"limits":{"max_clip_mb":1,"max_text_kb":2,"history_size":3,"clip_ttl_hours":4,"max_devices_per_namespace":5,
	"max_file_mb":6,"file_ttl_hours":7,"files_quota_mb":8,"max_pinned":0,"upload_resume_hours":0}},
	{"name":"b","password_hash":"` + validHash + `","limits":{"history_size":99}}],
	"limits":{"history_size":10,"max_pinned":7,"upload_resume_hours":48,"login_attempts_per_minute":3}}`
	c, err := Parse("c.json", []byte(src))
	if err != nil {
		t.Fatal(err)
	}
	a := c.EffectiveLimits("a")
	want := Limits{MaxClipMB: 1, MaxTextKB: 2, HistorySize: 3, ClipTTLHours: 4, LoginAttemptsPerMinute: 3, MaxDevicesPerNamespace: 5,
		MaxFileMB: 6, FileTTLHours: 7, FilesQuotaMB: 8, MaxPinned: 0, UploadResumeHours: 0}
	if a != want {
		t.Fatalf("a: %+v", a)
	}
	if a.MaxClipBytes() != 1<<20 || a.MaxTextBytes() != 2<<10 || a.MaxFileBytes() != 6<<20 || a.FilesQuotaBytes() != 8<<20 ||
		a.ClipTTL() != 4*time.Hour || a.FileTTL() != 7*time.Hour || a.UploadResume() != 0 {
		t.Fatalf("a bytes: %+v", a)
	}
	b := c.EffectiveLimits("b")
	if b.HistorySize != 99 || b.MaxPinned != 7 || b.UploadResumeHours != 48 || b.MaxClipMB != 20 || b.LoginAttemptsPerMinute != 3 {
		t.Fatalf("b: %+v", b)
	}
	if u := c.EffectiveLimits("zzz"); u.HistorySize != 10 {
		t.Fatalf("unknown: %+v", u)
	}
	if ns := c.Namespace("a"); !ns.HideMetadata || ns.KeyRotationDays != 30 {
		t.Fatalf("%+v", ns)
	}
}

func TestNamespaceSettingsErrors(t *testing.T) {
	cases := []struct{ extra, nsExtra, want string }{
		{``, `"limits":{"login_attempts_per_minute":3}`, `c.json:1:157: namespaces[0] "a".limits.login_attempts_per_minute: can only be set in the global "limits"`},
		{``, `"limits":{"history_size":0}`, `namespaces[0] "a".limits.history_size: must be between 1 and 1000`},
		{``, `"limits":{"max_pinned":1001}`, `namespaces[0] "a".limits.max_pinned: must be between 0 and 1000`},
		{``, `"limits":{"upload_resume_hours":169}`, `namespaces[0] "a".limits.upload_resume_hours: must be between 0 and 168`},
		{``, `"limits":{"bogus":1}`, `namespaces[0] "a".limits: unknown field "bogus"`},
		{``, `"limits":[]`, `namespaces[0] "a".limits: expected object, got array`},
		{``, `"limits":{"max_clip_mb":"5"}`, `namespaces[0] "a".limits.max_clip_mb: expected number, got string`},
		{``, `"hide_metadata":1`, `namespaces[0] "a".hide_metadata: expected bool`},
		{``, `"key_rotation_days":3651`, `namespaces[0] "a".key_rotation_days: must be between 0 and 3650`},
		{``, `"key_rotation_days":-1`, `namespaces[0] "a".key_rotation_days: must be between 0 and 3650`},
		{`"limits":{"max_pinned":-1}`, ``, `limits.max_pinned: must be between 0 and 1000`},
		{`"limits":{"upload_resume_hours":200}`, ``, `limits.upload_resume_hours: must be between 0 and 168`},
	}
	for _, tc := range cases {
		_, err := Parse("c.json", []byte(v12Config(tc.extra, tc.nsExtra)))
		if err == nil || !strings.Contains(err.Error(), tc.want) {
			t.Errorf("%s %s: got %v, want %q", tc.extra, tc.nsExtra, err, tc.want)
		}
	}
}

// TestSchemaConsistency keeps config/config.schema.json and the parser in
// sync: every limits key with its range and default, the per-namespace keys,
// and the keys the parser accepts.
func TestSchemaConsistency(t *testing.T) {
	raw, err := os.ReadFile(filepath.Join("..", "..", "..", "config", "config.schema.json"))
	if err != nil {
		t.Skip(err)
	}
	type prop struct {
		Default *json.RawMessage `json:"default"`
		Minimum *int             `json:"minimum"`
		Maximum *int             `json:"maximum"`
	}
	var schema struct {
		Properties map[string]json.RawMessage `json:"properties"`
		Defs       struct {
			Limits struct {
				Properties map[string]prop `json:"properties"`
			} `json:"limits"`
			Namespace struct {
				Properties map[string]json.RawMessage `json:"properties"`
			} `json:"namespace"`
		} `json:"$defs"`
	}
	if err := json.Unmarshal(raw, &schema); err != nil {
		t.Fatal(err)
	}
	var schemaKeys, parserKeys []string
	for k := range schema.Defs.Limits.Properties {
		schemaKeys = append(schemaKeys, k)
	}
	for _, lf := range limitFields {
		parserKeys = append(parserKeys, lf.key)
	}
	sort.Strings(schemaKeys)
	sort.Strings(parserKeys)
	if !reflect.DeepEqual(schemaKeys, parserKeys) {
		t.Fatalf("limits keys: schema %v, parser %v", schemaKeys, parserKeys)
	}
	def := defaults()
	for _, lf := range limitFields {
		p := schema.Defs.Limits.Properties[lf.key]
		var d int
		if p.Default == nil || json.Unmarshal(*p.Default, &d) != nil || d != *lf.field(&def.Limits) {
			t.Errorf("%s: schema default differs from parser default %d", lf.key, *lf.field(&def.Limits))
		}
		if p.Minimum == nil || *p.Minimum != lf.lo {
			t.Errorf("%s: schema minimum %v, parser %d", lf.key, p.Minimum, lf.lo)
		}
		if p.Maximum != nil && *p.Maximum != lf.hi {
			t.Errorf("%s: schema maximum %d, parser %d", lf.key, *p.Maximum, lf.hi)
		}
	}
	// Every namespace key of the schema is accepted by the parser.
	nsVals := map[string]string{
		"limits": `{"history_size":2}`, "hide_metadata": `true`, "key_rotation_days": `30`, "allow_weak_password": `true`,
	}
	for k := range schema.Defs.Namespace.Properties {
		switch k {
		case "name", "password_hash":
			continue // always present below
		case "password", "argon2":
			continue // exclusive with password_hash; covered by other tests
		}
		v, ok := nsVals[k]
		if !ok {
			t.Errorf("schema namespace key %q not covered by this test", k)
			continue
		}
		src := `{"namespaces":[{"name":"a","password_hash":"` + validHash + `","` + k + `":` + v + `}]}`
		if _, err := Parse("c.json", []byte(src)); err != nil {
			t.Errorf("namespace key %q: %v", k, err)
		}
	}
	for _, k := range []string{"listen", "public_address", "tls", "limits", "tokens", "log", "file_storage", "namespaces", "$schema"} {
		if _, ok := schema.Properties[k]; !ok {
			t.Errorf("schema lacks top-level %q", k)
		}
	}
}

func TestExampleConfigV12Keys(t *testing.T) {
	raw, err := os.ReadFile(filepath.Join("..", "..", "..", "config", "config.example.json"))
	if err != nil {
		t.Skip(err)
	}
	edited := strings.Replace(string(raw), "change-me-to-a-long-passphrase", "velvet-harbor-orbit-lantern", 1)
	c, err := Parse("config.example.json", []byte(edited))
	if err != nil {
		t.Fatal(err)
	}
	if c.Limits.MaxPinned != 50 || c.Limits.UploadResumeHours != 24 {
		t.Fatalf("%+v", c.Limits)
	}
	if l := c.EffectiveLimits("family"); l != c.Limits {
		t.Fatalf("family: %+v", l)
	}
	// The auto-hash rewrite keeps the v1.2 namespace keys.
	out, _, err := c.HashPasswords(func(string, string, e2e.Argon2Params) ([]byte, error) { return make([]byte, 16), nil })
	if err != nil {
		t.Fatal(err)
	}
	for _, k := range []string{`"hide_metadata": false`, `"key_rotation_days": 0`, `"limits": { "history_size": 20 }`} {
		if !strings.Contains(string(out), k) {
			t.Fatalf("rewrite lost %s:\n%s", k, out)
		}
	}
}
