package config

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestCacheRedisDefaults(t *testing.T) {
	c, err := Parse("c.json", []byte(`{"namespaces": []}`))
	if err != nil {
		t.Fatal(err)
	}
	if c.Cache.Redis.Enabled() || c.Cache.Redis != (RedisCache{}) {
		t.Fatalf("cache enabled without config: %+v", c.Cache.Redis)
	}
	c, err = Parse("c.json", []byte(`{"cache": {"redis": {"addr": "redis:6379"}}, "namespaces": []}`))
	if err != nil {
		t.Fatal(err)
	}
	want := RedisCache{Addr: "redis:6379", ClipTTL: 24 * time.Hour, FileTTL: 24 * time.Hour,
		MaxClipBytes: 1 << 20, MaxFileBytes: 1 << 20, OpTimeout: 50 * time.Millisecond}
	if c.Cache.Redis != want || !c.Cache.Redis.Enabled() {
		t.Fatalf("defaults %+v", c.Cache.Redis)
	}
	pw, err := c.Cache.Redis.Password()
	if pw != "" || err != nil {
		t.Fatalf("no password_file: %q %v", pw, err)
	}
}

func TestCacheRedisFields(t *testing.T) {
	src := `{"cache": {"redis": {"addr": "10.0.0.5:6380", "password_file": "/run/secrets/../secrets/redis", "db": 3,
		"clip_ttl": "2h", "file_ttl": "90m", "max_clip_bytes": 0, "max_file_bytes": 4194304, "op_timeout": "20ms"}}, "namespaces": []}`
	c, err := Parse("c.json", []byte(src))
	if err != nil {
		t.Fatal(err)
	}
	want := RedisCache{Addr: "10.0.0.5:6380", PasswordFile: "/run/secrets/redis", DB: 3, ClipTTL: 2 * time.Hour,
		FileTTL: 90 * time.Minute, MaxClipBytes: 0, MaxFileBytes: 4 << 20, OpTimeout: 20 * time.Millisecond}
	if c.Cache.Redis != want {
		t.Fatalf("got %+v", c.Cache.Redis)
	}
	if s := c.Cache.Redis.String(); !strings.Contains(s, "auth=true") || strings.Contains(s, "secrets") {
		t.Fatalf("String: %s", s)
	}
}

func TestCacheRedisErrors(t *testing.T) {
	cases := []struct{ name, redis, want string }{
		{"missing addr", `{}`, `cache.redis: missing required field "addr"`},
		{"bad addr", `{"addr": "redis"}`, `cache.redis.addr: must be host:port`},
		{"no host", `{"addr": ":6379"}`, `cache.redis.addr: must be host:port`},
		{"relative password", `{"addr": "r:1", "password_file": "pw"}`, `cache.redis.password_file: must be an absolute path`},
		{"db range", `{"addr": "r:1", "db": 256}`, `cache.redis.db: must be between 0 and 255`},
		{"ttl syntax", `{"addr": "r:1", "clip_ttl": "1 day"}`, `cache.redis.clip_ttl: expected a duration`},
		{"ttl number", `{"addr": "r:1", "clip_ttl": 3600}`, `cache.redis.clip_ttl: expected string, got number`},
		{"ttl range", `{"addr": "r:1", "file_ttl": "1s"}`, `cache.redis.file_ttl: must be between 1m0s and 720h0m0s`},
		{"timeout range", `{"addr": "r:1", "op_timeout": "10s"}`, `cache.redis.op_timeout: must be between 1ms and 5s`},
		{"size range", `{"addr": "r:1", "max_file_bytes": -1}`, `cache.redis.max_file_bytes: must be between 0 and 67108864`},
		{"unknown", `{"addr": "r:1", "password": "x"}`, `cache.redis: unknown field "password"`},
	}
	for _, c := range cases {
		_, err := Parse("c.json", []byte(`{"cache": {"redis": `+c.redis+`}, "namespaces": []}`))
		if err == nil || !strings.Contains(err.Error(), c.want) {
			t.Errorf("%s: got %v, want %q", c.name, err, c.want)
		}
	}
	if _, err := Parse("c.json", []byte(`{"cache": {"memcached": {}}, "namespaces": []}`)); err == nil || !strings.Contains(err.Error(), `cache: unknown field "memcached"`) {
		t.Errorf("unknown cache backend: %v", err)
	}
}

func TestCacheRedisPassword(t *testing.T) {
	dir := t.TempDir()
	p := filepath.Join(dir, "redis.password")
	if err := os.WriteFile(p, []byte("  s3cret-redis-pass\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	r := RedisCache{Addr: "r:1", PasswordFile: p}
	if pw, err := r.Password(); pw != "s3cret-redis-pass" || err != nil {
		t.Fatalf("password %q %v", pw, err)
	}
	if strings.Contains(r.String(), "s3cret") {
		t.Fatal("String reveals the password")
	}
	if err := os.WriteFile(p, []byte("\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if _, err := r.Password(); err == nil || !strings.Contains(err.Error(), "is empty") {
		t.Fatalf("empty: %v", err)
	}
	r.PasswordFile = filepath.Join(dir, "missing")
	if _, err := r.Password(); err == nil {
		t.Fatal("missing file accepted")
	}
}
