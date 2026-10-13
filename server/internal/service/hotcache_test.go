package service

import (
	"bytes"
	"context"
	"sync"
	"testing"
	"time"

	"github.com/alicebob/miniredis/v2"
	"google.golang.org/grpc/codes"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/cache"
	"buffer/server/internal/store"
	"buffer/server/pkg/e2e"
)

type cacheCounter struct {
	mu  sync.Mutex
	req map[string]int
}

func (c *cacheCounter) CacheRequest(kind, result string) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.req[kind+"/"+result]++
}
func (c *cacheCounter) CacheBytes(string, int) {}
func (c *cacheCounter) get(k string) int {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.req[k]
}

type cacheEnv struct {
	*env
	mr  *miniredis.Miniredis
	rc  *cache.Redis
	obs *cacheCounter
	a   *member
}

// newCacheEnv: an env with the Redis hot cache on a miniredis; redisExtra
// is appended to the cache.redis object, limits to the global limits.
func newCacheEnv(t *testing.T, redisExtra, limits string, opts ...envOpt) *cacheEnv {
	t.Helper()
	mr := miniredis.RunT(t)
	cfg := configJSON(`"limits":{"login_attempts_per_minute":1000`+limits+`},"cache":{"redis":{"addr":"`+mr.Addr()+`"`+redisExtra+`}}`,
		"family", familyPW, "work", workPW)
	obs := &cacheCounter{req: map[string]int{}}
	rc := cache.NewRedis(cache.RedisOptions{Addr: mr.Addr(), OpTimeout: 200 * time.Millisecond, KeyPrefix: "buffer:t:", Observer: obs})
	t.Cleanup(func() { _ = rc.Close() })
	e := newEnv(t, cfg, append([]envOpt{func(o *Options) { o.Cache = rc }}, opts...)...)
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	return &cacheEnv{env: e, mr: mr, rc: rc, obs: obs, a: a}
}

func clipKey(ns, id string) string { return "buffer:t:" + ns + ":c:" + id }
func fileKey(ns, id string) string { return "buffer:t:" + ns + ":f:" + id }

// cached waits for the queued cache writes and reports whether key exists.
func (c *cacheEnv) cached(key string) bool {
	c.rc.Wait()
	return c.mr.Exists(key)
}

func pushedChunks(msgs []*bufferv1.PushRequest) [][]byte {
	var out [][]byte
	for _, m := range msgs {
		if ch := m.GetChunk(); ch != nil {
			out = append(out, ch.Ciphertext)
		}
	}
	return out
}

func sameChunks(t *testing.T, got []e2e.Chunk, want [][]byte) {
	t.Helper()
	if len(got) != len(want) {
		t.Fatalf("%d chunks, want %d", len(got), len(want))
	}
	for i := range got {
		if !bytes.Equal(got[i].Ciphertext, want[i]) || got[i].Index != uint32(i) || got[i].IsLast != (i == len(want)-1) {
			t.Fatalf("chunk %d differs", i)
		}
	}
}

func TestHotCacheClips(t *testing.T) {
	c := newCacheEnv(t, "", `,"history_size":2`)
	a := c.a
	h, msgs := a.clipMsgs(1, bufferv1.ClipKind_CLIP_KIND_IMAGE, "image/png", randBytes(10000), 4096)
	if _, err := a.pushMsgs(msgs); err != nil {
		t.Fatal(err)
	}
	want := pushedChunks(msgs)
	// Write-through on Push, TTL capped by cache.redis.clip_ttl (24 h).
	if !c.cached(clipKey("family", h.ClipId)) {
		t.Fatal("pushed clip not cached")
	}
	if ttl := c.mr.TTL(clipKey("family", h.ClipId)); ttl <= 23*time.Hour || ttl > 24*time.Hour {
		t.Fatalf("ttl %v", ttl)
	}
	for _, id := range []string{h.ClipId, ""} { // by id and latest
		_, chunks, err := fetchAll(t, a, id)
		if err != nil {
			t.Fatal(err)
		}
		sameChunks(t, chunks, want)
	}
	if c.obs.get("clip/hit") != 2 || c.obs.get("clip/miss") != 0 {
		t.Fatalf("metrics %v", c.obs.req)
	}
	// A miss reads the store and populates the cache.
	c.mr.FlushAll()
	_, chunks, err := fetchAll(t, a, h.ClipId)
	if err != nil {
		t.Fatal(err)
	}
	sameChunks(t, chunks, want)
	if c.obs.get("clip/miss") != 1 || !c.cached(clipKey("family", h.ClipId)) {
		t.Fatalf("not populated on miss: %v", c.obs.req)
	}
	// Eviction (history_size 2) and DeleteClip invalidate.
	b := a.pushText("second").Clip.Header.ClipId
	a3 := a.pushText("third").Clip.Header.ClipId
	if c.cached(clipKey("family", h.ClipId)) {
		t.Fatal("evicted clip still cached")
	}
	if _, err := c.clips.DeleteClip(a.ctx(), &bufferv1.DeleteClipRequest{ClipId: b}); err != nil {
		t.Fatal(err)
	}
	if c.cached(clipKey("family", b)) || !c.cached(clipKey("family", a3)) {
		t.Fatal("DeleteClip did not invalidate exactly the deleted clip")
	}
}

// TestHotCacheNeverServesDeleted: the store decides visibility; an entry
// whose invalidation was lost (Redis down at the time) is never served.
func TestHotCacheNeverServesDeleted(t *testing.T) {
	c := newCacheEnv(t, "", "")
	a := c.a
	id := a.pushText("secret text").Clip.Header.ClipId
	c.rc.Wait()
	stale, err := c.mr.Get(clipKey("family", id))
	if err != nil {
		t.Fatal(err)
	}
	if _, err := c.clips.DeleteClip(a.ctx(), &bufferv1.DeleteClipRequest{ClipId: id}); err != nil {
		t.Fatal(err)
	}
	c.rc.Wait()
	if err := c.mr.Set(clipKey("family", id), stale); err != nil { // the lost invalidation
		t.Fatal(err)
	}
	_, _, err = fetchAll(t, a, id)
	expectErr(t, err, codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_CLIP_NOT_FOUND)
	if c.obs.get("clip/hit") != 0 {
		t.Fatal("deleted clip served from the cache")
	}
}

// TestHotCacheLateFillAfterDelete: a fill that read the store before a
// delete committed, but is queued after the delete's invalidation, does
// not leave the deleted ciphertext in Redis.
func TestHotCacheLateFillAfterDelete(t *testing.T) {
	c := newCacheEnv(t, "", "")
	a := c.a
	id := a.pushText("secret text").Clip.Header.ClipId
	clip, err := c.store.GetClip("family", id) // the fill's store read
	if err != nil {
		t.Fatal(err)
	}
	if _, err := c.clips.DeleteClip(a.ctx(), &bufferv1.DeleteClipRequest{ClipId: id}); err != nil {
		t.Fatal(err)
	}
	c.rc.Wait()
	c.srv.cachePutClip(clip.ClipMeta, clip.Chunks) // the late Put
	if c.cached(clipKey("family", id)) {
		t.Fatal("deleted clip written back to the cache")
	}
	// A fill of a live clip stays.
	live := a.pushText("live").Clip.Header.ClipId
	c.mr.FlushAll()
	lc, err := c.store.GetClip("family", live)
	if err != nil {
		t.Fatal(err)
	}
	c.srv.cachePutClip(lc.ClipMeta, lc.Chunks)
	if !c.cached(clipKey("family", live)) {
		t.Fatal("live clip not cached")
	}
}

func TestHotCacheSensitiveClip(t *testing.T) {
	clock := newFakeClock()
	c := newCacheEnv(t, "", "", func(o *Options) { o.Now = clock.Now })
	a := c.a
	h, _, msgs := a.sensitiveMsgs(1, bufferv1.ClipKind_CLIP_KIND_TEXT, e2e.MimeText, []byte("otp 123456"), 60)
	if _, err := a.pushMsgs(msgs); err != nil {
		t.Fatal(err)
	}
	key := clipKey("family", h.ClipId)
	if !c.cached(key) {
		t.Fatal("sensitive clip not cached")
	}
	// The Redis TTL never outlives the authenticated expiry.
	if ttl := c.mr.TTL(key); ttl <= 0 || ttl > 60*time.Second {
		t.Fatalf("sensitive ttl %v", ttl)
	}
	// Past its expiry the clip is invisible even before the janitor runs.
	clock.Add(61 * time.Second)
	_, _, err := fetchAll(t, a, h.ClipId)
	expectErr(t, err, codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_CLIP_NOT_FOUND)
	c.Sweep(context.Background())
	if c.cached(key) {
		t.Fatal("expired sensitive clip still cached after the sweep")
	}
	// The TTL left decides (pinned or not): never past the expiry, nothing
	// once expired.
	m := store.ClipMeta{Namespace: "family", ReceivedAt: clock.Now().Add(-59 * time.Second), SensitiveTTLSeconds: 60, Pinned: true}
	if ttl := c.srv.clipCacheTTL(m); ttl <= 0 || ttl > time.Second {
		t.Fatalf("ttl %v", ttl)
	}
	m.ReceivedAt = clock.Now().Add(-time.Minute)
	if ttl := c.srv.clipCacheTTL(m); ttl > 0 {
		t.Fatalf("expired clip ttl %v", ttl)
	}
}

// Sweep exposes the janitor of the env's server.
func (c *cacheEnv) Sweep(ctx context.Context) { c.srv.Sweep(ctx) }

func TestHotCacheClipExpiryAndOversize(t *testing.T) {
	clock := newFakeClock()
	c := newCacheEnv(t, `,"max_clip_bytes":2048`, `,"clip_ttl_hours":1`, func(o *Options) { o.Now = clock.Now })
	a := c.a
	small := a.pushText("small").Clip.Header.ClipId
	h, msgs := a.clipMsgs(1, bufferv1.ClipKind_CLIP_KIND_TEXT, e2e.MimeText, randBytes(4000), e2e.DefaultChunkSize)
	if _, err := a.pushMsgs(msgs); err != nil {
		t.Fatal(err)
	}
	if !c.cached(clipKey("family", small)) || c.cached(clipKey("family", h.ClipId)) {
		t.Fatal("max_clip_bytes not applied")
	}
	if ttl := c.mr.TTL(clipKey("family", small)); ttl > time.Hour {
		t.Fatalf("ttl %v beyond the clip TTL", ttl)
	}
	_, chunks, err := fetchAll(t, a, h.ClipId)
	if err != nil {
		t.Fatal(err)
	}
	sameChunks(t, chunks, pushedChunks(msgs))
	if n := c.obs.get("clip/miss") + c.obs.get("clip/hit"); n != 0 {
		t.Fatalf("oversize clip looked up in the cache (%d)", n)
	}
	clock.Add(time.Hour + time.Second)
	c.Sweep(context.Background())
	if c.cached(clipKey("family", small)) {
		t.Fatal("expired clip still cached")
	}
}

// TestHotCacheFailOpen: with Redis gone every RPC still works.
func TestHotCacheFailOpen(t *testing.T) {
	c := newCacheEnv(t, "", "")
	a := c.a
	c.mr.Close()
	h, msgs := a.clipMsgs(1, bufferv1.ClipKind_CLIP_KIND_TEXT, e2e.MimeText, []byte("still works"), e2e.DefaultChunkSize)
	if _, err := a.pushMsgs(msgs); err != nil {
		t.Fatal(err)
	}
	for range 3 {
		_, chunks, err := fetchAll(t, a, h.ClipId)
		if err != nil {
			t.Fatal(err)
		}
		sameChunks(t, chunks, pushedChunks(msgs))
	}
	f := a.upload("doc.pdf", []byte("file body"))
	if plain, _ := a.decryptDownload(f.Header.FileId, 0); string(plain) != "file body" {
		t.Fatalf("download %q", plain)
	}
	if _, err := c.clips.DeleteClip(a.ctx(), &bufferv1.DeleteClipRequest{ClipId: h.ClipId}); err != nil {
		t.Fatal(err)
	}
	if _, err := c.files.DeleteFile(a.ctx(), &bufferv1.DeleteFileRequest{FileId: f.Header.FileId}); err != nil {
		t.Fatal(err)
	}
	c.rc.Wait()
	if c.obs.get("clip/error") == 0 || c.obs.get("clip/hit") != 0 {
		t.Fatalf("metrics %v", c.obs.req)
	}
}

func TestHotCacheFiles(t *testing.T) {
	clock := newFakeClock()
	c := newCacheEnv(t, `,"max_file_bytes":65536`, "", func(o *Options) { o.Now = clock.Now })
	a := c.a
	plain := randBytes(10000)
	h, msgs := a.fileMsgs(1, "small.bin", plain, 4096) // 3 chunks
	if _, err := a.uploadMsgs(msgs); err != nil {
		t.Fatal(err)
	}
	key := fileKey("family", h.FileId)
	if !c.cached(key) {
		t.Fatal("uploaded small file not cached")
	}
	var want [][]byte
	for _, m := range msgs[1:] {
		want = append(want, m.GetChunk().Ciphertext)
	}
	for from := range uint32(3) {
		info, chunks, err := a.download(h.FileId, from)
		if err != nil || info == nil {
			t.Fatal(err)
		}
		if len(chunks) != 3-int(from) {
			t.Fatalf("from %d: %d chunks", from, len(chunks))
		}
		for i, ch := range chunks {
			if ch.Index != from+uint32(i) || !bytes.Equal(ch.Ciphertext, want[from+uint32(i)]) || ch.IsLast != (ch.Index == 2) {
				t.Fatalf("from %d: chunk %d differs", from, i)
			}
		}
	}
	if c.obs.get("file/hit") != 3 {
		t.Fatalf("metrics %v", c.obs.req)
	}
	if got, _ := a.decryptDownload(h.FileId, 0); !bytes.Equal(got, plain) {
		t.Fatal("decrypted content differs")
	}
	// Miss: read from the blob store, then cached.
	c.mr.FlushAll()
	if got, _ := a.decryptDownload(h.FileId, 0); !bytes.Equal(got, plain) || !c.cached(key) {
		t.Fatal("miss not served/populated")
	}
	// Large files stream from the blob store and are never cached.
	big := a.upload("big.bin", randBytes(100000))
	if c.cached(fileKey("family", big.Header.FileId)) {
		t.Fatal("file above max_file_bytes cached")
	}
	if _, chunks, err := a.download(big.Header.FileId, 0); err != nil || len(chunks) != 1 {
		t.Fatal(err)
	}
	if _, err := c.files.DeleteFile(a.ctx(), &bufferv1.DeleteFileRequest{FileId: h.FileId}); err != nil {
		t.Fatal(err)
	}
	if c.cached(key) {
		t.Fatal("deleted file still cached")
	}
	// TTL expiry (file_ttl_hours 168).
	f := a.upload("f", []byte("expiring"))
	if !c.cached(fileKey("family", f.Header.FileId)) {
		t.Fatal("not cached")
	}
	clock.Add(169 * time.Hour)
	c.Sweep(context.Background())
	if c.cached(fileKey("family", f.Header.FileId)) {
		t.Fatal("expired file still cached")
	}
}

func TestHotCacheNamespaceRemoved(t *testing.T) {
	clock := newFakeClock()
	c := newCacheEnv(t, "", "", func(o *Options) { o.Now = clock.Now })
	w := c.member("work", workPW, "W")
	w.bootstrap()
	wc := w.pushText("work clip").Clip.Header.ClipId
	wf := w.upload("w", []byte("work file")).Header.FileId
	if !c.cached(clipKey("work", wc)) || !c.cached(fileKey("work", wf)) {
		t.Fatal("not cached")
	}
	c.srv.ApplyConfig(context.Background(), mustConfig(t, configJSON(`"cache":{"redis":{"addr":"`+c.mr.Addr()+`"}}`, "family", familyPW)))
	c.Sweep(context.Background())
	clock.Add(169 * time.Hour) // clip TTL: namespace data is purged
	fc := c.a.pushText("family clip").Clip.Header.ClipId
	c.Sweep(context.Background())
	if c.cached(clipKey("work", wc)) || c.cached(fileKey("work", wf)) {
		t.Fatalf("removed namespace still cached: %v", c.mr.Keys())
	}
	if !c.mr.Exists(clipKey("family", fc)) {
		t.Fatal("other namespace invalidated")
	}
}
