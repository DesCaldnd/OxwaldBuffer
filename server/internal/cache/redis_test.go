package cache

import (
	"bytes"
	"context"
	"fmt"
	"sync"
	"testing"
	"time"

	"github.com/alicebob/miniredis/v2"
)

// countingObserver records cache metrics.
type countingObserver struct {
	mu    sync.Mutex
	req   map[string]int // kind/result
	bytes map[string]int
}

func newObserver() *countingObserver {
	return &countingObserver{req: map[string]int{}, bytes: map[string]int{}}
}

func (o *countingObserver) CacheRequest(kind, result string) {
	o.mu.Lock()
	defer o.mu.Unlock()
	o.req[kind+"/"+result]++
}

func (o *countingObserver) CacheBytes(kind string, n int) {
	o.mu.Lock()
	defer o.mu.Unlock()
	o.bytes[kind] += n
}

func (o *countingObserver) get(k string) int {
	o.mu.Lock()
	defer o.mu.Unlock()
	return o.req[k]
}

type fakeClock struct {
	mu sync.Mutex
	t  time.Time
}

func (c *fakeClock) Now() time.Time      { c.mu.Lock(); defer c.mu.Unlock(); return c.t }
func (c *fakeClock) Add(d time.Duration) { c.mu.Lock(); c.t = c.t.Add(d); c.mu.Unlock() }

func newTestRedis(t *testing.T, mr *miniredis.Miniredis, mod ...func(*RedisOptions)) (*Redis, *countingObserver) {
	t.Helper()
	obs := newObserver()
	o := RedisOptions{Addr: mr.Addr(), OpTimeout: 200 * time.Millisecond, KeyPrefix: "buffer:test:", Observer: obs}
	for _, f := range mod {
		f(&o)
	}
	r := NewRedis(o)
	t.Cleanup(func() { _ = r.Close() })
	return r, obs
}

var at = time.Date(2026, 10, 1, 12, 0, 0, 123456789, time.UTC)

func entry(chunks ...string) Entry {
	e := Entry{ReceivedAt: at}
	for _, c := range chunks {
		e.Chunks = append(e.Chunks, []byte(c))
	}
	return e
}

func TestEncodeDecode(t *testing.T) {
	for _, e := range []Entry{entry(), entry(""), entry("a"), entry("chunk-0", "", "chunk-2")} {
		got, err := decode(encode(e))
		if err != nil || !got.ReceivedAt.Equal(e.ReceivedAt) || len(got.Chunks) != len(e.Chunks) {
			t.Fatalf("round trip %v: %+v %v", e, got, err)
		}
		for i := range e.Chunks {
			if !bytes.Equal(got.Chunks[i], e.Chunks[i]) {
				t.Fatalf("chunk %d: %q", i, got.Chunks[i])
			}
		}
	}
	good := encode(entry("abc", "de"))
	for name, b := range map[string][]byte{
		"empty": nil, "version": append([]byte{9}, good[1:]...), "short": good[:12],
		"truncated": good[:len(good)-1], "trailing": append(bytes.Clone(good), 0),
		"huge count": append(append(bytes.Clone(good[:9]), 0xff, 0xff, 0xff, 0xff), good[13:]...),
	} {
		if _, err := decode(b); err == nil {
			t.Errorf("%s: decoded", name)
		}
	}
}

func TestInstancePrefix(t *testing.T) {
	a, b := InstancePrefix([]byte("secret-a")), InstancePrefix([]byte("secret-b"))
	if a == b || len(a) != len("buffer:")+16+1 || a != InstancePrefix([]byte("secret-a")) {
		t.Fatalf("prefixes %q %q", a, b)
	}
	if bytes.Contains([]byte(a), []byte("secret")) {
		t.Fatal("prefix reveals the secret")
	}
}

func TestRedisHitMissTTLDelete(t *testing.T) {
	mr := miniredis.RunT(t)
	r, obs := newTestRedis(t, mr)
	ctx := context.Background()
	if _, ok := r.Get(ctx, KindClip, "family", "c1", at); ok {
		t.Fatal("hit on empty cache")
	}
	r.Put(KindClip, "family", "c1", entry("one", "two"), time.Hour)
	r.Put(KindFile, "family", "c1", entry("file"), time.Hour) // same id, other kind
	r.Put(KindClip, "work", "c1", entry("work"), time.Hour)
	r.Put(KindClip, "family", "c0", entry("zero"), 0) // no TTL: not stored
	r.Wait()
	chunks, ok := r.Get(ctx, KindClip, "family", "c1", at)
	if !ok || len(chunks) != 2 || string(chunks[0]) != "one" || string(chunks[1]) != "two" {
		t.Fatalf("get: %q %v", chunks, ok)
	}
	if c, ok := r.Get(ctx, KindFile, "family", "c1", at); !ok || string(c[0]) != "file" {
		t.Fatalf("file kind: %q %v", c, ok)
	}
	if c, ok := r.Get(ctx, KindClip, "work", "c1", at); !ok || string(c[0]) != "work" {
		t.Fatalf("namespace isolation: %q %v", c, ok)
	}
	if _, ok := r.Get(ctx, KindClip, "family", "c0", at); ok {
		t.Fatal("ttl 0 stored")
	}
	// Bound to received_at: a re-created item with the same id misses.
	if _, ok := r.Get(ctx, KindClip, "family", "c1", at.Add(time.Nanosecond)); ok {
		t.Fatal("hit for another received_at")
	}
	if ttl := mr.TTL("buffer:test:family:c:c1"); ttl <= 59*time.Minute || ttl > time.Hour {
		t.Fatalf("ttl %v", ttl)
	}
	mr.FastForward(time.Hour + time.Second)
	if _, ok := r.Get(ctx, KindClip, "family", "c1", at); ok {
		t.Fatal("hit after ttl")
	}
	r.Put(KindClip, "family", "c2", entry("x"), time.Hour)
	r.Put(KindClip, "family", "c3", entry("y"), time.Hour)
	r.Delete(KindClip, "family", "c2", "c3")
	r.Wait()
	if mr.Exists("buffer:test:family:c:c2") || mr.Exists("buffer:test:family:c:c3") {
		t.Fatal("deleted keys exist")
	}
	if obs.get("clip/hit") != 2 || obs.get("file/hit") != 1 || obs.get("clip/miss") != 4 || obs.get("clip/error") != 0 {
		t.Fatalf("metrics %v", obs.req)
	}
	if obs.bytes[KindClip] != len("onetwo")+len("work") {
		t.Fatalf("bytes %v", obs.bytes)
	}
}

func TestRedisDeleteNamespace(t *testing.T) {
	mr := miniredis.RunT(t)
	r, _ := newTestRedis(t, mr)
	for i := range 600 {
		r.Put(KindClip, "family", fmt.Sprintf("c%d", i), entry("x"), time.Hour)
	}
	r.Put(KindFile, "family", "f", entry("x"), time.Hour)
	r.Put(KindClip, "family.2", "c1", entry("x"), time.Hour) // prefix of another namespace name
	r.Put(KindClip, "work", "c1", entry("x"), time.Hour)
	r.Wait()
	if err := mr.Set("buffer:other:family:c:c1", "foreign"); err != nil { // another instance
		t.Fatal(err)
	}
	r.DeleteNamespace("family")
	r.Wait()
	keys := mr.Keys()
	want := []string{"buffer:other:family:c:c1", "buffer:test:family.2:c:c1", "buffer:test:work:c:c1"}
	if fmt.Sprint(keys) != fmt.Sprint(want) {
		t.Fatalf("keys left: %v", keys)
	}
}

func TestRedisCorruptEntry(t *testing.T) {
	mr := miniredis.RunT(t)
	r, obs := newTestRedis(t, mr)
	if err := mr.Set("buffer:test:family:c:c1", "garbage"); err != nil {
		t.Fatal(err)
	}
	if _, ok := r.Get(context.Background(), KindClip, "family", "c1", at); ok {
		t.Fatal("garbage served")
	}
	r.Wait()
	if mr.Exists("buffer:test:family:c:c1") || obs.get("clip/error") != 1 {
		t.Fatalf("corrupt entry kept (errors %d)", obs.get("clip/error"))
	}
}

// TestRedisFailOpen: a dead Redis turns lookups into fast misses; after
// BreakerThreshold failures the breaker stops calling it until the
// cooldown has passed, and the cache recovers when Redis is back.
func TestRedisFailOpen(t *testing.T) {
	mr := miniredis.RunT(t)
	clock := &fakeClock{t: time.Now()}
	r, obs := newTestRedis(t, mr, func(o *RedisOptions) {
		o.OpTimeout = 50 * time.Millisecond
		o.BreakerThreshold = 3
		o.BreakerCooldown = time.Minute
		o.Now = clock.Now
	})
	ctx := context.Background()
	r.Put(KindClip, "family", "c1", entry("x"), time.Hour)
	r.Wait()
	mr.Close()
	for i := range 3 {
		start := time.Now()
		if _, ok := r.Get(ctx, KindClip, "family", "c1", at); ok {
			t.Fatal("hit with Redis down")
		}
		if d := time.Since(start); d > time.Second {
			t.Fatalf("lookup %d took %v", i, d)
		}
	}
	if r.br.allow() {
		t.Fatal("breaker still closed after 3 failures")
	}
	// Open breaker: no call at all (instant), still counted.
	for range 100 {
		r.Get(ctx, KindClip, "family", "c1", at)
		r.Put(KindClip, "family", "c2", entry("y"), time.Hour)
		r.Delete(KindFile, "family", "f")
	}
	r.Wait()
	if obs.get("clip/error") != 3+100+100 || obs.get("file/error") != 100 {
		t.Fatalf("errors %v", obs.req)
	}
	if err := mr.Restart(); err != nil {
		t.Fatal(err)
	}
	if _, ok := r.Get(ctx, KindClip, "family", "c1", at); ok {
		t.Fatal("served while the breaker is open")
	}
	clock.Add(time.Minute)
	r.Put(KindClip, "family", "c3", entry("z"), time.Hour)
	r.Wait()
	if c, ok := r.Get(ctx, KindClip, "family", "c3", at); !ok || string(c[0]) != "z" {
		t.Fatalf("not recovered: %q %v", c, ok)
	}
}

func TestBreaker(t *testing.T) {
	clock := &fakeClock{t: time.Now()}
	b := &breaker{threshold: 2, cooldown: time.Minute, now: clock.Now}
	fail := fmt.Errorf("down")
	if o, r := b.done(fail); o || r || !b.allow() {
		t.Fatal("opened after 1 failure")
	}
	if o, _ := b.done(fail); !o || b.allow() {
		t.Fatal("not opened after 2 failures")
	}
	clock.Add(time.Minute)
	if !b.allow() {
		t.Fatal("still open after the cooldown")
	}
	if o, _ := b.done(fail); o || b.allow() { // half-open probe failed: open again, no new "opened"
		t.Fatal("half-open failure")
	}
	clock.Add(time.Minute)
	if _, r := b.done(nil); !r || !b.allow() {
		t.Fatal("not recovered")
	}
	if _, r := b.done(nil); r {
		t.Fatal("recovered twice")
	}
}

func TestRedisQueueFull(t *testing.T) {
	mr := miniredis.RunT(t)
	r, obs := newTestRedis(t, mr, func(o *RedisOptions) { o.QueueSize = 1 })
	// Writes beyond the queue are dropped, the queued ones fail: each one
	// is counted exactly once as an error, none blocks the caller.
	mr.SetError("LOADING")
	for range 50 {
		r.Put(KindClip, "family", "c", entry("x"), time.Hour)
	}
	r.Wait()
	mr.SetError("")
	if n := obs.get("clip/error"); n != 50 {
		t.Fatalf("errors %d (dropped + failed must account for every write)", n)
	}
}

func TestRedisConcurrent(t *testing.T) {
	mr := miniredis.RunT(t)
	r, _ := newTestRedis(t, mr)
	ctx := context.Background()
	var wg sync.WaitGroup
	for g := range 8 {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for i := range 50 {
				id := fmt.Sprintf("c%d-%d", g, i%5)
				r.Put(KindClip, "family", id, entry(id), time.Hour)
				if c, ok := r.Get(ctx, KindClip, "family", id, at); ok && string(c[0]) != id {
					t.Errorf("got %q for %s", c[0], id)
				}
				if i%7 == 0 {
					r.Delete(KindClip, "family", id)
				}
			}
		}()
	}
	wg.Wait()
	r.Wait()
	if err := r.Close(); err != nil {
		t.Fatal(err)
	}
	r.Put(KindClip, "family", "late", entry("x"), time.Hour) // after Close: ignored
	if err := r.Close(); err != nil {
		t.Fatal(err)
	}
}
