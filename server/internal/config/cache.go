package config

import (
	"fmt"
	"net"
	"os"
	"path/filepath"
	"strings"
	"time"
)

// Cache is the optional hot cache of recent ciphertext (README §6.6).
// Changes require a restart.
type Cache struct {
	Redis RedisCache
}

// RedisCache is cache.redis. The zero value (no "redis" object) disables
// the cache.
type RedisCache struct {
	// Addr is host:port of the Redis (or Valkey) server; "" = disabled.
	Addr string
	// PasswordFile is an absolute path of a file holding the password
	// (trimmed); empty = no AUTH.
	PasswordFile string
	DB           int
	// ClipTTL / FileTTL cap how long an item stays cached; the item's own
	// expiry (clip TTL, sensitive TTL, file TTL) is always respected.
	ClipTTL, FileTTL time.Duration
	// MaxClipBytes / MaxFileBytes: larger items (ciphertext) are not cached;
	// 0 disables caching of that kind.
	MaxClipBytes, MaxFileBytes int
	// OpTimeout bounds every Redis operation.
	OpTimeout time.Duration
}

// Defaults of cache.redis.
const (
	DefaultCacheTTL        = 24 * time.Hour
	DefaultCacheMaxBytes   = 1 << 20
	DefaultCacheOpTimeout  = 50 * time.Millisecond
	maxCacheItemBytes      = 64 << 20
	minCacheTTL            = time.Minute
	maxCacheTTL            = 30 * 24 * time.Hour
	maxCacheOpTimeout      = 5 * time.Second
	minCacheOpTimeout      = time.Millisecond
	maxRedisDB             = 255
	redisPasswordMaxLength = 4096
)

// Enabled reports whether the Redis cache is configured.
func (r RedisCache) Enabled() bool { return r.Addr != "" }

// String never reveals the password.
func (r RedisCache) String() string {
	if !r.Enabled() {
		return "redis cache disabled"
	}
	return fmt.Sprintf("redis cache addr=%s db=%d auth=%t clip_ttl=%s file_ttl=%s max_clip_bytes=%d max_file_bytes=%d op_timeout=%s",
		r.Addr, r.DB, r.PasswordFile != "", r.ClipTTL, r.FileTTL, r.MaxClipBytes, r.MaxFileBytes, r.OpTimeout)
}

// Password reads PasswordFile ("" without one). Errors never contain the
// password.
func (r RedisCache) Password() (string, error) {
	if r.PasswordFile == "" {
		return "", nil
	}
	raw, err := os.ReadFile(r.PasswordFile)
	if err != nil {
		return "", fmt.Errorf("cache.redis.password_file: %w", err)
	}
	pw := strings.TrimSpace(string(raw))
	switch {
	case pw == "":
		return "", fmt.Errorf("cache.redis.password_file %s is empty", r.PasswordFile)
	case len(pw) > redisPasswordMaxLength:
		return "", fmt.Errorf("cache.redis.password_file %s: password longer than %d bytes", r.PasswordFile, redisPasswordMaxLength)
	}
	return pw, nil
}

func (d *decoder) duration(m member, path string, lo, hi time.Duration, dst *time.Duration) {
	if !d.expect(m.val, kindString, path) {
		return
	}
	v, err := time.ParseDuration(m.val.str)
	if err != nil {
		d.errAt(m.val.start, "%s: expected a duration such as \"24h\" or \"50ms\"", path)
		return
	}
	if v < lo || v > hi {
		d.errAt(m.val.start, "%s: must be between %s and %s", path, lo, hi)
		return
	}
	*dst = v
}

func (d *decoder) cache(m member, c *Cache) {
	if !d.expect(m.val, kindObject, "cache") {
		return
	}
	d.fields(m.val, "cache", map[string]func(member){
		"redis": func(f member) { d.redisCache(f, &c.Redis) },
	})
}

func (d *decoder) redisCache(m member, r *RedisCache) {
	if !d.expect(m.val, kindObject, "cache.redis") {
		return
	}
	*r = RedisCache{ClipTTL: DefaultCacheTTL, FileTTL: DefaultCacheTTL, MaxClipBytes: DefaultCacheMaxBytes,
		MaxFileBytes: DefaultCacheMaxBytes, OpTimeout: DefaultCacheOpTimeout}
	sawAddr := false
	d.fields(m.val, "cache.redis", map[string]func(member){
		"addr": func(f member) {
			sawAddr = true
			if !d.expect(f.val, kindString, "cache.redis.addr") {
				return
			}
			host, port, err := net.SplitHostPort(f.val.str)
			if err != nil || host == "" || !validPort(port) || port == "0" {
				d.errAt(f.val.start, "cache.redis.addr: must be host:port, e.g. \"redis:6379\"")
				return
			}
			r.Addr = f.val.str
		},
		"password_file": func(f member) {
			if !d.expect(f.val, kindString, "cache.redis.password_file") {
				return
			}
			if !filepath.IsAbs(f.val.str) {
				d.errAt(f.val.start, "cache.redis.password_file: must be an absolute path")
				return
			}
			r.PasswordFile = filepath.Clean(f.val.str)
		},
		"db":             func(f member) { d.intIn(f, "cache.redis.db", 0, maxRedisDB, &r.DB) },
		"clip_ttl":       func(f member) { d.duration(f, "cache.redis.clip_ttl", minCacheTTL, maxCacheTTL, &r.ClipTTL) },
		"file_ttl":       func(f member) { d.duration(f, "cache.redis.file_ttl", minCacheTTL, maxCacheTTL, &r.FileTTL) },
		"max_clip_bytes": func(f member) { d.intIn(f, "cache.redis.max_clip_bytes", 0, maxCacheItemBytes, &r.MaxClipBytes) },
		"max_file_bytes": func(f member) { d.intIn(f, "cache.redis.max_file_bytes", 0, maxCacheItemBytes, &r.MaxFileBytes) },
		"op_timeout": func(f member) {
			d.duration(f, "cache.redis.op_timeout", minCacheOpTimeout, maxCacheOpTimeout, &r.OpTimeout)
		},
	})
	if !sawAddr {
		d.errAt(m.val.start, "cache.redis: missing required field \"addr\"")
	}
}
