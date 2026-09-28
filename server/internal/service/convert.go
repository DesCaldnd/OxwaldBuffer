package service

import (
	"strconv"
	"time"

	"google.golang.org/protobuf/types/known/timestamppb"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/config"
	"buffer/server/internal/store"
)

func itoa[T ~uint32 | ~uint64 | ~int](v T) string { return strconv.FormatUint(uint64(v), 10) }

func ts(t time.Time) *timestamppb.Timestamp {
	if t.IsZero() {
		return nil
	}
	return timestamppb.New(t)
}

// deviceInfo converts a stored device; pwv is the namespace's current pwv.
func (s *Server) deviceInfo(d store.Device, pwv string) *bufferv1.DeviceInfo {
	online := s.opts.Hub.Online(d.Namespace, d.ID)
	lastSeen := d.LastSeenAt
	if online {
		lastSeen = s.now()
	}
	return &bufferv1.DeviceInfo{
		DeviceId:      d.ID,
		DisplayName:   d.DisplayName,
		Platform:      bufferv1.Platform(d.Platform),
		PublicKey:     d.PublicKey,
		DeviceProof:   d.Proof,
		RegisteredAt:  ts(d.RegisteredAt),
		LastSeenAt:    ts(lastSeen),
		Online:        online && !d.Revoked,
		KeyEpoch:      d.KeyEpoch,
		NeedsRelogin:  d.ProofPwv != pwv,
		Revoked:       d.Revoked,
		ClientVersion: d.ClientVersion,
	}
}

func (s *Server) deviceInfos(ds []store.Device, pwv string, includeRevoked bool) []*bufferv1.DeviceInfo {
	out := make([]*bufferv1.DeviceInfo, 0, len(ds))
	for _, d := range ds {
		if d.Revoked && !includeRevoked {
			continue
		}
		out = append(out, s.deviceInfo(d, pwv))
	}
	return out
}

func epochInfo(e store.Epoch) *bufferv1.EpochInfo {
	return &bufferv1.EpochInfo{
		Epoch: e.Epoch, CreatedAt: ts(e.CreatedAt), CreatedByDeviceId: e.CreatedBy,
		Reason: bufferv1.EpochReason(e.Reason),
	}
}

func envelopeProto(e store.Envelope) *bufferv1.KeyEnvelope {
	return &bufferv1.KeyEnvelope{
		Epoch: e.Epoch, SenderDeviceId: e.Sender, RecipientDeviceId: e.Recipient,
		HkdfSalt: e.HKDFSalt, Nonce: e.Nonce, Ciphertext: e.Ciphertext,
		SenderPublicKey: e.SenderPublicKey, SenderDeviceProof: e.SenderProof, CreatedAt: ts(e.CreatedAt),
	}
}

func headerProto(m store.ClipMeta) *bufferv1.ClipHeader {
	return &bufferv1.ClipHeader{
		ClipId: m.ID, Epoch: m.Epoch, SenderDeviceId: m.SenderID, Kind: bufferv1.ClipKind(m.Kind), Mime: m.Mime,
		PlaintextSize: m.PlaintextSize, ChunkSize: m.ChunkSize, ChunkCount: m.ChunkCount, NoncePrefix: m.NoncePrefix,
		CreatedAt: &timestamppb.Timestamp{Seconds: m.CreatedAtSeconds, Nanos: m.CreatedAtNanos},
	}
}

// clipInfo converts clip metadata; the sender's current name/platform are
// looked up (kept after revocation; empty if the device is gone).
func (s *Server) clipInfo(m store.ClipMeta) *bufferv1.ClipInfo {
	ci := &bufferv1.ClipInfo{Header: headerProto(m), ReceivedAt: ts(m.ReceivedAt), CiphertextSize: m.CiphertextSize}
	if d, err := s.opts.Store.GetDevice(m.Namespace, m.SenderID); err == nil {
		ci.SenderDisplayName = d.DisplayName
		ci.SenderPlatform = bufferv1.Platform(d.Platform)
	}
	return ci
}

func (s *Server) limits(c *config.Config) *bufferv1.ServerLimits {
	l := &bufferv1.ServerLimits{
		MaxClipBytes:             c.MaxClipBytes(),
		MaxTextBytes:             c.MaxTextBytes(),
		HistorySize:              uint32(c.Limits.HistorySize),
		ClipTtlSeconds:           uint32(c.Limits.ClipTTLHours) * 3600,
		MaxDevices:               uint32(c.Limits.MaxDevicesPerNamespace),
		MaxChunkSize:             MaxChunkSize,
		HeartbeatIntervalSeconds: uint32(s.opts.HeartbeatInterval / time.Second),
		AccessTokenTtlSeconds:    uint32(c.Tokens.AccessTTLMinutes) * 60,
		RefreshTokenTtlSeconds:   uint32(c.Tokens.RefreshTTLDays) * 86400,
	}
	if s.filesEnabled() {
		l.MaxFileBytes = c.MaxFileBytes()
		l.FileTtlSeconds = uint32(c.Limits.FileTTLHours) * 3600
		l.FilesQuotaBytes = c.FilesQuotaBytes()
		l.UploadResumeSeconds = s.uploadResumeSeconds(c, "")
	}
	return l
}

func accessTTL(c *config.Config) time.Duration {
	return time.Duration(c.Tokens.AccessTTLMinutes) * time.Minute
}

func refreshTTL(c *config.Config) time.Duration {
	return time.Duration(c.Tokens.RefreshTTLDays) * 24 * time.Hour
}

func event(at time.Time) *bufferv1.Event { return &bufferv1.Event{At: ts(at)} }
