package integration

import (
	"fmt"
	"os"
	"sort"
	"strconv"
	"sync"
	"testing"
	"time"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/pkg/testclient"
)

// TestLoadFanout (README §10.3 item 5): 200 subscribers in one namespace,
// p95 of push → ClipAdded delivery latency must stay under 200 ms
// (BUFFER_IT_LOAD_P95_MS overrides it: the self-hosted CI runs this under
// -race next to three other jobs at a low CPU weight).
func TestLoadFanout(t *testing.T) {
	if testing.Short() {
		t.Skip("load smoke skipped in -short mode")
	}
	const (
		subscribers = 200
		pushes      = 20
	)
	p95Limit := 200 * time.Millisecond
	if v, err := strconv.Atoi(os.Getenv("BUFFER_IT_LOAD_P95_MS")); err == nil && v > 0 {
		p95Limit = time.Duration(v) * time.Millisecond
	}
	s := startServer(t, baseConfig(nsPlain("family", pwFamily)))
	ctx := testCtx(t, 240*time.Second)
	pusher := s.LoggedIn(ctx, t, "family", pwFamily, "pusher")
	params, err := pusher.Auth.GetNamespaceParams(ctx, &bufferv1.GetNamespaceParamsRequest{Namespace: "family"})
	if err != nil {
		t.Fatal(err)
	}

	// One connection per device, as in a real deployment.
	conns := make([]*testclient.Client, 0, subscribers)
	for i := 0; i < subscribers; i++ {
		c, err := testclient.New(s.Conn(t), "family", pwFamily, fmt.Sprintf("load-%03d", i))
		if err != nil {
			t.Fatal(err)
		}
		c.Params = params // GetNamespaceParams is limited to 60/min per IP
		conns = append(conns, c)
	}
	var wg sync.WaitGroup
	sem := make(chan struct{}, 16)
	errs := make(chan error, subscribers)
	for _, c := range conns {
		wg.Add(1)
		sem <- struct{}{}
		go func() {
			defer func() { <-sem; wg.Done() }()
			if _, err := c.Login(ctx); err != nil {
				errs <- fmt.Errorf("%s: %w", c.Name, err)
			}
		}()
	}
	wg.Wait()
	close(errs)
	for err := range errs {
		t.Fatal(err)
	}

	// Raw event streams: the load devices do not take part in key exchange
	// (that would be O(n²) SubmitEnvelopes); they only measure delivery.
	var mu sync.Mutex
	arrivals := map[string][]time.Time{}
	ready := make(chan struct{}, subscribers)
	for _, c := range conns {
		st, err := c.Events.Subscribe(c.Ctx(ctx), &bufferv1.SubscribeRequest{})
		if err != nil {
			t.Fatal(err)
		}
		go func() {
			for {
				ev, err := st.Recv()
				if err != nil {
					return
				}
				now := time.Now()
				if ev.GetWelcome() != nil {
					ready <- struct{}{}
				}
				if ca := ev.GetClipAdded(); ca != nil {
					mu.Lock()
					arrivals[ca.Clip.Header.ClipId] = append(arrivals[ca.Clip.Header.ClipId], now)
					mu.Unlock()
				}
			}
		}()
	}
	for i := 0; i < subscribers; i++ {
		select {
		case <-ready:
		case <-ctx.Done():
			t.Fatalf("only %d/%d subscribers got Welcome", i, subscribers)
		}
	}
	time.Sleep(500 * time.Millisecond) // let the join/presence storm settle

	var lat []time.Duration
	for i := 0; i < pushes; i++ {
		start := time.Now()
		clip, err := pusher.PushText(ctx, fmt.Sprintf("load clip %d", i))
		if err != nil {
			t.Fatal(err)
		}
		id := clip.Header.ClipId
		waitFor(t, 10*time.Second, "all subscribers to receive "+id, func() bool {
			mu.Lock()
			defer mu.Unlock()
			return len(arrivals[id]) >= subscribers
		})
		mu.Lock()
		for _, at := range arrivals[id] {
			lat = append(lat, at.Sub(start))
		}
		mu.Unlock()
		time.Sleep(50 * time.Millisecond)
	}
	sort.Slice(lat, func(i, j int) bool { return lat[i] < lat[j] })
	p := func(q float64) time.Duration { return lat[int(q*float64(len(lat)-1))] }
	t.Logf("%d deliveries: p50 %v, p95 %v, p99 %v, max %v", len(lat), p(0.5), p(0.95), p(0.99), lat[len(lat)-1])
	if p(0.95) >= p95Limit {
		t.Fatalf("p95 delivery latency %v ≥ %v", p(0.95), p95Limit)
	}
}
