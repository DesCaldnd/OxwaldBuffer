// Package hub is the in-process event bus: per-namespace fan-out with
// sequence numbers, a ring buffer for resume, targeting, presence tracking
// and slow-subscriber protection (CONTRACT.md §8).
package hub

import (
	"crypto/rand"
	"encoding/hex"
	"errors"
	"sync"
	"time"

	"google.golang.org/protobuf/types/known/timestamppb"

	bufferv1 "buffer/server/gen/buffer/v1"
)

// ErrSlowSubscriber closes a subscription whose buffer overflowed; the
// client reconnects and resumes from the ring buffer.
var ErrSlowSubscriber = errors.New("hub: subscriber too slow")

// Defaults.
const (
	DefaultRingSize   = 1024
	DefaultBufferSize = 256
)

// Options configure a Hub.
type Options struct {
	// RingSize is the number of logged events kept per namespace for resume.
	RingSize int
	// BufferSize is the per-subscriber channel capacity.
	BufferSize int
	Now        func() time.Time
}

// Target restricts delivery of an event. The zero value means everybody.
type Target struct {
	Device string // only this device
	Family string // only streams opened with this refresh family
	Except string // everybody but this device
}

func (t Target) matches(s *Sub) bool {
	return (t.Device == "" || s.DeviceID == t.Device) &&
		(t.Family == "" || s.FamilyID == t.Family) &&
		(t.Except == "" || s.DeviceID != t.Except)
}

type logged struct {
	ev     *bufferv1.Event
	target Target
}

type nsState struct {
	seq    uint64
	ring   []logged
	subs   map[*Sub]struct{}
	online map[string]int
}

// Hub is safe for concurrent use.
type Hub struct {
	mu         sync.Mutex
	opts       Options
	generation string
	ns         map[string]*nsState
}

// New returns a Hub with a fresh random generation.
func New(o Options) *Hub {
	if o.RingSize <= 0 {
		o.RingSize = DefaultRingSize
	}
	if o.BufferSize <= 0 {
		o.BufferSize = DefaultBufferSize
	}
	if o.Now == nil {
		o.Now = time.Now
	}
	var g [8]byte
	rand.Read(g[:])
	return &Hub{opts: o, generation: hex.EncodeToString(g[:]), ns: map[string]*nsState{}}
}

// Generation identifies this event log instance.
func (h *Hub) Generation() string { return h.generation }

func (h *Hub) state(ns string) *nsState {
	s := h.ns[ns]
	if s == nil {
		s = &nsState{subs: map[*Sub]struct{}{}, online: map[string]int{}}
		h.ns[ns] = s
	}
	return s
}

// Sub is one subscription (one Subscribe stream).
type Sub struct {
	NS, DeviceID, FamilyID string

	ch      chan *bufferv1.Event
	done    chan struct{}
	once    sync.Once
	err     error
	active  bool // receives events (guarded by Hub.mu)
	counted bool // counted in presence until Unsubscribe (guarded by Hub.mu)
}

// Events delivers live events. After Done is closed it still holds the
// events queued before the close; drain it before finishing.
func (s *Sub) Events() <-chan *bufferv1.Event { return s.ch }

// Done is closed when the hub closes the subscription.
func (s *Sub) Done() <-chan struct{} { return s.done }

// Err is the reason passed to the close (valid after Done).
func (s *Sub) Err() error {
	<-s.done
	return s.err
}

func (s *Sub) close(err error) {
	s.once.Do(func() {
		s.err = err
		close(s.done)
	})
}

// SubscribeResult is returned by Subscribe.
type SubscribeResult struct {
	Sub *Sub
	// Replay holds the missed events (Resumed only), to be sent before live ones.
	Replay       []*bufferv1.Event
	Resumed      bool
	LatestSeq    uint64
	BecameOnline bool
}

// Subscribe attaches a new subscription to the live feed and computes the
// replay atomically, so no event is lost or duplicated between them.
func (h *Hub) Subscribe(ns, deviceID, familyID, resumeGeneration string, resumeAfter uint64) SubscribeResult {
	h.mu.Lock()
	defer h.mu.Unlock()
	st := h.state(ns)
	s := &Sub{NS: ns, DeviceID: deviceID, FamilyID: familyID, active: true, counted: true,
		ch: make(chan *bufferv1.Event, h.opts.BufferSize), done: make(chan struct{})}
	st.subs[s] = struct{}{}
	st.online[deviceID]++
	r := SubscribeResult{Sub: s, LatestSeq: st.seq, BecameOnline: st.online[deviceID] == 1}
	if resumeGeneration == h.generation && resumeAfter > 0 && resumeAfter <= st.seq {
		oldest := st.seq + 1
		if len(st.ring) > 0 {
			oldest = st.ring[0].ev.Seq
		}
		if resumeAfter+1 >= oldest {
			r.Resumed = true
			for _, l := range st.ring {
				if l.ev.Seq > resumeAfter && l.target.matches(s) {
					r.Replay = append(r.Replay, l.ev)
				}
			}
		}
	}
	return r
}

// Unsubscribe detaches s. It reports whether the device went offline.
// A subscription closed by the hub still counts as online until its
// stream calls Unsubscribe.
func (h *Hub) Unsubscribe(s *Sub) bool {
	h.mu.Lock()
	defer h.mu.Unlock()
	h.detach(s)
	if !s.counted {
		return false
	}
	s.counted = false
	st := h.state(s.NS)
	st.online[s.DeviceID]--
	if st.online[s.DeviceID] <= 0 {
		delete(st.online, s.DeviceID)
		return true
	}
	return false
}

// detach stops delivery to s.
func (h *Hub) detach(s *Sub) {
	if s.active {
		s.active = false
		delete(h.state(s.NS).subs, s)
	}
}

// Publish logs ev (assigning seq and, if unset, At) and delivers it to the
// matching subscriptions. It returns the seq.
func (h *Hub) Publish(ns string, ev *bufferv1.Event, t Target) uint64 {
	h.mu.Lock()
	defer h.mu.Unlock()
	st := h.state(ns)
	st.seq++
	ev.Seq = st.seq
	if ev.At == nil {
		ev.At = timestamppb.New(h.opts.Now())
	}
	st.ring = append(st.ring, logged{ev: ev, target: t})
	if len(st.ring) > h.opts.RingSize {
		st.ring = append(st.ring[:0:0], st.ring[len(st.ring)-h.opts.RingSize:]...)
	}
	for s := range st.subs {
		if !t.matches(s) {
			continue
		}
		select {
		case s.ch <- ev:
		default:
			h.detach(s)
			s.close(ErrSlowSubscriber)
		}
	}
	return st.seq
}

// LatestSeq returns the last seq of ns.
func (h *Hub) LatestSeq(ns string) uint64 {
	h.mu.Lock()
	defer h.mu.Unlock()
	return h.state(ns).seq
}

// Online reports whether the device has an open subscription.
func (h *Hub) Online(ns, deviceID string) bool {
	h.mu.Lock()
	defer h.mu.Unlock()
	return h.state(ns).online[deviceID] > 0
}

// OnlineCount returns the number of online devices of ns other than except.
func (h *Hub) OnlineCount(ns, except string) int {
	h.mu.Lock()
	defer h.mu.Unlock()
	n := 0
	for d := range h.state(ns).online {
		if d != except {
			n++
		}
	}
	return n
}

// Subscribers returns the number of subscriptions of ns that receive
// events.
func (h *Hub) Subscribers(ns string) int {
	h.mu.Lock()
	defer h.mu.Unlock()
	if st := h.ns[ns]; st != nil {
		return len(st.subs)
	}
	return 0
}

func (h *Hub) closeWhere(ns string, err error, match func(*Sub) bool) {
	h.mu.Lock()
	defer h.mu.Unlock()
	for name, st := range h.ns {
		if ns != "" && name != ns {
			continue
		}
		for s := range st.subs {
			if match(s) {
				h.detach(s)
				s.close(err)
			}
		}
	}
}

// CloseDevice closes every subscription of a device.
func (h *Hub) CloseDevice(ns, deviceID string, err error) {
	h.closeWhere(ns, err, func(s *Sub) bool { return s.DeviceID == deviceID })
}

// CloseFamily closes the subscriptions opened with a refresh family.
func (h *Hub) CloseFamily(ns, familyID string, err error) {
	h.closeWhere(ns, err, func(s *Sub) bool { return s.FamilyID == familyID })
}

// CloseNamespace closes every subscription of ns.
func (h *Hub) CloseNamespace(ns string, err error) {
	h.closeWhere(ns, err, func(*Sub) bool { return true })
}

// CloseAll closes every subscription (shutdown).
func (h *Hub) CloseAll(err error) {
	h.closeWhere("", err, func(*Sub) bool { return true })
}
