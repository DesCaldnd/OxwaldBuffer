package cache

import (
	"context"
	"errors"
	"log/slog"
	"strings"
	"sync"
	"time"

	"github.com/redis/go-redis/v9"
)

// Defaults of RedisOptions.
const (
	DefaultQueueSize        = 1024
	DefaultBreakerThreshold = 5
	DefaultBreakerCooldown  = 10 * time.Second
	// namespaceDeleteTimeout bounds the SCAN + UNLINK of a removed
	// namespace (runs in the background queue).
	namespaceDeleteTimeout = 10 * time.Second
)

// RedisOptions configure NewRedis.
type RedisOptions struct {
	Addr     string
	Password string
	DB       int
	// OpTimeout bounds every Redis operation (a lookup can delay an RPC by
	// at most this).
	OpTimeout time.Duration
	// KeyPrefix starts every key, e.g. "buffer:<instance>:" (see
	// InstancePrefix).
	KeyPrefix string
	Observer  Observer
	Log       *slog.Logger
	// QueueSize bounds the pending writes/invalidations; beyond it they are
	// dropped (counted as errors).
	QueueSize        int
	BreakerThreshold int
	BreakerCooldown  time.Duration
	Now              func() time.Time
}

// Redis is the Redis-backed cache. Its methods are safe for concurrent use
// and never return errors (fail-open).
type Redis struct {
	o   RedisOptions
	c   *redis.Client
	br  *breaker
	obs Observer
	log *slog.Logger

	mu      sync.RWMutex // guards closed and sends on ops
	closed  bool
	ops     chan queued
	pending sync.WaitGroup
	done    chan struct{}
}

type queued struct {
	kind string
	run  func(ctx context.Context) error
	// timeout of run (OpTimeout when zero).
	timeout time.Duration
}

// quietLogger silences go-redis' own logging (a line per failed dial): the
// cache logs breaker transitions itself.
type quietLogger struct{}

func (quietLogger) Printf(context.Context, string, ...any) {}

var setLoggerOnce sync.Once

// NewRedis creates the cache. It does not connect: the first operations
// do, and an unreachable Redis only turns them into misses.
func NewRedis(o RedisOptions) *Redis {
	setLoggerOnce.Do(func() { redis.SetLogger(quietLogger{}) })
	if o.QueueSize <= 0 {
		o.QueueSize = DefaultQueueSize
	}
	if o.BreakerThreshold <= 0 {
		o.BreakerThreshold = DefaultBreakerThreshold
	}
	if o.BreakerCooldown <= 0 {
		o.BreakerCooldown = DefaultBreakerCooldown
	}
	if o.OpTimeout <= 0 {
		o.OpTimeout = 50 * time.Millisecond
	}
	if o.Now == nil {
		o.Now = time.Now
	}
	if o.Observer == nil {
		o.Observer = nopObserver{}
	}
	if o.Log == nil {
		o.Log = slog.Default()
	}
	c := redis.NewClient(&redis.Options{
		Addr: o.Addr, Password: o.Password, DB: o.DB,
		DialTimeout: max(4*o.OpTimeout, 250*time.Millisecond), ReadTimeout: o.OpTimeout, WriteTimeout: o.OpTimeout,
		PoolTimeout: o.OpTimeout, ContextTimeoutEnabled: true,
		// Fail fast: a retry would only extend the RPC delay.
		MaxRetries: -1, DialerRetries: 1, PoolSize: 16, DisableIdentity: true,
	})
	r := &Redis{
		o: o, c: c, obs: o.Observer, log: o.Log,
		br:   &breaker{threshold: o.BreakerThreshold, cooldown: o.BreakerCooldown, now: o.Now},
		ops:  make(chan queued, o.QueueSize),
		done: make(chan struct{}),
	}
	go r.worker()
	return r
}

func (r *Redis) key(kind, ns, id string) string {
	return r.o.KeyPrefix + ns + ":" + kind[:1] + ":" + id
}

// record feeds the outcome of a Redis call to the breaker and logs its
// transitions (once per outage, not per request).
func (r *Redis) record(err error) {
	switch opened, recovered := r.br.done(err); {
	case opened:
		r.log.Warn("redis cache unavailable, requests bypass it (retried every "+r.o.BreakerCooldown.String()+")",
			"addr", r.o.Addr, "error", err.Error())
	case recovered:
		r.log.Info("redis cache available again", "addr", r.o.Addr)
	}
}

// Get returns the cached chunks of an item if present and bound to
// receivedAt (a lookup costs at most OpTimeout).
func (r *Redis) Get(ctx context.Context, kind, ns, id string, receivedAt time.Time) ([][]byte, bool) {
	if !r.br.allow() {
		r.obs.CacheRequest(kind, ResultError)
		return nil, false
	}
	octx, cancel := context.WithTimeout(ctx, r.o.OpTimeout)
	defer cancel()
	b, err := r.c.Get(octx, r.key(kind, ns, id)).Bytes()
	switch {
	case errors.Is(err, redis.Nil):
		r.record(nil)
		r.obs.CacheRequest(kind, ResultMiss)
		return nil, false
	case err != nil:
		if ctx.Err() == nil { // not the caller giving up
			r.record(err)
		}
		r.obs.CacheRequest(kind, ResultError)
		return nil, false
	}
	r.record(nil)
	e, err := decode(b)
	if err != nil {
		r.obs.CacheRequest(kind, ResultError)
		r.Delete(kind, ns, id)
		return nil, false
	}
	if !e.ReceivedAt.Equal(receivedAt) {
		// A different item with the same id (deleted and re-created).
		r.obs.CacheRequest(kind, ResultMiss)
		return nil, false
	}
	r.obs.CacheRequest(kind, ResultHit)
	r.obs.CacheBytes(kind, e.Size())
	return e.Chunks, true
}

// Put stores an item for ttl (asynchronously; ttl <= 0 stores nothing).
func (r *Redis) Put(kind, ns, id string, e Entry, ttl time.Duration) {
	if ttl <= 0 {
		return
	}
	val := encode(e)
	key := r.key(kind, ns, id)
	r.enqueue(queued{kind: kind, run: func(ctx context.Context) error {
		return r.c.Set(ctx, key, val, ttl).Err()
	}})
}

// Delete removes items (asynchronously).
func (r *Redis) Delete(kind, ns string, ids ...string) {
	if len(ids) == 0 {
		return
	}
	keys := make([]string, len(ids))
	for i, id := range ids {
		keys[i] = r.key(kind, ns, id)
	}
	r.enqueue(queued{kind: kind, run: func(ctx context.Context) error {
		return r.c.Unlink(ctx, keys...).Err()
	}})
}

// DeleteNamespace removes every item of ns (asynchronously, SCAN + UNLINK).
func (r *Redis) DeleteNamespace(ns string) {
	match := globEscape(r.o.KeyPrefix+ns+":") + "*"
	r.enqueue(queued{kind: KindClip, timeout: namespaceDeleteTimeout, run: func(ctx context.Context) error {
		var cursor uint64
		for {
			keys, next, err := r.c.Scan(ctx, cursor, match, 500).Result()
			if err != nil {
				return err
			}
			if len(keys) > 0 {
				if err := r.c.Unlink(ctx, keys...).Err(); err != nil {
					return err
				}
			}
			if cursor = next; cursor == 0 {
				return nil
			}
		}
	}})
}

func globEscape(s string) string {
	var b strings.Builder
	for _, c := range s {
		if strings.ContainsRune(`*?[]\^`, c) {
			b.WriteByte('\\')
		}
		b.WriteRune(c)
	}
	return b.String()
}

func (r *Redis) enqueue(q queued) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	if r.closed {
		return
	}
	r.pending.Add(1)
	select {
	case r.ops <- q:
	default:
		r.pending.Done()
		r.obs.CacheRequest(q.kind, ResultError) // queue full: dropped
	}
}

// worker runs the queued writes in submission order.
func (r *Redis) worker() {
	defer close(r.done)
	for q := range r.ops {
		r.run(q)
		r.pending.Done()
	}
}

func (r *Redis) run(q queued) {
	if !r.br.allow() {
		r.obs.CacheRequest(q.kind, ResultError)
		return
	}
	timeout := q.timeout
	if timeout <= 0 {
		timeout = r.o.OpTimeout
	}
	ctx, cancel := context.WithTimeout(context.Background(), timeout)
	defer cancel()
	err := q.run(ctx)
	r.record(err)
	if err != nil {
		r.obs.CacheRequest(q.kind, ResultError)
	}
}

// Wait blocks until every queued write has been attempted (tests,
// shutdown).
func (r *Redis) Wait() { r.pending.Wait() }

// Close drains the queue (each pending operation still bounded by its
// timeout) and closes the connections.
func (r *Redis) Close() error {
	r.mu.Lock()
	if r.closed {
		r.mu.Unlock()
		return nil
	}
	r.closed = true
	close(r.ops)
	r.mu.Unlock()
	<-r.done
	return r.c.Close()
}

// Ping checks the connection (startup log only; never fatal).
func (r *Redis) Ping(ctx context.Context) error {
	return r.c.Ping(ctx).Err()
}
