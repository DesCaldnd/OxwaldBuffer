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

		SigningPublicKey: d.SigningPublicKey,
		SigningKeyProof:  d.SigningKeyProof,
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
		CreatedAt:           &timestamppb.Timestamp{Seconds: m.CreatedAtSeconds, Nanos: m.CreatedAtNanos},
		SensitiveTtlSeconds: m.SensitiveTTLSeconds,
	}
}

// clipExpiresAt is ClipInfo.expires_at (contract v1.2 §13.1): the earlier of
// the TTL expiry (none while pinned) and the sensitive expiry; zero = none.
func clipExpiresAt(m store.ClipMeta, ttl time.Duration) time.Time {
	var exp time.Time
	if !m.Pinned {
		exp = m.ReceivedAt.Add(ttl)
	}
	if se := m.SensitiveExpiry(); !se.IsZero() && (exp.IsZero() || se.Before(exp)) {
		exp = se
	}
	return exp
}

// sender is the part of a device shown with its clips and files.
type sender struct {
	name     string
	platform bufferv1.Platform
}

// senderLookup returns the sender of a clip/file (zero if the device is
// gone).
type senderLookup func(ns, id string) sender

func (s *Server) lookupSender(ns, id string) sender {
	if d, err := s.opts.Store.GetDevice(ns, id); err == nil {
		return sender{d.DisplayName, bufferv1.Platform(d.Platform)}
	}
	return sender{}
}

// cachedSenders memoizes lookupSender for one response: a ListHistory or
// ListFiles page has many items from a few devices (each lookup is a store
// read and a JSON decode).
func (s *Server) cachedSenders() senderLookup {
	cache := map[[2]string]sender{}
	return func(ns, id string) sender {
		k := [2]string{ns, id}
		v, ok := cache[k]
		if !ok {
			v = s.lookupSender(ns, id)
			cache[k] = v
		}
		return v
	}
}

// clipInfo converts clip metadata; the sender's current name/platform are
// looked up (kept after revocation; empty if the device is gone).
func (s *Server) clipInfo(m store.ClipMeta) *bufferv1.ClipInfo {
	return s.clipInfoWith(m, s.lookupSender)
}

func (s *Server) clipInfoWith(m store.ClipMeta, senders senderLookup) *bufferv1.ClipInfo {
	snd := senders(m.Namespace, m.SenderID)
	return &bufferv1.ClipInfo{
		Header: headerProto(m), ReceivedAt: ts(m.ReceivedAt), CiphertextSize: m.CiphertextSize,
		Pinned: m.Pinned, PinnedAt: ts(m.PinnedAt), PinnedByDeviceId: m.PinnedBy,
		ExpiresAt:         ts(clipExpiresAt(m, s.Config().EffectiveLimits(m.Namespace).ClipTTL())),
		Signed:            len(m.Signature) > 0,
		SenderDisplayName: snd.name, SenderPlatform: snd.platform,
	}
}

// limits returns the ServerLimits of namespace ns under config c (its
// effective per-namespace limits, contract v1.2 §13.7).
func (s *Server) limits(c *config.Config, ns string) *bufferv1.ServerLimits {
	el := c.EffectiveLimits(ns)
	l := &bufferv1.ServerLimits{
		MaxClipBytes:             el.MaxClipBytes(),
		MaxTextBytes:             el.MaxTextBytes(),
		HistorySize:              uint32(el.HistorySize),
		ClipTtlSeconds:           uint32(el.ClipTTLHours) * 3600,
		MaxDevices:               uint32(el.MaxDevicesPerNamespace),
		MaxChunkSize:             MaxChunkSize,
		HeartbeatIntervalSeconds: uint32(s.opts.HeartbeatInterval / time.Second),
		AccessTokenTtlSeconds:    uint32(c.Tokens.AccessTTLMinutes) * 60,
		RefreshTokenTtlSeconds:   uint32(c.Tokens.RefreshTTLDays) * 86400,
		MaxPinned:                uint32(el.MaxPinned),
	}
	if s.filesEnabled() {
		l.MaxFileBytes = el.MaxFileBytes()
		l.FileTtlSeconds = uint32(el.FileTTLHours) * 3600
		l.FilesQuotaBytes = el.FilesQuotaBytes()
		l.UploadResumeSeconds = s.uploadResumeSeconds(c, ns)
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
