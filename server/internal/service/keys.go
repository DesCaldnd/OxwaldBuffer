package service

import (
	"bytes"
	"context"
	"errors"
	"slices"

	"google.golang.org/grpc/codes"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/apierr"
	"buffer/server/internal/hub"
	"buffer/server/internal/store"
	"buffer/server/internal/validate"
	"buffer/server/pkg/e2e"
)

// KeyService implements bufferv1.KeyServiceServer.
type KeyService struct {
	bufferv1.UnimplementedKeyServiceServer
	s *Server
}

func errEnvelope(field string) error {
	return apierr.New(codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_ENVELOPE, "invalid envelope", "field", field)
}

func errDeviceNotFound() error {
	return apierr.New(codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_DEVICE_NOT_FOUND, "device not found")
}

func errEpochNotFound() error {
	return apierr.New(codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_EPOCH_NOT_FOUND, "epoch not found")
}

func (s *Server) pwv(ns string) string {
	if n := s.Config().Namespace(ns); n != nil {
		return n.Pwv
	}
	return ""
}

// ListDevices implements KeyService.
func (k *KeyService) ListDevices(ctx context.Context, req *bufferv1.ListDevicesRequest) (*bufferv1.ListDevicesResponse, error) {
	s := k.s
	p, err := mustPrincipal(ctx)
	if err != nil {
		return nil, err
	}
	devices, err := s.opts.Store.ListDevices(p.Namespace)
	if err != nil {
		return nil, s.internal(ctx, "list devices", err)
	}
	st, err := s.opts.Store.GetNamespace(p.Namespace)
	if err != nil {
		return nil, s.internal(ctx, "list state", err)
	}
	resp := &bufferv1.ListDevicesResponse{
		Devices: s.deviceInfos(devices, s.pwv(p.Namespace), req.IncludeRevoked), CurrentEpoch: st.CurrentEpoch,
		RotationRequired: st.RotationRequired, MinLiveEpoch: minLiveEpoch(st),
	}
	if st.CurrentEpoch > 0 {
		if e, err := s.opts.Store.GetEpoch(p.Namespace, st.CurrentEpoch); err == nil {
			resp.CurrentEpochInfo = epochInfo(e)
		}
	}
	return resp, nil
}

// checkEnvelopes validates envelopes from the caller and converts them.
// wantEpoch == 0 means "any existing epoch <= current". Caller holds the lock.
func (s *Server) checkEnvelopes(p Principal, envs []*bufferv1.KeyEnvelope, wantEpoch, current uint32) ([]store.Envelope, map[string]bool, error) {
	sender, err := s.opts.Store.GetDevice(p.Namespace, p.DeviceID)
	if err != nil {
		return nil, nil, err
	}
	now := s.now()
	out := make([]store.Envelope, 0, len(envs))
	recipients := map[string]bool{}
	for _, ke := range envs {
		switch {
		case wantEpoch != 0 && ke.Epoch != wantEpoch:
			return nil, nil, errEnvelope("epoch")
		case ke.SenderDeviceId != p.DeviceID:
			return nil, nil, apierr.New(codes.PermissionDenied, bufferv1.ErrorReason_ERROR_REASON_SENDER_MISMATCH, "sender is not the caller")
		case !s.validDeviceID(ke.RecipientDeviceId):
			return nil, nil, errEnvelope("recipient_device_id")
		case len(ke.HkdfSalt) != e2e.EnvelopeSalt:
			return nil, nil, errEnvelope("hkdf_salt")
		case len(ke.Nonce) != e2e.NonceSize:
			return nil, nil, errEnvelope("nonce")
		case len(ke.Ciphertext) != e2e.KeySize+e2e.TagSize:
			return nil, nil, errEnvelope("ciphertext")
		case wantEpoch == 0 && (ke.Epoch == 0 || ke.Epoch > current):
			return nil, nil, errEpochNotFound()
		}
		r, err := s.opts.Store.GetDevice(p.Namespace, ke.RecipientDeviceId)
		if errors.Is(err, store.ErrNotFound) {
			return nil, nil, errDeviceNotFound()
		} else if err != nil {
			return nil, nil, err
		}
		if r.Revoked {
			return nil, nil, errEnvelope("recipient_device_id")
		}
		recipients[r.ID] = true
		out = append(out, store.Envelope{
			Namespace: p.Namespace, Epoch: ke.Epoch, Sender: p.DeviceID, Recipient: r.ID,
			HKDFSalt: ke.HkdfSalt, Nonce: ke.Nonce, Ciphertext: ke.Ciphertext,
			SenderPublicKey: sender.PublicKey, SenderProof: sender.Proof, CreatedAt: now,
		})
	}
	return out, recipients, nil
}

func (s *Server) publishEnvelopes(ns string, envs []store.Envelope) {
	for _, e := range envs {
		ev := event(s.now())
		ev.Payload = &bufferv1.Event_EnvelopeAvailable{EnvelopeAvailable: &bufferv1.EnvelopeAvailable{Envelope: envelopeProto(e)}}
		s.publish(ns, ev, hub.Target{Device: e.Recipient})
	}
}

func asAPI(err error) bool {
	return apierr.ReasonOf(err) != bufferv1.ErrorReason_ERROR_REASON_UNSPECIFIED
}

// CreateEpoch implements KeyService.
func (k *KeyService) CreateEpoch(ctx context.Context, req *bufferv1.CreateEpochRequest) (*bufferv1.CreateEpochResponse, error) {
	s := k.s
	p, err := mustPrincipal(ctx)
	if err != nil {
		return nil, err
	}
	defer s.lock(p.Namespace)()
	if s.opts.Pass != nil {
		if err := s.recheckLocked(ctx, p); err != nil {
			return nil, err
		}
	}
	envs, recipients, err := s.checkEnvelopes(p, req.Envelopes, max(req.Epoch, 1), 0)
	if err != nil {
		if asAPI(err) {
			return nil, err
		}
		return nil, s.internal(ctx, "create epoch check", err)
	}
	reason := req.Reason
	if reason == bufferv1.EpochReason_EPOCH_REASON_UNSPECIFIED {
		reason = bufferv1.EpochReason_EPOCH_REASON_MANUAL
	}
	e := store.Epoch{Namespace: p.Namespace, Epoch: req.Epoch, CreatedAt: s.now(), CreatedBy: p.DeviceID, Reason: int32(reason)}
	if err := s.opts.Store.CreateEpoch(e, envs); err != nil {
		if apiErr := epochError(err); apiErr != nil {
			return nil, apiErr
		}
		return nil, s.internal(ctx, "create epoch", err)
	}
	ev := event(e.CreatedAt)
	ev.Payload = &bufferv1.Event_EpochRotated{EpochRotated: &bufferv1.EpochRotated{Epoch: epochInfo(e)}}
	s.publish(p.Namespace, ev, hub.Target{})
	s.publishEnvelopes(p.Namespace, envs)
	pwv := s.pwv(p.Namespace)
	devices, err := s.opts.Store.ListDevices(p.Namespace)
	if err == nil {
		for _, d := range devices {
			if d.ID != p.DeviceID && !recipients[d.ID] {
				s.requestKeyIfMissing(d, e.Epoch, pwv)
			}
		}
	}
	s.opts.Log.InfoContext(ctx, "epoch created", "namespace", p.Namespace, "epoch", e.Epoch, "by", p.DeviceID)
	// With no live clip/file of an older epoch min_live_epoch moves up.
	s.updateMinLiveEpoch(ctx, p.Namespace)
	return &bufferv1.CreateEpochResponse{Epoch: epochInfo(e)}, nil
}

// SubmitEnvelopes implements KeyService.
func (k *KeyService) SubmitEnvelopes(ctx context.Context, req *bufferv1.SubmitEnvelopesRequest) (*bufferv1.SubmitEnvelopesResponse, error) {
	s := k.s
	p, err := mustPrincipal(ctx)
	if err != nil {
		return nil, err
	}
	defer s.lock(p.Namespace)()
	if s.opts.Pass != nil {
		if err := s.recheckLocked(ctx, p); err != nil {
			return nil, err
		}
	}
	st, err := s.opts.Store.GetNamespace(p.Namespace)
	if err != nil {
		return nil, s.internal(ctx, "submit state", err)
	}
	envs, _, err := s.checkEnvelopes(p, req.Envelopes, 0, st.CurrentEpoch)
	if err != nil {
		if asAPI(err) {
			return nil, err
		}
		return nil, s.internal(ctx, "submit check", err)
	}
	// Envelopes of garbage-collected epochs (below min_live_epoch, contract
	// v1.2 §13.6) are dropped: older key holders still send them.
	minLive := minLiveEpoch(st)
	envs = slices.DeleteFunc(envs, func(e store.Envelope) bool { return e.Epoch < minLive })
	if err := s.opts.Store.PutEnvelopes(p.Namespace, envs); err != nil {
		return nil, s.internal(ctx, "submit put", err)
	}
	s.publishEnvelopes(p.Namespace, envs)
	return &bufferv1.SubmitEnvelopesResponse{Stored: uint32(len(envs))}, nil
}

// GetEnvelopes implements KeyService.
func (k *KeyService) GetEnvelopes(ctx context.Context, req *bufferv1.GetEnvelopesRequest) (*bufferv1.GetEnvelopesResponse, error) {
	s := k.s
	p, err := mustPrincipal(ctx)
	if err != nil {
		return nil, err
	}
	envs, err := s.opts.Store.ListEnvelopes(p.Namespace, p.DeviceID, req.MinEpoch)
	if err != nil {
		return nil, s.internal(ctx, "get envelopes", err)
	}
	resp := &bufferv1.GetEnvelopesResponse{}
	for _, e := range envs {
		resp.Envelopes = append(resp.Envelopes, envelopeProto(e))
	}
	return resp, nil
}

// RequestKey implements KeyService.
func (k *KeyService) RequestKey(ctx context.Context, req *bufferv1.RequestKeyRequest) (*bufferv1.RequestKeyResponse, error) {
	s := k.s
	p, err := mustPrincipal(ctx)
	if err != nil {
		return nil, err
	}
	if ok, wait := s.keyReq.Allow(p.Namespace + "\x00" + p.DeviceID); !ok {
		return nil, apierr.RateLimited(retrySeconds(wait))
	}
	st, err := s.opts.Store.GetNamespace(p.Namespace)
	if err != nil {
		return nil, s.internal(ctx, "request key state", err)
	}
	epoch := req.Epoch
	if epoch == 0 {
		epoch = st.CurrentEpoch
	}
	// Epochs below min_live_epoch are garbage-collected (contract v1.2 §13.6).
	if epoch == 0 || epoch > st.CurrentEpoch || epoch < minLiveEpoch(st) {
		return nil, errEpochNotFound()
	}
	d, err := s.opts.Store.GetDevice(p.Namespace, p.DeviceID)
	if err != nil {
		return nil, s.internal(ctx, "request key device", err)
	}
	s.publishKeyRequested(d, epoch, s.pwv(p.Namespace))
	return &bufferv1.RequestKeyResponse{OnlineDevices: uint32(s.opts.Hub.OnlineCount(p.Namespace, p.DeviceID))}, nil
}

// RevokeDevice implements KeyService.
func (k *KeyService) RevokeDevice(ctx context.Context, req *bufferv1.RevokeDeviceRequest) (*bufferv1.RevokeDeviceResponse, error) {
	s := k.s
	p, err := mustPrincipal(ctx)
	if err != nil {
		return nil, err
	}
	if !s.validDeviceID(req.DeviceId) {
		return nil, apierr.InvalidID("device_id")
	}
	if req.DeviceId == p.DeviceID {
		return nil, apierr.New(codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_CANNOT_REVOKE_SELF, "cannot revoke self")
	}
	if err := s.allowDeviceManagement(ctx, p, req.DeviceId); err != nil {
		return nil, err
	}
	if err := s.revokeDevice(ctx, p.Namespace, req.DeviceId, p.DeviceID); err != nil {
		return nil, err
	}
	return &bufferv1.RevokeDeviceResponse{RotationRequired: true}, nil
}

// RenameDevice implements KeyService.
func (k *KeyService) RenameDevice(ctx context.Context, req *bufferv1.RenameDeviceRequest) (*bufferv1.RenameDeviceResponse, error) {
	s := k.s
	p, err := mustPrincipal(ctx)
	if err != nil {
		return nil, err
	}
	if !s.validDeviceID(req.DeviceId) {
		return nil, apierr.InvalidID("device_id")
	}
	if err := s.allowDeviceManagement(ctx, p, req.DeviceId); err != nil {
		return nil, err
	}
	name, ok := validate.DisplayName(req.DisplayName)
	if !ok {
		return nil, errDisplayName()
	}
	defer s.lock(p.Namespace)()
	d, err := s.opts.Store.GetDevice(p.Namespace, req.DeviceId)
	if errors.Is(err, store.ErrNotFound) || (err == nil && d.Revoked) {
		return nil, errDeviceNotFound()
	} else if err != nil {
		return nil, s.internal(ctx, "rename get", err)
	}
	d.DisplayName = name
	if err := s.opts.Store.PutDevice(d); err != nil {
		return nil, s.internal(ctx, "rename put", err)
	}
	return &bufferv1.RenameDeviceResponse{Device: s.publishDeviceUpdated(d, s.pwv(p.Namespace))}, nil
}

// RegisterSigningKey implements KeyService (contract v1.2 §13.3).
func (k *KeyService) RegisterSigningKey(ctx context.Context, req *bufferv1.RegisterSigningKeyRequest) (*bufferv1.RegisterSigningKeyResponse, error) {
	s := k.s
	p, err := mustPrincipal(ctx)
	if err != nil {
		return nil, err
	}
	if err := validateSigningKey(req.SigningPublicKey, req.SigningKeyProof); err != nil {
		return nil, err
	}
	defer s.lock(p.Namespace)()
	d, err := s.opts.Store.GetDevice(p.Namespace, p.DeviceID)
	if err != nil {
		return nil, s.internal(ctx, "register signing key get", err)
	}
	pwv := s.pwv(p.Namespace)
	if bytes.Equal(d.SigningPublicKey, req.SigningPublicKey) && bytes.Equal(d.SigningKeyProof, req.SigningKeyProof) {
		return &bufferv1.RegisterSigningKeyResponse{Device: s.deviceInfo(d, pwv)}, nil
	}
	if s.opts.Pass != nil {
		return nil, apierr.New(codes.PermissionDenied, bufferv1.ErrorReason_ERROR_REASON_INVALID_KEY_MATERIAL, "change device keys in OxwaldPass")
	}
	d.SigningPublicKey, d.SigningKeyProof = req.SigningPublicKey, req.SigningKeyProof
	if err := s.opts.Store.PutDevice(d); err != nil {
		return nil, s.internal(ctx, "register signing key put", err)
	}
	s.opts.Log.InfoContext(ctx, "signing key registered", "namespace", p.Namespace, "device", p.DeviceID)
	return &bufferv1.RegisterSigningKeyResponse{Device: s.publishDeviceUpdated(d, pwv)}, nil
}

// ListEpochs implements KeyService (contract v1.2 §13.6).
func (k *KeyService) ListEpochs(ctx context.Context, _ *bufferv1.ListEpochsRequest) (*bufferv1.ListEpochsResponse, error) {
	s := k.s
	p, err := mustPrincipal(ctx)
	if err != nil {
		return nil, err
	}
	st, err := s.opts.Store.GetNamespace(p.Namespace)
	if err != nil {
		return nil, s.internal(ctx, "list epochs state", err)
	}
	epochs, err := s.opts.Store.ListEpochs(p.Namespace)
	if err != nil {
		return nil, s.internal(ctx, "list epochs", err)
	}
	resp := &bufferv1.ListEpochsResponse{CurrentEpoch: st.CurrentEpoch, MinLiveEpoch: minLiveEpoch(st)}
	for _, e := range epochs {
		resp.Epochs = append(resp.Epochs, epochInfo(e))
	}
	return resp, nil
}
