package testclient

import (
	"context"
	"fmt"
	"time"

	"google.golang.org/genproto/googleapis/rpc/errdetails"
	"google.golang.org/grpc/status"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/pkg/e2e"
)

// Reason returns the buffer.v1 ErrorReason carried by err (UNSPECIFIED if none).
func Reason(err error) bufferv1.ErrorReason {
	st, ok := status.FromError(err)
	if !ok || err == nil {
		return bufferv1.ErrorReason_ERROR_REASON_UNSPECIFIED
	}
	for _, d := range st.Details() {
		if info, ok := d.(*errdetails.ErrorInfo); ok && info.Domain == "buffer.v1" {
			return bufferv1.ErrorReason(bufferv1.ErrorReason_value[info.Reason])
		}
	}
	return bufferv1.ErrorReason_ERROR_REASON_UNSPECIFIED
}

func isReason(err error, r bufferv1.ErrorReason) bool { return Reason(err) == r }

// Push encrypts data with the current epoch key and uploads it.
func (c *Client) Push(ctx context.Context, kind bufferv1.ClipKind, mime string, data []byte) (*bufferv1.ClipInfo, error) {
	return c.PushWith(ctx, kind, mime, data, PushOptions{})
}

// PushText pushes a text clip.
func (c *Client) PushText(ctx context.Context, text string) (*bufferv1.ClipInfo, error) {
	return c.Push(ctx, bufferv1.ClipKind_CLIP_KIND_TEXT, e2e.MimeText, []byte(text))
}

// Fetch downloads and decrypts a clip (empty id = latest). Opaque clips are
// returned as their padded inner envelope; use FetchWith to unwrap them.
func (c *Client) Fetch(ctx context.Context, clipID string) ([]byte, *bufferv1.ClipInfo, error) {
	f, err := c.FetchWith(ctx, clipID, false)
	if f == nil {
		return nil, nil, err
	}
	return f.Plaintext, f.Info, err
}

// Subscription is an open event stream.
type Subscription struct {
	// Events receives every event (after key handling). Closed when the
	// stream ends; Err then holds the reason.
	Events <-chan *bufferv1.Event
	done   chan struct{}
	err    error
	cancel context.CancelFunc
}

// Err waits for the stream to end and returns why.
func (s *Subscription) Err() error {
	<-s.done
	return s.err
}

// Close ends the stream.
func (s *Subscription) Close() { s.cancel() }

// Subscribe opens the event stream and handles key exchange automatically:
// KeyRequested → SubmitEnvelopes (if the requester's proof verifies),
// EnvelopeAvailable → unwrap, EpochRotated → track epoch, Welcome → SyncKeys.
func (c *Client) Subscribe(ctx context.Context, req *bufferv1.SubscribeRequest) (*Subscription, error) {
	ctx, cancel := context.WithCancel(ctx)
	st, err := c.Events.Subscribe(c.Ctx(ctx), req)
	if err != nil {
		cancel()
		return nil, err
	}
	out := make(chan *bufferv1.Event, 256)
	s := &Subscription{Events: out, done: make(chan struct{}), cancel: cancel}
	go func() {
		defer close(s.done)
		defer close(out)
		for {
			ev, err := st.Recv()
			if err != nil {
				s.err = err
				return
			}
			c.handle(ctx, ev)
			select {
			case out <- ev:
			case <-ctx.Done():
				s.err = ctx.Err()
				return
			}
		}
	}()
	return s, nil
}

func (c *Client) handle(ctx context.Context, ev *bufferv1.Event) {
	switch p := ev.Payload.(type) {
	case *bufferv1.Event_Welcome:
		c.setEpoch(p.Welcome.CurrentEpoch)
		_ = c.SyncKeys(ctx)
	case *bufferv1.Event_KeyRequested:
		_ = c.serveKey(ctx, p.KeyRequested.Device)
	case *bufferv1.Event_EnvelopeAvailable:
		_ = c.acceptEnvelope(p.EnvelopeAvailable.Envelope)
	case *bufferv1.Event_EpochRotated:
		c.setEpoch(p.EpochRotated.Epoch.GetEpoch())
	}
}

// WaitForKey polls until the client holds K_ns for epoch.
func (c *Client) WaitForKey(ctx context.Context, epoch uint32) error {
	for c.Key(epoch) == nil {
		select {
		case <-ctx.Done():
			return fmt.Errorf("testclient: waiting for key of epoch %d: %w", epoch, ctx.Err())
		case <-time.After(10 * time.Millisecond):
		}
	}
	return nil
}
