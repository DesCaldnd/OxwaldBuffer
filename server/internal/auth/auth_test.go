package auth

import (
	"bytes"
	"crypto/hmac"
	"crypto/sha256"
	"fmt"
	"testing"
	"time"

	"buffer/server/pkg/e2e"
)

func TestFakeSalt(t *testing.T) {
	secret := bytes.Repeat([]byte{7}, 32)
	a := FakeSalt(secret, "ghost")
	if len(a) != 16 || !bytes.Equal(a, FakeSalt(secret, "ghost")) {
		t.Fatal("fake salt must be 16 bytes and stable")
	}
	if bytes.Equal(a, FakeSalt(secret, "ghost2")) || bytes.Equal(a, FakeSalt(bytes.Repeat([]byte{8}, 32), "ghost")) {
		t.Fatal("fake salt must depend on ns and secret")
	}
	m := hmac.New(sha256.New, secret)
	m.Write(e2e.LP([]byte("buffer/v1/fake-salt")))
	m.Write(e2e.LP([]byte("ghost")))
	if !bytes.Equal(a, m.Sum(nil)[:16]) {
		t.Fatal("fake salt formula (spec §4)")
	}
}

func TestFakeParams(t *testing.T) {
	secret := bytes.Repeat([]byte{7}, 32)
	if p := FakeParams(secret, "ghost", nil); p != e2e.DefaultArgon2 {
		t.Fatalf("no namespaces: %v", p)
	}
	a := e2e.Argon2Params{MemoryKiB: 19456, Iterations: 2, Parallelism: 1}
	b := e2e.Argon2Params{MemoryKiB: 65536, Iterations: 3, Parallelism: 1}
	if p := FakeParams(secret, "ghost", []e2e.Argon2Params{a, a}); p != a {
		t.Fatalf("single set: %v", p)
	}
	seen := map[e2e.Argon2Params]int{}
	for i := range 64 {
		ns := fmt.Sprint("ghost", i)
		p := FakeParams(secret, ns, []e2e.Argon2Params{a, b, a})
		if p != a && p != b {
			t.Fatalf("not a configured set: %v", p)
		}
		// stable, and independent of the configured order
		if FakeParams(secret, ns, []e2e.Argon2Params{b, a}) != p {
			t.Fatal("order dependent")
		}
		seen[p]++
	}
	if len(seen) != 2 {
		t.Fatalf("both sets must be used: %v", seen)
	}
}

func TestCheckSecret(t *testing.T) {
	salt := bytes.Repeat([]byte{1}, 16)
	p := e2e.Argon2Params{MemoryKiB: 64, Iterations: 1, Parallelism: 1}
	h, err := e2e.HashPassword("pw", salt, p)
	if err != nil {
		t.Fatal(err)
	}
	master, _ := e2e.DeriveMaster("pw", salt, p)
	good := e2e.AuthSecret(master)
	if !CheckSecret(&h, good) {
		t.Fatal("good secret rejected")
	}
	bad := bytes.Clone(good)
	bad[0] ^= 1
	if CheckSecret(&h, bad) || CheckSecret(nil, good) || CheckSecret(&h, good[:31]) || CheckSecret(nil, nil) {
		t.Fatal("bad secret accepted")
	}
}

type clock struct{ t time.Time }

func (c *clock) now() time.Time      { return c.t }
func (c *clock) add(d time.Duration) { c.t = c.t.Add(d) }

func TestLimiterRate(t *testing.T) {
	c := &clock{t: time.Unix(0, 0)}
	l := NewLimiter(3, c.now)
	for i := 0; i < 3; i++ {
		if ok, _ := l.Allow("k"); !ok {
			t.Fatalf("attempt %d denied", i)
		}
	}
	ok, retry := l.Allow("k")
	if ok || retry <= 0 || retry > 20*time.Second {
		t.Fatalf("4th: %v %v", ok, retry)
	}
	if ok, _ := l.Allow("other"); !ok {
		t.Fatal("keys must be independent")
	}
	c.add(20 * time.Second) // one token per 20 s at 3/min
	if ok, _ := l.Allow("k"); !ok {
		t.Fatal("token not refilled")
	}
	l.SetRate(10)
	c.add(time.Minute)
	for i := 0; i < 10; i++ {
		if ok, _ := l.Allow("k"); !ok {
			t.Fatalf("after SetRate attempt %d denied", i)
		}
	}
}

func TestLimiterBackoff(t *testing.T) {
	c := &clock{t: time.Unix(0, 0)}
	l := NewLimiter(1000, c.now)
	l.Failure("k")
	ok, retry := l.Allow("k")
	if ok || retry != time.Second {
		t.Fatalf("after 1 failure: %v %v", ok, retry)
	}
	c.add(time.Second)
	if ok, _ := l.Allow("k"); !ok {
		t.Fatal("backoff not over")
	}
	l.Failure("k")
	if _, retry := l.Allow("k"); retry != 2*time.Second {
		t.Fatalf("second failure delay %v", retry)
	}
	for i := 0; i < 20; i++ {
		l.Failure("k")
	}
	if _, retry := l.Allow("k"); retry != MaxBackoff {
		t.Fatalf("cap %v", retry)
	}
	l.Success("k")
	if ok, _ := l.Allow("k"); !ok {
		t.Fatal("success must reset backoff")
	}
	l.Success("unknown") // no-op
}

func TestLimiterPrune(t *testing.T) {
	c := &clock{t: time.Unix(0, 0)}
	l := NewLimiter(5, c.now)
	for i := 0; i < 100; i++ {
		l.Allow(fmt.Sprint(i))
	}
	c.add(11 * time.Minute)
	l.Failure("blocked")
	l.Prune()
	if n := l.Len(); n != 1 {
		t.Fatalf("entries after prune: %d", n)
	}
}

func TestLoginGuard(t *testing.T) {
	c := &clock{t: time.Unix(0, 0)}
	g := NewLoginGuard(2, c.now)
	if err := g.Allow("ip1", "ns"); err != 0 {
		t.Fatal("first")
	}
	if err := g.Allow("ip2", "ns"); err != 0 {
		t.Fatal("second from other IP")
	}
	if retry := g.Allow("ip3", "ns"); retry <= 0 {
		t.Fatal("namespace limit must apply across IPs")
	}
	if retry := g.Allow("ip1", "other"); retry != 0 {
		t.Fatal("ip1 has one left")
	}
	if retry := g.Allow("ip1", "third"); retry <= 0 {
		t.Fatal("IP limit must apply across namespaces")
	}
	c.add(time.Minute)
	g.Failure("ip9", "ns9")
	if retry := g.Allow("ip9", "x"); retry != time.Second {
		t.Fatalf("ip backoff %v", retry)
	}
	// no namespace backoff: one bad login elsewhere does not lock others out
	if retry := g.Allow("ip8", "ns9"); retry != 0 {
		t.Fatalf("ns backoff %v", retry)
	}
	c.add(time.Second)
	g.Success("ip9", "ns9")
	if retry := g.Allow("ip9", "ns9"); retry != 0 {
		t.Fatal("reset")
	}
	g.SetRate(10)
	g.Prune()
}

func TestLoginGuardNamespaceLockout(t *testing.T) {
	c := &clock{t: time.Unix(0, 0)}
	g := NewLoginGuard(10, c.now)
	// an attacker failing every attempt is slowed by its own IP backoff
	for range 5 {
		if g.Allow("6.6.6.6", "family") == 0 {
			g.Failure("6.6.6.6", "family")
		}
		c.add(500 * time.Millisecond)
		if retry := g.Allow("1.2.3.4", "family"); retry != 0 {
			t.Fatalf("legitimate user locked out for %v", retry)
		}
	}
	// a denied IP creates no namespace entries
	n := g.ns.Len()
	for i := range 50 {
		g.Allow("6.6.6.6", fmt.Sprint("ns", i))
	}
	if g.ns.Len() != n {
		t.Fatalf("namespace entries %d -> %d", n, g.ns.Len())
	}
}

func TestIPKey(t *testing.T) {
	for in, want := range map[string]string{
		"192.0.2.7":            "192.0.2.7",
		"::ffff:192.0.2.7":     "192.0.2.7",
		"2001:db8:1:2:3:4:5:6": "2001:db8:1:2::/64",
		"2001:db8:1:2:ffff::1": "2001:db8:1:2::/64",
		"fe80::1%eth0":         "fe80::/64",
		"unknown":              "unknown",
		"2001:db8:1:3::1":      "2001:db8:1:3::/64",
	} {
		if got := IPKey(in); got != want {
			t.Errorf("IPKey(%q) = %q, want %q", in, got, want)
		}
	}
	// one /64 shares the IP backoff
	c := &clock{t: time.Unix(0, 0)}
	g := NewLoginGuard(10, c.now)
	g.Failure("2001:db8::1", "ns")
	if retry := g.Allow("2001:db8::2", "ns"); retry != time.Second {
		t.Fatalf("same /64 %v", retry)
	}
	if retry := g.Allow("2001:db8:0:1::1", "ns"); retry != 0 {
		t.Fatalf("other /64 %v", retry)
	}
}
