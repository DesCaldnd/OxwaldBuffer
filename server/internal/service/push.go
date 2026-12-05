package service

import (
	"context"
	"crypto/ed25519"
	"errors"
	"io"
	"time"

	"google.golang.org/grpc/codes"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/apierr"
	"buffer/server/internal/hub"
	"buffer/server/internal/store"
)

type recvResult[T any] struct {
	msg T
	err error
}

// streamReceiver reads a client stream in a goroutine so reads can time out
// (Push and Upload idle timeout).
type streamReceiver[T any] struct {
	ctx     context.Context
	msgs    chan recvResult[T]
	timeout time.Duration
	what    string
}

func newStreamReceiver[T any](ctx context.Context, recv func() (T, error), timeout time.Duration, what string) *streamReceiver[T] {
	r := &streamReceiver[T]{ctx: ctx, msgs: make(chan recvResult[T]), timeout: timeout, what: what}
	go func() {
		for {
			m, err := recv()
			select {
			case r.msgs <- recvResult[T]{m, err}:
			case <-ctx.Done():
				return
			}
			if err != nil {
				return
			}
		}
	}()
	return r
}

func (r *streamReceiver[T]) recv() (T, error) {
	t := time.NewTimer(r.timeout)
	defer t.Stop()
	var zero T
	select {
	case res := <-r.msgs:
		return res.msg, res.err
	case <-t.C:
		return zero, errSequence(r.what + " stream idle timeout")
	case <-r.ctx.Done():
		return zero, r.ctx.Err()
	}
}

// Push implements ClipService.
func (c *ClipService) Push(stream bufferv1.ClipService_PushServer) error {
	s := c.s
	p, err := mustPrincipal(stream.Context())
	if err != nil {
		return err
	}
	ctx, cancel := context.WithCancel(stream.Context())
	defer cancel()
	r := newStreamReceiver(ctx, stream.Recv, s.opts.PushIdleTimeout, "push")
	first, err := r.recv()
	if err == io.EOF || (err == nil && first.GetHeader() == nil) {
		return errHeader("header")
	} else if err != nil {
		return err
	}
	h := first.GetHeader()
	if err := s.validateHeader(p, h); err != nil {
		return err
	}
	st, err := s.opts.Store.GetNamespace(p.Namespace)
	if err != nil {
		return s.internal(ctx, "push state", err)
	}
	if st.CurrentEpoch == 0 || h.Epoch != st.CurrentEpoch {
		return errStaleEpoch(st.CurrentEpoch)
	}
	if ok, err := s.opts.Store.HasClip(p.Namespace, h.ClipId); err != nil {
		return s.internal(ctx, "push exists", err)
	} else if ok {
		return errClipExists()
	}
	body, err := readChunks(r, h)
	if err != nil {
		return err
	}
	info, err := s.commitClip(ctx, p, h, body)
	if err != nil {
		return err
	}
	return stream.SendAndClose(&bufferv1.PushResponse{Clip: info})
}

// errSignature: a ContentSignature trailer of the wrong length.
func errSignature() error {
	return apierr.New(codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_SIGNATURE, "invalid signature", "field", "signature")
}

// validSignatureTrailer checks a ContentSignature trailer (contract v1.2
// §13.3): only directly after the last chunk, at most once, 64 bytes.
func validSignatureTrailer(sig *bufferv1.ContentSignature, chunksDone bool, have []byte) error {
	switch {
	case !chunksDone:
		return errSequence("signature before the last chunk")
	case have != nil:
		return errSequence("second signature")
	case len(sig.Signature) != ed25519.SignatureSize:
		return errSignature()
	}
	return nil
}

// pushed is a fully received clip body.
type pushed struct {
	chunks    [][]byte
	total     uint64
	signature []byte
}

// readChunks reads exactly h.ChunkCount valid chunks, an optional signature
// trailer, then EOF.
func readChunks(r *streamReceiver[*bufferv1.PushRequest], h *bufferv1.ClipHeader) (pushed, error) {
	// The slice grows with the chunks actually received, not with the
	// client-declared count.
	b := pushed{chunks: make([][]byte, 0, min(h.ChunkCount, 64))}
	for {
		m, err := r.recv()
		if err == io.EOF {
			break
		}
		if err != nil {
			return pushed{}, err
		}
		i := uint32(len(b.chunks))
		if sig := m.GetSignature(); sig != nil {
			if err := validSignatureTrailer(sig, i == h.ChunkCount, b.signature); err != nil {
				return pushed{}, err
			}
			b.signature = sig.Signature
			continue
		}
		ch := m.GetChunk()
		switch {
		case ch == nil:
			return pushed{}, errSequence("unexpected message after header")
		case b.signature != nil:
			return pushed{}, errSequence("chunk after signature")
		case i >= h.ChunkCount:
			return pushed{}, errSequence("too many chunks")
		case ch.Index != i:
			return pushed{}, errSequence("chunk out of order")
		case ch.IsLast != (i+1 == h.ChunkCount):
			return pushed{}, errSequence("wrong is_last")
		case len(ch.Ciphertext) != chunkLen(h, i):
			return pushed{}, errSequence("wrong chunk length")
		}
		b.chunks = append(b.chunks, ch.Ciphertext)
		b.total += uint64(len(ch.Ciphertext))
	}
	if uint32(len(b.chunks)) != h.ChunkCount {
		return pushed{}, errSequence("missing chunks")
	}
	return b, nil
}

// commitClip stores a fully received clip and emits events.
func (s *Server) commitClip(ctx context.Context, p Principal, h *bufferv1.ClipHeader, body pushed) (*bufferv1.ClipInfo, error) {
	defer s.lock(p.Namespace)()
	// The sender may have been revoked (or logged out) during the upload.
	if err := s.recheckLocked(ctx, p); err != nil {
		return nil, err
	}
	st, err := s.opts.Store.GetNamespace(p.Namespace)
	if err != nil {
		return nil, s.internal(ctx, "commit state", err)
	}
	if h.Epoch != st.CurrentEpoch || (s.opts.Pass != nil && st.RotationRequired) {
		return nil, errStaleEpoch(st.CurrentEpoch)
	}
	now := s.now()
	s.mu.Lock()
	if last := s.lastClip[p.Namespace]; !now.After(last) {
		now = last.Add(time.Nanosecond)
	}
	s.lastClip[p.Namespace] = now
	s.mu.Unlock()
	meta := store.ClipMeta{
		Namespace: p.Namespace, ID: h.ClipId, Epoch: h.Epoch, SenderID: h.SenderDeviceId, Kind: int32(h.Kind), Mime: h.Mime,
		PlaintextSize: h.PlaintextSize, ChunkSize: h.ChunkSize, ChunkCount: h.ChunkCount, NoncePrefix: h.NoncePrefix,
		CreatedAtSeconds: h.CreatedAt.Seconds, CreatedAtNanos: h.CreatedAt.Nanos, ReceivedAt: now, CiphertextSize: body.total,
		SensitiveTTLSeconds: h.SensitiveTtlSeconds, Signature: body.signature,
	}
	evicted, err := s.opts.Store.PutClip(store.Clip{ClipMeta: meta, Chunks: body.chunks}, s.Config().EffectiveLimits(p.Namespace).HistorySize)
	if errors.Is(err, store.ErrExists) {
		return nil, errClipExists()
	} else if err != nil {
		return nil, s.internal(ctx, "commit put", err)
	}
	s.cachePutClip(meta, body.chunks)
	s.cacheDropClips(p.Namespace, evicted...)
	info := s.clipInfo(meta)
	ev := event(now)
	ev.Payload = &bufferv1.Event_ClipAdded{ClipAdded: &bufferv1.ClipAdded{Clip: info}}
	s.publish(p.Namespace, ev, hub.Target{})
	s.recordMetric(ctx, p, "buffer.clips_pushed", 1, "")
	for _, id := range evicted {
		s.publishClipDeleted(p.Namespace, id, bufferv1.ClipDeletedReason_CLIP_DELETED_REASON_EVICTED, "")
	}
	s.itemsDeleted(ctx, p.Namespace, len(evicted))
	s.opts.Log.DebugContext(ctx, "clip stored", "namespace", p.Namespace, "clip", h.ClipId, "bytes", body.total)
	return info, nil
}
