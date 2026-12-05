package grpcserver

import (
	"context"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/alicebob/miniredis/v2"

	"buffer/server/internal/cache"
	"buffer/server/internal/config"
)

func TestAppHotCache(t *testing.T) {
	mr := miniredis.RunT(t)
	mr.RequireAuth("redis-pass-0123456789")
	pwFile := filepath.Join(t.TempDir(), "redis.password")
	if err := os.WriteFile(pwFile, []byte("redis-pass-0123456789\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	a, _, logs, _, _ := startApp(t, `{"cache": {"redis": {"addr": "`+mr.Addr()+`", "password_file": `+strconv.Quote(pwFile)+`}}, "namespaces": []}`)
	if a.cache == nil {
		t.Fatal("cache not created")
	}
	at := time.Unix(1, 2)
	a.cache.Put(cache.KindClip, "family", "c1", cache.Entry{ReceivedAt: at, Chunks: [][]byte{[]byte("ct")}}, time.Minute)
	a.cache.Wait()
	if c, ok := a.cache.Get(context.Background(), cache.KindClip, "family", "c1", at); !ok || string(c[0]) != "ct" {
		t.Fatalf("authenticated round trip: %q %v", c, ok)
	}
	keys := mr.Keys()
	if len(keys) != 1 || !strings.HasPrefix(keys[0], "buffer:") || !strings.HasSuffix(keys[0], ":family:c:c1") {
		t.Fatalf("keys %v", keys)
	}
	if l := logs.String(); !strings.Contains(l, "hot cache enabled") || strings.Contains(l, "redis-pass") {
		t.Fatalf("logs: %s", l)
	}
	mfs, err := a.Metrics().Registry().Gather()
	if err != nil {
		t.Fatal(err)
	}
	found := false
	for _, mf := range mfs {
		found = found || mf.GetName() == "buffer_cache_requests_total"
	}
	if !found {
		t.Fatal("buffer_cache_requests_total not exported")
	}
	// Readiness does not depend on Redis.
	mr.Close()
	for name, err := range runChecks(a) {
		if strings.Contains(name, "cache") || strings.Contains(name, "redis") {
			t.Errorf("readiness check %q", name)
		}
		if err != nil && name != "serving" {
			t.Errorf("check %s: %v", name, err)
		}
	}
}

func TestAppHotCacheStartup(t *testing.T) {
	// An unreachable Redis does not prevent the start (fail-open).
	a := newApp(t, `{"cache": {"redis": {"addr": "127.0.0.1:1"}}, "namespaces": []}`)
	if a.cache == nil {
		t.Fatal("cache not created")
	}
	a.shutdown()
	a.lis.Close()
	// An unreadable password file does.
	dir := t.TempDir()
	p := filepath.Join(dir, "c.json")
	os.WriteFile(p, []byte(`{"cache": {"redis": {"addr": "redis:6379", "password_file": "/nonexistent/redis.password"}}, "namespaces": []}`), 0o600)
	_, err := New(Options{ConfigPath: p, DataDir: filepath.Join(dir, "data"), Version: "test", LogOutput: &lockedBuf{}, ListenOverride: "127.0.0.1:0"})
	if err == nil || !strings.Contains(err.Error(), "cache.redis.password_file") {
		t.Fatalf("err %v", err)
	}
}

func TestAppHotCacheRestartWarning(t *testing.T) {
	logs := &lockedBuf{}
	a := newApp(t, `{"namespaces":[]}`)
	defer func() { a.shutdown(); a.lis.Close() }()
	a.log = NewLogger(config.Log{}, logs, a.level)
	c, err := config.Parse("c.json", []byte(`{"cache": {"redis": {"addr": "redis:6379"}}, "namespaces":[]}`))
	if err != nil {
		t.Fatal(err)
	}
	a.apply(c)
	if l := logs.String(); !strings.Contains(l, `changes of \"cache\" take effect after a restart`) {
		t.Fatalf("logs: %s", l)
	}
}
