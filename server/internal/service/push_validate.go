package service

import (
	"google.golang.org/grpc/codes"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/apierr"
	"buffer/server/internal/validate"
	"buffer/server/pkg/e2e"
)

func errHeader(field string) error {
	return apierr.New(codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_CLIP_HEADER, "invalid clip header", "field", field)
}

func errSequence(msg string) error {
	return apierr.New(codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_CHUNK_SEQUENCE, msg)
}

func errStaleEpoch(current uint32) error {
	if current == 0 {
		return apierr.New(codes.FailedPrecondition, bufferv1.ErrorReason_ERROR_REASON_NO_EPOCH, "no epoch yet")
	}
	return apierr.New(codes.FailedPrecondition, bufferv1.ErrorReason_ERROR_REASON_STALE_EPOCH, "stale epoch", "current_epoch", itoa(current))
}

func errClipExists() error {
	return apierr.New(codes.AlreadyExists, bufferv1.ErrorReason_ERROR_REASON_CLIP_ALREADY_EXISTS, "clip already exists")
}

func errOpaqueRequired() error {
	return apierr.New(codes.FailedPrecondition, bufferv1.ErrorReason_ERROR_REASON_OPAQUE_REQUIRED, "namespace requires opaque clips")
}

// validateHeader checks a ClipHeader (CONTRACT.md §7, §13.2, §13.4).
func (s *Server) validateHeader(p Principal, h *bufferv1.ClipHeader) error {
	c := s.Config()
	switch {
	case !validate.UUIDv7(h.ClipId):
		return apierr.InvalidID("clip_id")
	case h.SenderDeviceId != p.DeviceID:
		return apierr.New(codes.PermissionDenied, bufferv1.ErrorReason_ERROR_REASON_SENDER_MISMATCH, "sender is not the caller")
	case h.Kind != bufferv1.ClipKind_CLIP_KIND_TEXT && h.Kind != bufferv1.ClipKind_CLIP_KIND_IMAGE && h.Kind != bufferv1.ClipKind_CLIP_KIND_OPAQUE:
		return errHeader("kind")
	case h.Kind != bufferv1.ClipKind_CLIP_KIND_OPAQUE && nsOptions(c, p.Namespace).HideMetadata:
		return errOpaqueRequired()
	case e2e.ValidateKindMime(uint32(h.Kind), h.Mime) != nil:
		return errHeader("mime")
	case h.PlaintextSize == 0:
		return errHeader("plaintext_size")
	case e2e.ValidateSensitiveTTL(h.SensitiveTtlSeconds) != nil:
		return errHeader("sensitive_ttl_seconds")
	}
	l := c.EffectiveLimits(p.Namespace)
	// Opaque clips use the image limit on their padded size (§13.4).
	limit, kind := l.MaxTextBytes(), "text"
	switch h.Kind {
	case bufferv1.ClipKind_CLIP_KIND_IMAGE:
		limit, kind = l.MaxClipBytes(), "image"
	case bufferv1.ClipKind_CLIP_KIND_OPAQUE:
		limit, kind = l.MaxClipBytes(), "opaque"
	}
	if h.PlaintextSize > limit {
		return apierr.New(codes.ResourceExhausted, bufferv1.ErrorReason_ERROR_REASON_CLIP_TOO_LARGE, "clip too large",
			"max_bytes", itoa(limit), "kind", kind)
	}
	switch {
	case h.ChunkSize == 0 || h.ChunkSize > MaxChunkSize:
		return errHeader("chunk_size")
	case uint64(h.ChunkCount) != e2e.ChunkCount(h.PlaintextSize, h.ChunkSize):
		return errHeader("chunk_count")
	case h.ChunkCount > 1 && h.ChunkSize < MinChunkSize:
		return errHeader("chunk_size")
	case len(h.NoncePrefix) != e2e.NoncePrefixSize:
		return errHeader("nonce_prefix")
	case h.CreatedAt == nil || h.CreatedAt.Nanos < 0 || h.CreatedAt.Nanos > 999_999_999:
		return errHeader("created_at")
	}
	return nil
}

// chunkLen is the exact ciphertext length of chunk i.
func chunkLen(h *bufferv1.ClipHeader, i uint32) int {
	if i+1 < h.ChunkCount {
		return int(h.ChunkSize) + e2e.TagSize
	}
	return int(h.PlaintextSize-uint64(h.ChunkCount-1)*uint64(h.ChunkSize)) + e2e.TagSize
}
