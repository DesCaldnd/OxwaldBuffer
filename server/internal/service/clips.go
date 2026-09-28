package service

import (
	"context"
	"errors"
	"time"

	"google.golang.org/grpc/codes"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/apierr"
	"buffer/server/internal/hub"
	"buffer/server/internal/store"
	"buffer/server/internal/validate"
)

// ClipService implements bufferv1.ClipServiceServer.
type ClipService struct {
	bufferv1.UnimplementedClipServiceServer
	s *Server
}

func errClipNotFound() error {
	return apierr.New(codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_CLIP_NOT_FOUND, "clip not found")
}

// clipVisible reports whether a stored clip may be served: a sensitive clip
// past its expiry is already invisible before the janitor deletes it
// (contract v1.2 §13.2).
func clipVisible(m store.ClipMeta, now time.Time) bool {
	exp := m.SensitiveExpiry()
	return exp.IsZero() || exp.After(now)
}

// latestVisibleClip returns the newest visible clip of ns.
func (s *Server) latestVisibleClip(ns string) (store.Clip, error) {
	metas, err := s.opts.Store.ListClips(ns, 0)
	if err != nil {
		return store.Clip{}, err
	}
	now := s.now()
	for _, m := range metas {
		if clipVisible(m, now) {
			return s.opts.Store.GetClip(ns, m.ID)
		}
	}
	return store.Clip{}, store.ErrNotFound
}

// Fetch implements ClipService.
func (c *ClipService) Fetch(req *bufferv1.FetchRequest, stream bufferv1.ClipService_FetchServer) error {
	s := c.s
	ctx := stream.Context()
	p, err := mustPrincipal(ctx)
	if err != nil {
		return err
	}
	var clip store.Clip
	if req.ClipId == "" {
		clip, err = s.latestVisibleClip(p.Namespace)
	} else {
		if !validate.UUIDv7(req.ClipId) {
			return apierr.InvalidID("clip_id")
		}
		clip, err = s.opts.Store.GetClip(p.Namespace, req.ClipId)
		if err == nil && !clipVisible(clip.ClipMeta, s.now()) {
			err = store.ErrNotFound
		}
	}
	if errors.Is(err, store.ErrNotFound) {
		return errClipNotFound()
	} else if err != nil {
		return s.internal(ctx, "fetch", err)
	}
	if err := stream.Send(&bufferv1.FetchResponse{Msg: &bufferv1.FetchResponse_Info{Info: s.clipInfo(clip.ClipMeta)}}); err != nil {
		return err
	}
	for i, ch := range clip.Chunks {
		msg := &bufferv1.EncryptedChunk{Index: uint32(i), IsLast: i == len(clip.Chunks)-1, Ciphertext: ch}
		if err := stream.Send(&bufferv1.FetchResponse{Msg: &bufferv1.FetchResponse_Chunk{Chunk: msg}}); err != nil {
			return err
		}
	}
	// The trailer only on request: clients <= 1.3 fail on unknown messages.
	if req.IncludeSignature && len(clip.Signature) > 0 {
		sig := &bufferv1.ContentSignature{Signature: clip.Signature}
		if err := stream.Send(&bufferv1.FetchResponse{Msg: &bufferv1.FetchResponse_Signature{Signature: sig}}); err != nil {
			return err
		}
	}
	return nil
}

// history selects the clips of ListHistory (contract v1.2 §13.1): every
// visible pinned clip plus up to historySize visible unpinned clips, newest
// first, at most limit in total (limit <= 0: no cap).
func history(metas []store.ClipMeta, historySize, limit int, now time.Time) []store.ClipMeta {
	var out []store.ClipMeta
	unpinned := 0
	for _, m := range metas {
		if limit > 0 && len(out) >= limit {
			break
		}
		if !clipVisible(m, now) {
			continue
		}
		if !m.Pinned {
			if unpinned >= historySize {
				continue
			}
			unpinned++
		}
		out = append(out, m)
	}
	return out
}

// ListHistory implements ClipService.
func (c *ClipService) ListHistory(ctx context.Context, req *bufferv1.ListHistoryRequest) (*bufferv1.ListHistoryResponse, error) {
	s := c.s
	p, err := mustPrincipal(ctx)
	if err != nil {
		return nil, err
	}
	metas, err := s.opts.Store.ListClips(p.Namespace, 0)
	if err != nil {
		return nil, s.internal(ctx, "list history", err)
	}
	resp := &bufferv1.ListHistoryResponse{}
	for _, m := range history(metas, s.Config().EffectiveLimits(p.Namespace).HistorySize, int(req.Limit), s.now()) {
		resp.Clips = append(resp.Clips, s.clipInfo(m))
	}
	return resp, nil
}

// DeleteClip implements ClipService.
func (c *ClipService) DeleteClip(ctx context.Context, req *bufferv1.DeleteClipRequest) (*bufferv1.DeleteClipResponse, error) {
	s := c.s
	p, err := mustPrincipal(ctx)
	if err != nil {
		return nil, err
	}
	if !validate.UUIDv7(req.ClipId) {
		return nil, apierr.InvalidID("clip_id")
	}
	defer s.lock(p.Namespace)()
	err = s.opts.Store.DeleteClip(p.Namespace, req.ClipId)
	if errors.Is(err, store.ErrNotFound) {
		return nil, errClipNotFound()
	} else if err != nil {
		return nil, s.internal(ctx, "delete clip", err)
	}
	s.publishClipDeleted(p.Namespace, req.ClipId, bufferv1.ClipDeletedReason_CLIP_DELETED_REASON_USER, p.DeviceID)
	s.itemsDeleted(ctx, p.Namespace, 1)
	return &bufferv1.DeleteClipResponse{}, nil
}

func errTooManyPinned(maxPinned int) error {
	return apierr.New(codes.ResourceExhausted, bufferv1.ErrorReason_ERROR_REASON_TOO_MANY_PINNED, "too many pinned clips",
		"max_pinned", itoa(maxPinned))
}

// PinClip implements ClipService (contract v1.2 §13.1).
func (c *ClipService) PinClip(ctx context.Context, req *bufferv1.PinClipRequest) (*bufferv1.PinClipResponse, error) {
	s := c.s
	p, err := mustPrincipal(ctx)
	if err != nil {
		return nil, err
	}
	if !validate.UUIDv7(req.ClipId) {
		return nil, apierr.InvalidID("clip_id")
	}
	limits := s.Config().EffectiveLimits(p.Namespace)
	defer s.lock(p.Namespace)()
	metas, err := s.opts.Store.ListClips(p.Namespace, 0)
	if err != nil {
		return nil, s.internal(ctx, "pin list", err)
	}
	now := s.now()
	var cur *store.ClipMeta
	pinned := 0
	for i, m := range metas {
		if m.ID == req.ClipId {
			cur = &metas[i]
		}
		if m.Pinned {
			pinned++
		}
	}
	if cur == nil || !clipVisible(*cur, now) {
		return nil, errClipNotFound()
	}
	if cur.Pinned == req.Pinned {
		return &bufferv1.PinClipResponse{Clip: s.clipInfo(*cur)}, nil
	}
	if req.Pinned && pinned >= limits.MaxPinned {
		return nil, errTooManyPinned(limits.MaxPinned)
	}
	m, err := s.opts.Store.SetClipPinned(p.Namespace, req.ClipId, req.Pinned, now, p.DeviceID)
	if errors.Is(err, store.ErrNotFound) {
		return nil, errClipNotFound()
	} else if err != nil {
		return nil, s.internal(ctx, "pin set", err)
	}
	info := s.clipInfo(m)
	ev := event(now)
	ev.Payload = &bufferv1.Event_ClipPinned{ClipPinned: &bufferv1.ClipPinned{
		ClipId: m.ID, Pinned: m.Pinned, ByDeviceId: p.DeviceID, Clip: info,
	}}
	s.publish(p.Namespace, ev, hub.Target{})
	if !req.Pinned {
		// The clip counts towards history_size again (the TTL applies at
		// the next janitor run).
		evicted, err := s.opts.Store.EvictClips(p.Namespace, limits.HistorySize)
		if err != nil {
			return nil, s.internal(ctx, "unpin evict", err)
		}
		for _, id := range evicted {
			s.publishClipDeleted(p.Namespace, id, bufferv1.ClipDeletedReason_CLIP_DELETED_REASON_EVICTED, "")
		}
		s.itemsDeleted(ctx, p.Namespace, len(evicted))
	}
	s.opts.Log.DebugContext(ctx, "clip pin changed", "namespace", p.Namespace, "clip", m.ID, "pinned", m.Pinned)
	return &bufferv1.PinClipResponse{Clip: info}, nil
}
