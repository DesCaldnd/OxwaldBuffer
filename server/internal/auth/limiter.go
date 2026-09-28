package auth

import (
	"net/netip"
	"sync"
	"time"
)

// MaxBackoff caps the failure backoff.
const MaxBackoff = 60 * time.Second

// idleTTL is how long an idle, unblocked entry is kept.
const idleTTL = 10 * time.Minute

// Limiter is a keyed token bucket (Rate per minute, burst Rate) with an
// additional exponential backoff after failures (1 s, 2 s, 4 s … 60 s).
type Limiter struct {
	mu      sync.Mutex
	rate    int
	now     func() time.Time
	entries map[string]*entry
	calls   int
}

type entry struct {
	tokens       float64
	last         time.Time
	failures     int
	blockedUntil time.Time
}

// NewLimiter returns a limiter allowing ratePerMinute events per key.
func NewLimiter(ratePerMinute int, now func() time.Time) *Limiter {
	if now == nil {
		now = time.Now
	}
	return &Limiter{rate: ratePerMinute, now: now, entries: map[string]*entry{}}
}

// SetRate changes the rate (config reload).
func (l *Limiter) SetRate(ratePerMinute int) {
	l.mu.Lock()
	l.rate = ratePerMinute
	l.mu.Unlock()
}

func (l *Limiter) get(key string, now time.Time) *entry {
	e := l.entries[key]
	if e == nil {
		e = &entry{tokens: float64(l.rate), last: now}
		l.entries[key] = e
	}
	// Refill.
	e.tokens += now.Sub(e.last).Minutes() * float64(l.rate)
	if e.tokens > float64(l.rate) {
		e.tokens = float64(l.rate)
	}
	e.last = now
	return e
}

// wait returns how long key must wait (0 = may proceed) without consuming.
func (l *Limiter) wait(key string, now time.Time) time.Duration {
	e := l.get(key, now)
	if now.Before(e.blockedUntil) {
		return e.blockedUntil.Sub(now)
	}
	if e.tokens < 1 {
		return time.Duration((1 - e.tokens) / float64(l.rate) * float64(time.Minute))
	}
	return 0
}

func (l *Limiter) take(key string) { l.entries[key].tokens-- }

// Allow consumes one event for key. If denied it returns how long to wait.
func (l *Limiter) Allow(key string) (bool, time.Duration) {
	l.mu.Lock()
	defer l.mu.Unlock()
	l.maybePrune()
	if w := l.wait(key, l.now()); w > 0 {
		return false, w
	}
	l.take(key)
	return true, 0
}

// Failure records a failed attempt and extends the backoff.
func (l *Limiter) Failure(key string) {
	l.mu.Lock()
	defer l.mu.Unlock()
	now := l.now()
	e := l.get(key, now)
	e.failures++
	d := MaxBackoff
	if e.failures <= 6 {
		d = min(time.Second<<(e.failures-1), MaxBackoff)
	}
	e.blockedUntil = now.Add(d)
}

// Success clears the failure backoff of key.
func (l *Limiter) Success(key string) {
	l.mu.Lock()
	defer l.mu.Unlock()
	if e := l.entries[key]; e != nil {
		e.failures = 0
		e.blockedUntil = time.Time{}
	}
}

func (l *Limiter) maybePrune() {
	l.calls++
	if l.calls%1024 == 0 {
		l.prune()
	}
}

// Prune drops idle entries that are full and not blocked.
func (l *Limiter) Prune() {
	l.mu.Lock()
	defer l.mu.Unlock()
	l.prune()
}

func (l *Limiter) prune() {
	now := l.now()
	for k, e := range l.entries {
		if now.Sub(e.last) > idleTTL && !now.Before(e.blockedUntil) {
			delete(l.entries, k)
		}
	}
}

// Len returns the number of tracked keys.
func (l *Limiter) Len() int {
	l.mu.Lock()
	defer l.mu.Unlock()
	return len(l.entries)
}

// IPKey is the rate-limit key of an IP: IPv4 addresses as they are, IPv6
// addresses by their /64 prefix (one subscriber usually holds a whole /64).
// Anything unparsable is used verbatim.
func IPKey(ip string) string {
	a, err := netip.ParseAddr(ip)
	if err != nil {
		return ip
	}
	a = a.WithZone("").Unmap()
	if a.Is4() {
		return a.String()
	}
	return netip.PrefixFrom(a, 64).Masked().String()
}

// LoginGuard applies the login limit per IP (token bucket plus failure
// backoff) and per namespace (token bucket only: a backoff there would let
// anyone who knows a namespace name lock everyone out of it).
type LoginGuard struct {
	mu     sync.Mutex
	ip, ns *Limiter
}

// NewLoginGuard returns a guard with ratePerMinute for each IP and each namespace.
func NewLoginGuard(ratePerMinute int, now func() time.Time) *LoginGuard {
	return &LoginGuard{ip: NewLimiter(ratePerMinute, now), ns: NewLimiter(ratePerMinute, now)}
}

// SetRate changes both limits.
func (g *LoginGuard) SetRate(ratePerMinute int) {
	g.ip.SetRate(ratePerMinute)
	g.ns.SetRate(ratePerMinute)
}

// Allow consumes one attempt for ip and ns, or returns the wait (> 0) if
// either is limited (then nothing is consumed).
func (g *LoginGuard) Allow(ip, ns string) time.Duration {
	ip = IPKey(ip)
	g.mu.Lock()
	defer g.mu.Unlock()
	g.ip.mu.Lock()
	defer g.ip.mu.Unlock()
	g.ip.maybePrune()
	// A denied IP does not touch (or create) the namespace entry.
	if w := g.ip.wait(ip, g.ip.now()); w > 0 {
		return w
	}
	g.ns.mu.Lock()
	defer g.ns.mu.Unlock()
	g.ns.maybePrune()
	if w := g.ns.wait(ns, g.ns.now()); w > 0 {
		return w
	}
	g.ip.take(ip)
	g.ns.take(ns)
	return 0
}

// Failure records a failed login: backoff for ip only.
func (g *LoginGuard) Failure(ip, _ string) {
	g.ip.Failure(IPKey(ip))
}

// Success clears the backoff of ip.
func (g *LoginGuard) Success(ip, _ string) {
	g.ip.Success(IPKey(ip))
}

// Prune drops idle entries.
func (g *LoginGuard) Prune() {
	g.ip.Prune()
	g.ns.Prune()
}
