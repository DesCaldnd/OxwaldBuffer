package service

// Benchmarks of the service hot paths over an in-process gRPC connection
// (bufconn) with the production bbolt store and FS blob store:
//
//	cd server && go test ./internal/service -run '^$' -bench . -benchmem
//
// CPU/alloc profiles: add -cpuprofile cpu.out -memprofile mem.out and
// inspect with `go tool pprof -top cpu.out`.

import (
	"context"
	"fmt"
	"io"
	"net"
	"path/filepath"
	"sync"
	"testing"
	"time"

	"github.com/alicebob/miniredis/v2"
	"google.golang.org/grpc"
	"google.golang.org/grpc/credentials/insecure"
	"google.golang.org/grpc/metadata"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/cache"
	"buffer/server/internal/config"
	"buffer/server/internal/hub"
	"buffer/server/internal/store/bolt"
	"buffer/server/pkg/e2e"
)

// benchEnv is an env on a bbolt store with one bootstrapped member.
func benchEnv(b *testing.B, history int, opts ...envOpt) (*env, *member) {
	b.Helper()
	st, err := bolt.Open(filepath.Join(b.TempDir(), "buffer.db"))
	if err != nil {
		b.Fatal(err)
	}
	b.Cleanup(func() { _ = st.Close() })
	cfg := configJSON(fmt.Sprintf(`"limits":{"login_attempts_per_minute":1000,"history_size":%d,"max_pinned":10}`, history), "family", familyPW)
	opts = append([]envOpt{func(o *Options) { o.Store = st }}, opts...)
	e := newEnv(b, cfg, opts...)
	m := e.member("family", familyPW, "bench")
	m.bootstrap()
	return e, m
}

// benchCtx is an authenticated context without a per-call cleanup.
func (m *member) benchCtx() context.Context {
	return metadata.AppendToOutgoingContext(context.Background(), "authorization", "Bearer "+m.tokens.AccessToken)
}

func (m *member) benchPush(b *testing.B, msgs []*bufferv1.PushRequest) {
	st, err := m.e.clips.Push(m.benchCtx())
	if err != nil {
		b.Fatal(err)
	}
	for _, msg := range msgs {
		if err := st.Send(msg); err != nil {
			break
		}
	}
	if _, err := st.CloseAndRecv(); err != nil {
		b.Fatal(err)
	}
}

// fillHistory pushes n small clips.
func (m *member) fillHistory(b *testing.B, n int) []string {
	ids := make([]string, 0, n)
	for range n {
		h, msgs := m.clipMsgs(1, bufferv1.ClipKind_CLIP_KIND_TEXT, e2e.MimeText, randBytes(256), e2e.DefaultChunkSize)
		m.benchPush(b, msgs)
		ids = append(ids, h.ClipId)
	}
	return ids
}

// BenchmarkPushSmallClip: a 1 KiB text clip into a full history of 50.
func BenchmarkPushSmallClip(b *testing.B) { benchPush(b) }

// BenchmarkPushSmallClipRedis: the same with the hot cache (write-through).
func BenchmarkPushSmallClipRedis(b *testing.B) { benchPush(b, withRedisCache(b)) }

// withRedisCache turns the hot cache on, backed by an in-process miniredis
// (RESP over loopback TCP, like a Redis container on the same host; a real
// Redis answers faster than the emulation).
func withRedisCache(b *testing.B) envOpt {
	mr := miniredis.RunT(b)
	rc := cache.NewRedis(cache.RedisOptions{Addr: mr.Addr(), OpTimeout: 50 * time.Millisecond, KeyPrefix: "buffer:bench:"})
	b.Cleanup(func() { _ = rc.Close() })
	return func(o *Options) {
		c := *o.Config
		c.Cache.Redis = config.RedisCache{Addr: mr.Addr(), ClipTTL: time.Hour, FileTTL: time.Hour,
			MaxClipBytes: 1 << 20, MaxFileBytes: 1 << 20, OpTimeout: 50 * time.Millisecond}
		o.Config = &c
		o.Cache = rc
	}
}

func benchPush(b *testing.B, opts ...envOpt) {
	_, m := benchEnv(b, 50, opts...)
	m.fillHistory(b, 50)
	all := make([][]*bufferv1.PushRequest, b.N)
	for i := range all {
		_, all[i] = m.clipMsgs(1, bufferv1.ClipKind_CLIP_KIND_TEXT, e2e.MimeText, randBytes(1024), e2e.DefaultChunkSize)
	}
	b.ReportAllocs()
	b.ResetTimer()
	for i := range b.N {
		m.benchPush(b, all[i])
	}
}

func drain[T any](b *testing.B, recv func() (T, error)) {
	for {
		if _, err := recv(); err == io.EOF {
			return
		} else if err != nil {
			b.Fatal(err)
		}
	}
}

func benchFetch(b *testing.B, size int, opts ...envOpt) {
	_, m := benchEnv(b, 50, opts...)
	ids := m.fillHistory(b, 49)
	h, msgs := m.clipMsgs(1, bufferv1.ClipKind_CLIP_KIND_IMAGE, "image/png", randBytes(size), e2e.DefaultChunkSize)
	m.benchPush(b, msgs)
	ids = append(ids, h.ClipId)
	ctx := m.benchCtx()
	b.ReportAllocs()
	b.SetBytes(int64(size))
	b.ResetTimer()
	for range b.N {
		st, err := m.e.clips.Fetch(ctx, &bufferv1.FetchRequest{ClipId: ids[len(ids)-1], IncludeSignature: true})
		if err != nil {
			b.Fatal(err)
		}
		drain(b, st.Recv)
	}
}

// BenchmarkFetchSmallClip: Fetch of a 1 KiB clip by id.
func BenchmarkFetchSmallClip(b *testing.B) { benchFetch(b, 1024) }

// BenchmarkFetchImageClip: Fetch of a 3 MiB (3-chunk) image clip.
func BenchmarkFetchImageClip(b *testing.B) { benchFetch(b, 3<<20) }

// BenchmarkFetch512KClip: a 512 KiB image clip (one chunk).
func BenchmarkFetch512KClip(b *testing.B) { benchFetch(b, 512<<10) }

// Hot cache on (hits after the write-through of the Push).
func BenchmarkFetchSmallClipRedis(b *testing.B) { benchFetch(b, 1024, withRedisCache(b)) }
func BenchmarkFetch512KClipRedis(b *testing.B)  { benchFetch(b, 512<<10, withRedisCache(b)) }

// BenchmarkListHistory: ListHistory of 50 clips.
func BenchmarkListHistory(b *testing.B) {
	_, m := benchEnv(b, 50)
	m.fillHistory(b, 50)
	ctx := m.benchCtx()
	b.ReportAllocs()
	b.ResetTimer()
	for range b.N {
		resp, err := m.e.clips.ListHistory(ctx, &bufferv1.ListHistoryRequest{})
		if err != nil || len(resp.Clips) != 50 {
			b.Fatal(err, len(resp.GetClips()))
		}
	}
}

func benchDownload(b *testing.B, size int, opts ...envOpt) {
	_, m := benchEnv(b, 50, opts...)
	m.t = b
	info := m.upload("bench.bin", randBytes(size))
	ctx := m.benchCtx()
	b.ReportAllocs()
	b.SetBytes(int64(size))
	b.ResetTimer()
	for range b.N {
		st, err := m.e.files.Download(ctx, &bufferv1.DownloadRequest{FileId: info.Header.FileId, IncludeSignature: true})
		if err != nil {
			b.Fatal(err)
		}
		drain(b, st.Recv)
	}
}

// BenchmarkDownloadSmallFile: a 64 KiB file (one chunk).
func BenchmarkDownloadSmallFile(b *testing.B) { benchDownload(b, 64<<10) }

// BenchmarkDownloadMediumFile: an 8 MiB file (8 chunks).
func BenchmarkDownloadMediumFile(b *testing.B) { benchDownload(b, 8<<20) }

// BenchmarkDownloadSmallFileRedis: the 64 KiB file with the hot cache on.
func BenchmarkDownloadSmallFileRedis(b *testing.B) { benchDownload(b, 64<<10, withRedisCache(b)) }

// BenchmarkSubscribeFanout: one Push delivered as ClipAdded to 200 open
// Subscribe streams (timed until every stream received it).
func BenchmarkSubscribeFanout(b *testing.B) { benchFanout(b, true) }

// BenchmarkHubFanout: one ClipAdded published straight to the hub (no store
// write) and delivered to 200 open Subscribe streams.
func BenchmarkHubFanout(b *testing.B) { benchFanout(b, false) }

func benchFanout(b *testing.B, push bool) {
	const subs = 200
	e, m := benchEnv(b, 50)
	got := make(chan struct{}, subs*4)
	ctx, cancel := context.WithCancel(m.benchCtx())
	defer cancel()
	var wg sync.WaitGroup
	for range subs {
		// One connection per device, as in production (and below the
		// per-connection stream limit).
		conn, err := grpc.NewClient("passthrough:///bufnet",
			grpc.WithContextDialer(func(ctx context.Context, _ string) (net.Conn, error) { return e.lis.DialContext(ctx) }),
			grpc.WithTransportCredentials(insecure.NewCredentials()))
		if err != nil {
			b.Fatal(err)
		}
		b.Cleanup(func() { _ = conn.Close() })
		st, err := bufferv1.NewEventServiceClient(conn).Subscribe(ctx, &bufferv1.SubscribeRequest{})
		if err != nil {
			b.Fatal(err)
		}
		if _, err := st.Recv(); err != nil { // Welcome
			b.Fatal(err)
		}
		wg.Add(1)
		go func() {
			defer wg.Done()
			for {
				ev, err := st.Recv()
				if err != nil {
					return
				}
				if ev.GetClipAdded() != nil {
					got <- struct{}{}
				}
			}
		}()
	}
	all := make([][]*bufferv1.PushRequest, b.N)
	for i := range all {
		_, all[i] = m.clipMsgs(1, bufferv1.ClipKind_CLIP_KIND_TEXT, e2e.MimeText, randBytes(512), e2e.DefaultChunkSize)
	}
	info := m.fillHistory(b, 1)
	meta, err := e.store.ListClips(m.ns, 1)
	if err != nil || len(meta) != 1 || meta[0].ID != info[0] {
		b.Fatal(err)
	}
	ci := e.srv.clipInfo(meta[0])
	for range subs { // the ClipAdded of fillHistory
		<-got
	}
	b.ReportAllocs()
	b.ResetTimer()
	for i := range b.N {
		if push {
			m.benchPush(b, all[i])
		} else {
			ev := event(time.Now())
			ev.Payload = &bufferv1.Event_ClipAdded{ClipAdded: &bufferv1.ClipAdded{Clip: ci}}
			e.srv.publish(m.ns, ev, hub.Target{})
		}
		for range subs {
			<-got
		}
	}
	b.StopTimer()
	cancel()
	wg.Wait()
}

// BenchmarkSweep: one janitor sweep over a namespace with 500 live clips
// and 50 live files (nothing to delete: the steady state).
func BenchmarkSweep(b *testing.B) {
	e, m := benchEnv(b, 500)
	m.t = b
	m.fillHistory(b, 500)
	for range 50 {
		m.upload("f.bin", randBytes(4096))
	}
	ctx := context.Background()
	b.ReportAllocs()
	b.ResetTimer()
	for range b.N {
		e.srv.Sweep(ctx)
	}
}
