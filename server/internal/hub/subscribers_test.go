package hub

import (
	"errors"
	"testing"
)

func TestSubscribersCount(t *testing.T) {
	h := New(Options{})
	if n := h.Subscribers("a"); n != 0 {
		t.Fatalf("unknown namespace: %d", n)
	}
	s1 := h.Subscribe("a", "d1", "f1", "", 0).Sub
	s2 := h.Subscribe("a", "d1", "f2", "", 0).Sub
	h.Subscribe("b", "d2", "f3", "", 0)
	if a, b := h.Subscribers("a"), h.Subscribers("b"); a != 2 || b != 1 {
		t.Fatalf("a=%d b=%d", a, b)
	}
	if h.OnlineCount("a", "") != 1 {
		t.Fatal("one device online in a")
	}
	h.Unsubscribe(s1)
	if n := h.Subscribers("a"); n != 1 {
		t.Fatalf("after unsubscribe: %d", n)
	}
	// A subscription closed by the hub stops receiving at once.
	h.CloseDevice("a", "d1", errors.New("bye"))
	if n := h.Subscribers("a"); n != 0 {
		t.Fatalf("after close: %d", n)
	}
	h.Unsubscribe(s2)
}
