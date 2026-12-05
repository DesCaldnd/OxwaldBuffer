package service

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"errors"
	"strings"
	"time"

	"github.com/google/uuid"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/metadata"
	"google.golang.org/grpc/status"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/apierr"
	"buffer/server/internal/hub"
	"buffer/server/internal/store"
	"buffer/server/internal/validate"
	"buffer/server/pkg/e2e"
)

const namespaceHeader = "x-buffer-namespace"

type PassDevice struct {
	UserID, ID  string
	ExchangeKey []byte
	SigningKey  []byte
}

type PassAccess struct {
	UserID, DeviceID, SessionID string
	ExpiresAt                   time.Time
	DirectoryAt                 time.Time
	ManageOtherDevices          bool
	Devices                     []PassDevice
}

// PassAuthorizer verifies a Pass access token and resolves current space membership.
type PassAuthorizer interface {
	Authorize(ctx context.Context, token, namespace string) (PassAccess, error)
}

func ecosystemNamespace(ns string) bool {
	kind, id, ok := strings.Cut(ns, "-")
	return ok && passID(id) && (kind == "personal" || kind == "family" || kind == "team")
}

func passID(value string) bool {
	id, err := uuid.Parse(value)
	return err == nil && id != uuid.Nil && value == id.String()
}

func (s *Server) validDeviceID(id string) bool {
	if s.opts.Pass != nil {
		return passID(id)
	}
	return validate.UUIDv7(id)
}

func (s *Server) configuredNamespace(ns string) bool {
	if s.opts.Pass != nil {
		return ecosystemNamespace(ns)
	}
	return s.Config().Namespace(ns) != nil
}

func (a *AuthService) loginPass(ctx context.Context, req *bufferv1.LoginRequest) (*bufferv1.LoginResponse, error) {
	s := a.s
	if req.GetProtocolVersion() != ProtocolVersion || !ecosystemNamespace(req.GetNamespace()) || len(req.GetAuthSecret()) != 0 {
		return nil, status.Error(codes.InvalidArgument, "invalid OxwaldPass namespace login request")
	}
	name, goodName := validate.DisplayName(req.GetDisplayName())
	if !goodName || len(req.GetPublicKey()) != e2e.PublicKeySize || len(req.GetSigningPublicKey()) != ed25519.PublicKeySize {
		return nil, status.Error(codes.InvalidArgument, "display name and device keys are required")
	}
	access, err := s.opts.Pass.Authorize(ctx, bearer(ctx), req.Namespace)
	if err != nil {
		return nil, err
	}
	if access.DeviceID != req.DeviceId {
		return nil, status.Error(codes.PermissionDenied, "session belongs to a different device")
	}
	entry, active := findPassDevice(access.Devices, access.DeviceID)
	if !active || entry.UserID != access.UserID || !bytes.Equal(entry.ExchangeKey, req.PublicKey) || !bytes.Equal(entry.SigningKey, req.SigningPublicKey) {
		return nil, status.Error(codes.PermissionDenied, "device keys are not registered with OxwaldPass")
	}
	defer s.lock(req.Namespace)()
	if err := s.prunePassDevicesLocked(ctx, req.Namespace, access); err != nil {
		return nil, err
	}
	dev, err := s.opts.Store.GetDevice(req.Namespace, req.DeviceId)
	isNew := errors.Is(err, store.ErrNotFound)
	if err != nil && !isNew {
		return nil, s.internal(ctx, "load OxwaldPass device", err)
	}
	now := s.now()
	restored := !isNew && dev.Revoked && dev.DirectoryRevoked && samePassDevice(dev, entry) &&
		(access.DirectoryAt.IsZero() || access.DirectoryAt.After(dev.RevokedAt))
	if isNew || restored {
		if err := s.checkDeviceLimit(req.Namespace, s.Config().EffectiveLimits(req.Namespace).MaxDevicesPerNamespace); err != nil {
			return nil, err
		}
		dev = store.Device{Namespace: req.Namespace, ID: entry.ID, UserID: entry.UserID, RegisteredAt: now,
			PublicKey: entry.ExchangeKey, SigningPublicKey: entry.SigningKey}
	} else if dev.Revoked || !samePassDevice(dev, entry) {
		return nil, errDeviceRevoked()
	}
	changed := dev.DisplayName != name || dev.Platform != int32(req.GetPlatform())
	dev.DisplayName, dev.Platform, dev.ClientVersion, dev.LastSeenAt = name, int32(req.GetPlatform()), req.GetClientVersion(), now
	if err := s.opts.Store.PutDevice(dev); err != nil {
		return nil, s.internal(ctx, "store OxwaldPass device", err)
	}
	st, err := s.opts.Store.GetNamespace(req.Namespace)
	if err != nil {
		return nil, s.internal(ctx, "reload OxwaldPass namespace", err)
	}
	if isNew || restored {
		ev := event(now)
		ev.Payload = &bufferv1.Event_DeviceJoined{DeviceJoined: &bufferv1.DeviceJoined{Device: s.deviceInfo(dev, "")}}
		s.publish(dev.Namespace, ev, hub.Target{})
	} else if changed {
		s.publishDeviceUpdated(dev, "")
	}
	s.requestKeyIfMissing(dev, st.CurrentEpoch, "")
	devices, err := s.opts.Store.ListDevices(dev.Namespace)
	if err != nil {
		return nil, s.internal(ctx, "list OxwaldPass devices", err)
	}
	cfg := s.Config()
	return &bufferv1.LoginResponse{DeviceId: dev.ID, CurrentEpoch: st.CurrentEpoch,
		Devices: s.deviceInfos(devices, "", false), Limits: s.limits(cfg, dev.Namespace),
		RotationRequired: st.RotationRequired, ServerTime: ts(now), ProtocolVersion: ProtocolVersion,
		Options: nsOptions(cfg, dev.Namespace), MinLiveEpoch: minLiveEpoch(st), ContractRevision: ContractRevision,
	}, nil
}

func findPassDevice(devices []PassDevice, id string) (PassDevice, bool) {
	for _, device := range devices {
		if device.ID == id {
			return device, true
		}
	}
	return PassDevice{}, false
}

func samePassDevice(local store.Device, authoritative PassDevice) bool {
	return local.UserID == authoritative.UserID && bytes.Equal(local.PublicKey, authoritative.ExchangeKey) && bytes.Equal(local.SigningPublicKey, authoritative.SigningKey)
}

func (s *Server) passPrincipal(ctx context.Context, ns string) (Principal, PassAccess, error) {
	if !ecosystemNamespace(ns) {
		return Principal{}, PassAccess{}, status.Error(codes.InvalidArgument, "missing or invalid Buffer namespace")
	}
	access, err := s.opts.Pass.Authorize(ctx, bearer(ctx), ns)
	if err != nil {
		return Principal{}, PassAccess{}, err
	}
	entry, active := findPassDevice(access.Devices, access.DeviceID)
	if !active || entry.UserID != access.UserID {
		return Principal{}, PassAccess{}, errDeviceRevoked()
	}
	device, err := s.opts.Store.GetDevice(ns, access.DeviceID)
	if errors.Is(err, store.ErrNotFound) {
		return Principal{}, PassAccess{}, apierr.Unauthenticated(bufferv1.ErrorReason_ERROR_REASON_TOKEN_INVALID)
	}
	if err != nil {
		return Principal{}, PassAccess{}, s.internal(ctx, "read OxwaldPass device", err)
	}
	if device.Revoked || !samePassDevice(device, entry) {
		return Principal{}, PassAccess{}, errDeviceRevoked()
	}
	return Principal{Namespace: ns, DeviceID: device.ID, FamilyID: access.SessionID, UserID: access.UserID,
		ExpiresAt: access.ExpiresAt, ManageOtherDevices: access.ManageOtherDevices}, access, nil
}

func (s *Server) authenticatePass(ctx context.Context, ns string) (Principal, error) {
	principal, access, err := s.passPrincipal(ctx, ns)
	if err != nil {
		return Principal{}, err
	}
	unlock := s.lock(ns)
	err = s.prunePassDevicesLocked(ctx, ns, access)
	unlock()
	if err != nil {
		return Principal{}, err
	}
	s.touch(ns, principal.DeviceID)
	return principal, nil
}

func (s *Server) prunePassDevicesLocked(ctx context.Context, ns string, access PassAccess) error {
	devices, err := s.opts.Store.ListDevices(ns)
	if err != nil {
		return s.internal(ctx, "reconcile OxwaldPass devices", err)
	}
	for _, device := range devices {
		if !access.DirectoryAt.IsZero() && device.RegisteredAt.After(access.DirectoryAt) {
			continue
		}
		entry, found := findPassDevice(access.Devices, device.ID)
		if !device.Revoked && (!found || !samePassDevice(device, entry)) {
			if err := s.revokeDeviceLocked(ctx, ns, device.ID, "", true); err != nil {
				return err
			}
		}
	}
	return nil
}

func passNamespace(ctx context.Context) string {
	values := metadata.ValueFromIncomingContext(ctx, namespaceHeader)
	if len(values) != 1 {
		return ""
	}
	return values[0]
}

func (s *Server) allowDeviceManagement(ctx context.Context, principal Principal, deviceID string) error {
	if s.opts.Pass == nil || principal.ManageOtherDevices || deviceID == principal.DeviceID {
		return nil
	}
	device, err := s.opts.Store.GetDevice(principal.Namespace, deviceID)
	if errors.Is(err, store.ErrNotFound) {
		return errDeviceNotFound()
	}
	if err != nil {
		return s.internal(ctx, "load managed OxwaldPass device", err)
	}
	if device.UserID != principal.UserID {
		return status.Error(codes.PermissionDenied, "device belongs to another account")
	}
	return nil
}
