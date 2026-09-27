package hub

import (
	"errors"
	"fmt"
	"sync"
	"testing"
	"time"

	bufferv1 "buffer/server/gen/buffer/v1"
)

func clipAdded(id string) *bufferv1.Event {
	return &bufferv1.Event{Payload: &bufferv1.Event_ClipAdded{ClipAdded: &bufferv1.ClipAdded{Clip: &bufferv1.ClipInfo{Header: &bufferv1.ClipHeader{ClipId: id}}}}}
}

func idOf(e *bufferv1.Event) string { return e.GetClipAdded().GetClip().GetHeader().GetClipId() }

func recv(t *testing.T, s *Sub) *bufferv1.Event {
	t.Helper()
	select {
	case e := <-s.Events():
		return e
	case <-time.After(2 * time.Second):
		t.Fatal("timeout")
		return nil
	}
}

func none(t *testing.T, s *Sub) {
	t.Helper()
	select {
	case e := <-s.Events():
		t.Fatalf("unexpected event %v", e)
	case <-time.After(20 * time.Millisecond):
	}
}

func TestFanOutAndIsolation(t *testing.T) {
	h := New(Options{})
	a1 := h.Subscribe("a", "d1", "f1", "", 0).Sub
	a2 := h.Subscribe("a", "d2", "f2", "", 0).Sub
	b1 := h.Subscribe("b", "d1", "f3", "", 0).Sub
	seq := h.Publish("a", clipAdded("c1"), Target{})
	if seq != 1 {
		t.Fatalf("seq %d", seq)
	}
	for _, s := range []*Sub{a1, a2} {
		e := recv(t, s)
		if e.Seq != 1 || idOf(e) != "c1" || e.At == nil {
			t.Fatalf("event %v", e)
		}
	}
	none(t, b1)
	if h.Publish("b", clipAdded("x"), Target{}) != 1 {
		t.Fatal("seq is per namespace")
	}
	if h.Publish("a", clipAdded("c2"), Target{}) != 2 || h.LatestSeq("a") != 2 {
		t.Fatal("seq must increase")
	}
}

func TestTargeting(t *testing.T) {
	h := New(Options{})
	d1f1 := h.Subscribe("a", "d1", "f1", "", 0).Sub
	d1f2 := h.Subscribe("a", "d1", "f2", "", 0).Sub
	d2 := h.Subscribe("a", "d2", "f3", "", 0).Sub
	h.Publish("a", clipAdded("only-d1"), Target{Device: "d1"})
	recv(t, d1f1)
	recv(t, d1f2)
	none(t, d2)
	h.Publish("a", clipAdded("except-d1"), Target{Except: "d1"})
	none(t, d1f1)
	if e := recv(t, d2); idOf(e) != "except-d1" {
		t.Fatal(e)
	}
	h.Publish("a", clipAdded("fam"), Target{Device: "d1", Family: "f2"})
	none(t, d1f1)
	recv(t, d1f2)
	none(t, d2)
}

func TestResume(t *testing.T) {
	h := New(Options{RingSize: 4})
	gen := h.Generation()
	if gen == "" || New(Options{}).Generation() == gen {
		t.Fatal("generation must be random")
	}
	for i := 1; i <= 3; i++ {
		h.Publish("a", clipAdded(fmt.Sprint(i)), Target{})
	}
	h.Publish("a", clipAdded("other"), Target{Device: "d2"})
	r := h.Subscribe("a", "d1", "f", gen, 1)
	if !r.Resumed || r.LatestSeq != 4 || len(r.Replay) != 2 || idOf(r.Replay[0]) != "2" || idOf(r.Replay[1]) != "3" {
		t.Fatalf("resume %+v", r)
	}
	h.Unsubscribe(r.Sub)
	// Up to date.
	r = h.Subscribe("a", "d1", "f", gen, 4)
	if !r.Resumed || len(r.Replay) != 0 {
		t.Fatalf("up to date %+v", r)
	}
	h.Unsubscribe(r.Sub)
	for _, c := range []struct {
		gen   string
		after uint64
	}{{"other", 1}, {gen, 0}, {gen, 99}} {
		r = h.Subscribe("a", "d1", "f", c.gen, c.after)
		if r.Resumed || len(r.Replay) != 0 {
			t.Fatalf("%v: must not resume", c)
		}
		h.Unsubscribe(r.Sub)
	}
	// Evicted: ring holds seq 3..6 after two more events.
	h.Publish("a", clipAdded("5"), Target{})
	h.Publish("a", clipAdded("6"), Target{})
	if r := h.Subscribe("a", "d1", "f", gen, 1); r.Resumed {
		t.Fatal("evicted resume point accepted")
	}
	if r := h.Subscribe("a", "d1", "f", gen, 2); !r.Resumed || len(r.Replay) != 3 {
		t.Fatalf("oldest resumable point: %+v", r)
	}
	// Namespace without events.
	if r := h.Subscribe("empty", "d", "f", gen, 0); r.Resumed || r.LatestSeq != 0 {
		t.Fatal("empty")
	}
}

func TestPresence(t *testing.T) {
	h := New(Options{})
	r1 := h.Subscribe("a", "d1", "f1", "", 0)
	if !r1.BecameOnline || !h.Online("a", "d1") {
		t.Fatal("first stream must bring the device online")
	}
	r2 := h.Subscribe("a", "d1", "f1", "", 0)
	if r2.BecameOnline {
		t.Fatal("second stream is not a transition")
	}
	h.Subscribe("a", "d2", "f2", "", 0)
	if n := h.OnlineCount("a", "d1"); n != 1 {
		t.Fatalf("online others %d", n)
	}
	if h.Unsubscribe(r1.Sub) {
		t.Fatal("still one stream")
	}
	if !h.Unsubscribe(r2.Sub) || h.Online("a", "d1") {
		t.Fatal("last stream must go offline")
	}
	if h.Unsubscribe(r2.Sub) {
		t.Fatal("double unsubscribe")
	}
}

func TestSlowSubscriber(t *testing.T) {
	h := New(Options{BufferSize: 2})
	slow := h.Subscribe("a", "d1", "f", "", 0).Sub
	fast := h.Subscribe("a", "d2", "f", "", 0).Sub
	for i := 0; i < 3; i++ {
		h.Publish("a", clipAdded(fmt.Sprint(i)), Target{})
		recv(t, fast)
	}
	select {
	case <-slow.Done():
	case <-time.After(time.Second):
		t.Fatal("slow subscriber not closed")
	}
	if !errors.Is(slow.Err(), ErrSlowSubscriber) {
		t.Fatalf("err %v", slow.Err())
	}
	// Buffered events remain readable after close.
	if e := recv(t, slow); idOf(e) != "0" {
		t.Fatal(e)
	}
	h.Publish("a", clipAdded("after"), Target{})
	recv(t, fast)
}

func TestClose(t *testing.T) {
	h := New(Options{})
	boom := errors.New("boom")
	d1 := h.Subscribe("a", "d1", "f1", "", 0).Sub
	d1b := h.Subscribe("a", "d1", "f2", "", 0).Sub
	d2 := h.Subscribe("a", "d2", "f3", "", 0).Sub
	b := h.Subscribe("b", "d1", "f4", "", 0).Sub

	h.CloseFamily("a", "f2", boom)
	closed(t, d1b, boom)
	open(t, d1)
	h.CloseDevice("a", "d1", boom)
	closed(t, d1, boom)
	open(t, d2)
	open(t, b)
	h.CloseNamespace("a", boom)
	closed(t, d2, boom)
	open(t, b)
	h.CloseAll(boom)
	closed(t, b, boom)
	if !h.Online("a", "d1") {
		t.Fatal("closed subs count as online until Unsubscribe")
	}
	h.Unsubscribe(d1)
	if !h.Unsubscribe(d1b) || h.Online("a", "d1") {
		t.Fatal("last Unsubscribe must report offline")
	}
	// Closing twice keeps the first error.
	d1.close(errors.New("second"))
	if d1.Err() != boom {
		t.Fatal("first error must stick")
	}
	h.Publish("a", clipAdded("x"), Target{}) // no panic on closed subs
}

func closed(t *testing.T, s *Sub, want error) {
	t.Helper()
	select {
	case <-s.Done():
		if s.Err() != want {
			t.Fatalf("err %v", s.Err())
		}
	case <-time.After(time.Second):
		t.Fatal("not closed")
	}
}

func open(t *testing.T, s *Sub) {
	t.Helper()
	select {
	case <-s.Done():
		t.Fatal("unexpectedly closed")
	default:
	}
}

func TestConcurrent(t *testing.T) {
	h := New(Options{BufferSize: 10000})
	var wg sync.WaitGroup
	subs := make([]*Sub, 4)
	for i := range subs {
		subs[i] = h.Subscribe("a", fmt.Sprint("d", i), "f", "", 0).Sub
	}
	for i := 0; i < 8; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for j := 0; j < 100; j++ {
				h.Publish("a", clipAdded("x"), Target{})
				r := h.Subscribe("a", "tmp", "f", h.Generation(), h.LatestSeq("a"))
				h.Unsubscribe(r.Sub)
			}
		}()
	}
	wg.Wait()
	for _, s := range subs {
		var last uint64
		for i := 0; i < 800; i++ {
			e := recv(t, s)
			if e.Seq <= last {
				t.Fatalf("seq not increasing: %d after %d", e.Seq, last)
			}
			last = e.Seq
		}
	}
}
