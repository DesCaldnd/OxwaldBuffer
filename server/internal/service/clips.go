package service

import (
	"context"
	"errors"

	"google.golang.org/grpc/codes"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/apierr"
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
		clip, err = s.opts.Store.LatestClip(p.Namespace)
	} else {
		if !validate.UUIDv7(req.ClipId) {
			return apierr.InvalidID("clip_id")
		}
		clip, err = s.opts.Store.GetClip(p.Namespace, req.ClipId)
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
	return nil
}

// ListHistory implements ClipService.
func (c *ClipService) ListHistory(ctx context.Context, req *bufferv1.ListHistoryRequest) (*bufferv1.ListHistoryResponse, error) {
	s := c.s
	p, err := mustPrincipal(ctx)
	if err != nil {
		return nil, err
	}
	limit := s.Config().Limits.HistorySize
	if req.Limit > 0 && int(req.Limit) < limit {
		limit = int(req.Limit)
	}
	metas, err := s.opts.Store.ListClips(p.Namespace, limit)
	if err != nil {
		return nil, s.internal(ctx, "list history", err)
	}
	resp := &bufferv1.ListHistoryResponse{}
	for _, m := range metas {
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
	return &bufferv1.DeleteClipResponse{}, nil
}
