package service

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"errors"

	"google.golang.org/grpc/codes"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/apierr"
	"buffer/server/internal/auth"
	"buffer/server/internal/hub"
	"buffer/server/internal/store"
	"buffer/server/internal/token"
	"buffer/server/internal/validate"
	"buffer/server/pkg/e2e"
)

// AuthService implements bufferv1.AuthServiceServer.
type AuthService struct {
	bufferv1.UnimplementedAuthServiceServer
	s *Server
}

func errInvalidNamespace() error {
	return apierr.New(codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_NAMESPACE_NAME, "invalid namespace name")
}

func errKeyMaterial(field string) error {
	return apierr.New(codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_KEY_MATERIAL, "invalid key material", "field", field)
}

func errDisplayName() error {
	return apierr.New(codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_DISPLAY_NAME, "invalid display name")
}

// GetNamespaceParams implements AuthService.
func (a *AuthService) GetNamespaceParams(ctx context.Context, req *bufferv1.GetNamespaceParamsRequest) (*bufferv1.GetNamespaceParamsResponse, error) {
	s := a.s
	if ok, wait := s.params.Allow(auth.IPKey(PeerIP(ctx))); !ok {
		return nil, apierr.RateLimited(retrySeconds(wait))
	}
	if !validate.Namespace(req.Namespace) {
		return nil, errInvalidNamespace()
	}
	cfg := s.Config()
	var salt []byte
	var p e2e.Argon2Params
	if ns := cfg.Namespace(req.Namespace); ns != nil {
		salt, p = ns.Hash.Salt, ns.Hash.Params
	} else {
		used := make([]e2e.Argon2Params, len(cfg.Namespaces))
		for i, n := range cfg.Namespaces {
			used[i] = n.Hash.Params
		}
		salt, p = auth.FakeSalt(s.opts.Secret, req.Namespace), auth.FakeParams(s.opts.Secret, req.Namespace, used)
	}
	return &bufferv1.GetNamespaceParamsResponse{
		Salt:             salt,
		Argon2:           &bufferv1.Argon2Params{MemoryKib: p.MemoryKiB, Iterations: p.Iterations, Parallelism: p.Parallelism},
		ProtocolVersion:  ProtocolVersion,
		ServerVersion:    s.opts.Version,
		ContractRevision: ContractRevision,
	}, nil
}

func validateLogin(req *bufferv1.LoginRequest) (string, error) {
	if req.ProtocolVersion != ProtocolVersion {
		return "", apierr.New(codes.FailedPrecondition, bufferv1.ErrorReason_ERROR_REASON_UNSUPPORTED_PROTOCOL_VERSION,
			"unsupported protocol version", "server_protocol_version", itoa(uint32(ProtocolVersion)))
	}
	if !validate.Namespace(req.Namespace) {
		return "", errInvalidNamespace()
	}
	if len(req.AuthSecret) != e2e.KeySize {
		return "", errKeyMaterial("auth_secret")
	}
	if !validate.UUIDv7(req.DeviceId) {
		return "", apierr.InvalidID("device_id")
	}
	name, ok := validate.DisplayName(req.DisplayName)
	if !ok {
		return "", errDisplayName()
	}
	if len(req.PublicKey) != e2e.PublicKeySize {
		return "", errKeyMaterial("public_key")
	}
	if len(req.DeviceProof) != e2e.ProofSize {
		return "", errKeyMaterial("device_proof")
	}
	if len(req.SigningPublicKey) != 0 || len(req.SigningKeyProof) != 0 {
		if err := validateSigningKey(req.SigningPublicKey, req.SigningKeyProof); err != nil {
			return "", err
		}
	}
	return name, nil
}

// validateSigningKey checks an Ed25519 signing key and its proof (contract
// v1.2 §13.3): both 32 bytes. The server cannot verify the proof.
func validateSigningKey(pub, proof []byte) error {
	if len(pub) != ed25519.PublicKeySize {
		return errKeyMaterial("signing_public_key")
	}
	if len(proof) != e2e.ProofSize {
		return errKeyMaterial("signing_key_proof")
	}
	return nil
}

// Login implements AuthService.
func (a *AuthService) Login(ctx context.Context, req *bufferv1.LoginRequest) (*bufferv1.LoginResponse, error) {
	s := a.s
	if s.opts.Pass != nil {
		return a.loginPass(ctx, req)
	}
	name, err := validateLogin(req)
	if err != nil {
		return nil, err
	}
	ip := PeerIP(ctx)
	if wait := s.login.Allow(ip, req.Namespace); wait > 0 {
		return nil, apierr.RateLimited(retrySeconds(wait))
	}
	cfg := s.Config()
	nsCfg := cfg.Namespace(req.Namespace)
	var hash *e2e.PasswordHash
	if nsCfg != nil {
		hash = &nsCfg.Hash
	}
	if !auth.CheckSecret(hash, req.AuthSecret) {
		s.login.Failure(ip, req.Namespace)
		s.opts.Log.InfoContext(ctx, "login failed", "namespace", req.Namespace, "ip", ip)
		return nil, apierr.New(codes.Unauthenticated, bufferv1.ErrorReason_ERROR_REASON_INVALID_CREDENTIALS, "invalid credentials")
	}
	s.login.Success(ip, req.Namespace)

	unlock := s.lock(req.Namespace)
	defer unlock()
	st, err := s.ensureState(nsCfg.Name, nsCfg.Pwv)
	if err != nil {
		return nil, s.internal(ctx, "login state", err)
	}
	now := s.now()
	dev, err := s.opts.Store.GetDevice(req.Namespace, req.DeviceId)
	isNew := errors.Is(err, store.ErrNotFound)
	if err != nil && !isNew {
		return nil, s.internal(ctx, "login device", err)
	}
	changed := false
	if isNew {
		if err := s.checkDeviceLimit(req.Namespace, cfg.EffectiveLimits(req.Namespace).MaxDevicesPerNamespace); err != nil {
			return nil, err
		}
		dev = store.Device{Namespace: req.Namespace, ID: req.DeviceId, PublicKey: req.PublicKey, RegisteredAt: now}
	} else {
		if dev.Revoked {
			return nil, errDeviceRevoked()
		}
		if !bytes.Equal(dev.PublicKey, req.PublicKey) {
			return nil, apierr.New(codes.AlreadyExists, bufferv1.ErrorReason_ERROR_REASON_DEVICE_ID_CONFLICT, "device id exists with another key")
		}
		changed = !bytes.Equal(dev.Proof, req.DeviceProof) || dev.DisplayName != name || dev.ProofPwv != nsCfg.Pwv ||
			dev.Platform != int32(req.Platform) || dev.ClientVersion != req.ClientVersion
	}
	// Empty signing fields keep the stored key; values replace it.
	if len(req.SigningPublicKey) > 0 {
		changed = changed || !bytes.Equal(dev.SigningPublicKey, req.SigningPublicKey) || !bytes.Equal(dev.SigningKeyProof, req.SigningKeyProof)
		dev.SigningPublicKey, dev.SigningKeyProof = req.SigningPublicKey, req.SigningKeyProof
	}
	dev.DisplayName, dev.Platform, dev.Proof, dev.ProofPwv = name, int32(req.Platform), req.DeviceProof, nsCfg.Pwv
	dev.ClientVersion, dev.LastSeenAt = req.ClientVersion, now
	if err := s.opts.Store.PutDevice(dev); err != nil {
		return nil, s.internal(ctx, "login put device", err)
	}
	// A new login supersedes the device's previous sessions.
	if err := s.revokeFamilies(req.Namespace, dev.ID, "", bufferv1.SessionInvalidatedReason_SESSION_INVALIDATED_REASON_SUPERSEDED,
		apierr.Unauthenticated(bufferv1.ErrorReason_ERROR_REASON_SESSION_REVOKED)); err != nil {
		return nil, s.internal(ctx, "login revoke families", err)
	}
	tokens, err := s.issueTokens(nsCfg.Name, dev.ID, nsCfg.Pwv)
	if err != nil {
		return nil, s.internal(ctx, "login tokens", err)
	}
	info := s.deviceInfo(dev, nsCfg.Pwv)
	switch {
	case isNew:
		ev := event(now)
		ev.Payload = &bufferv1.Event_DeviceJoined{DeviceJoined: &bufferv1.DeviceJoined{Device: info}}
		s.publish(dev.Namespace, ev, hub.Target{})
	case changed:
		s.publishDeviceUpdated(dev, nsCfg.Pwv)
	}
	s.requestKeyIfMissing(dev, st.CurrentEpoch, nsCfg.Pwv)
	devices, err := s.opts.Store.ListDevices(dev.Namespace)
	if err != nil {
		return nil, s.internal(ctx, "login list", err)
	}
	s.opts.Log.InfoContext(ctx, "login", "namespace", dev.Namespace, "device", dev.ID, "new", isNew)
	return &bufferv1.LoginResponse{
		Tokens: tokens, DeviceId: dev.ID, CurrentEpoch: st.CurrentEpoch,
		Devices: s.deviceInfos(devices, nsCfg.Pwv, false), Limits: s.limits(cfg, dev.Namespace),
		RotationRequired: st.RotationRequired, ServerTime: ts(now), ProtocolVersion: ProtocolVersion,
		Options: nsOptions(cfg, dev.Namespace), MinLiveEpoch: minLiveEpoch(st), ContractRevision: ContractRevision,
	}, nil
}

func (s *Server) checkDeviceLimit(ns string, max int) error {
	devices, err := s.opts.Store.ListDevices(ns)
	if err != nil {
		return s.internal(context.Background(), "device limit", err)
	}
	n := 0
	for _, d := range devices {
		if !d.Revoked {
			n++
		}
	}
	if n >= max {
		return apierr.New(codes.ResourceExhausted, bufferv1.ErrorReason_ERROR_REASON_TOO_MANY_DEVICES, "too many devices", "max_devices", itoa(max))
	}
	return nil
}

// ensureState returns the namespace state, recording pwv if unset.
// Callers hold the namespace lock.
func (s *Server) ensureState(ns, pwv string) (store.NamespaceState, error) {
	st, err := s.opts.Store.GetNamespace(ns)
	if err != nil {
		return st, err
	}
	if st.Pwv == "" {
		st.Pwv = pwv
		err = s.opts.Store.PutNamespace(st)
	}
	return st, err
}

func (s *Server) issueTokens(ns, deviceID, pwv string) (*bufferv1.TokenPair, error) {
	sess, err := s.refresher.NewFamily(ns, deviceID, pwv, refreshTTL(s.Config()))
	if err != nil {
		return nil, err
	}
	return s.accessFor(sess)
}

func (s *Server) accessFor(sess token.Session) (*bufferv1.TokenPair, error) {
	c := s.Config()
	access, claims, err := s.opts.Signer.Issue(sess.Namespace, sess.DeviceID, sess.Pwv, sess.FamilyID, accessTTL(c))
	if err != nil {
		return nil, err
	}
	return &bufferv1.TokenPair{
		AccessToken: access, AccessExpiresAt: ts(claims.ExpiresAt),
		RefreshToken: sess.Token, RefreshExpiresAt: ts(sess.ExpiresAt),
	}, nil
}

// revokeFamilies revokes the device's families (except `except`), tells
// their streams why and closes them with closeErr.
func (s *Server) revokeFamilies(ns, deviceID, except string, reason bufferv1.SessionInvalidatedReason, closeErr error) error {
	ids, err := s.opts.Store.RevokeDeviceFamilies(ns, deviceID, except)
	if err != nil {
		return err
	}
	for _, f := range ids {
		s.invalidateSession(ns, deviceID, f, reason, closeErr)
	}
	return nil
}

// invalidateSession sends SessionInvalidated to the streams of one family
// (all of the device's streams if family is empty) and closes them.
func (s *Server) invalidateSession(ns, deviceID, family string, reason bufferv1.SessionInvalidatedReason, closeErr error) {
	ev := event(s.now())
	ev.Payload = &bufferv1.Event_SessionInvalidated{SessionInvalidated: &bufferv1.SessionInvalidated{Reason: reason}}
	s.publish(ns, ev, hub.Target{Device: deviceID, Family: family})
	if family == "" {
		s.opts.Hub.CloseDevice(ns, deviceID, closeErr)
	} else {
		s.opts.Hub.CloseFamily(ns, family, closeErr)
	}
}

func (s *Server) publishDeviceUpdated(d store.Device, pwv string) *bufferv1.DeviceInfo {
	info := s.deviceInfo(d, pwv)
	ev := event(s.now())
	ev.Payload = &bufferv1.Event_DeviceUpdated{DeviceUpdated: &bufferv1.DeviceUpdated{Device: info}}
	s.publish(d.Namespace, ev, hub.Target{})
	return info
}

// requestKeyIfMissing broadcasts KeyRequested for d if it lacks the current key.
func (s *Server) requestKeyIfMissing(d store.Device, current uint32, pwv string) {
	if current == 0 || d.KeyEpoch >= current || d.Revoked || d.ProofPwv != pwv {
		return
	}
	s.publishKeyRequested(d, current, pwv)
}

func (s *Server) publishKeyRequested(d store.Device, epoch uint32, pwv string) {
	ev := event(s.now())
	ev.Payload = &bufferv1.Event_KeyRequested{KeyRequested: &bufferv1.KeyRequested{Device: s.deviceInfo(d, pwv), Epoch: epoch}}
	s.publish(d.Namespace, ev, hub.Target{Except: d.ID})
}

// Refresh implements AuthService.
func (a *AuthService) Refresh(ctx context.Context, req *bufferv1.RefreshRequest) (*bufferv1.RefreshResponse, error) {
	s := a.s
	invalid := apierr.Unauthenticated(bufferv1.ErrorReason_ERROR_REASON_REFRESH_TOKEN_INVALID)
	if s.opts.Pass != nil || req.RefreshToken == "" {
		return nil, invalid
	}
	check := func(old store.RefreshToken) error {
		ns := s.Config().Namespace(old.Namespace)
		if ns == nil {
			return apierr.Unauthenticated(bufferv1.ErrorReason_ERROR_REASON_NAMESPACE_REMOVED)
		}
		if ns.Pwv != old.Pwv {
			return apierr.Unauthenticated(bufferv1.ErrorReason_ERROR_REASON_PASSWORD_CHANGED)
		}
		d, err := s.opts.Store.GetDevice(old.Namespace, old.DeviceID)
		if err != nil {
			return invalid
		}
		if d.Revoked {
			return errDeviceRevoked()
		}
		return nil
	}
	sess, _, err := s.refresher.Rotate(req.RefreshToken, refreshTTL(s.Config()), check)
	var reused *token.ReusedError
	switch {
	case errors.As(err, &reused):
		s.opts.Log.WarnContext(ctx, "refresh token reuse detected, family revoked", "namespace", reused.Namespace, "device", reused.DeviceID)
		reason := bufferv1.ErrorReason_ERROR_REASON_REFRESH_TOKEN_REUSED
		s.invalidateSession(reused.Namespace, reused.DeviceID, reused.FamilyID,
			bufferv1.SessionInvalidatedReason_SESSION_INVALIDATED_REASON_REFRESH_TOKEN_REUSED, apierr.Unauthenticated(reason))
		return nil, apierr.Unauthenticated(reason)
	case errors.Is(err, token.ErrRefreshInvalid):
		return nil, invalid
	case apierr.ReasonOf(err) != bufferv1.ErrorReason_ERROR_REASON_UNSPECIFIED:
		return nil, err
	case err != nil:
		return nil, s.internal(ctx, "refresh", err)
	}
	tp, err := s.accessFor(sess)
	if err != nil {
		return nil, s.internal(ctx, "refresh access", err)
	}
	return &bufferv1.RefreshResponse{Tokens: tp}, nil
}

// Logout implements AuthService.
func (a *AuthService) Logout(ctx context.Context, req *bufferv1.LogoutRequest) (*bufferv1.LogoutResponse, error) {
	s := a.s
	p, err := mustPrincipal(ctx)
	if err != nil {
		return nil, err
	}
	if req.RevokeDevice {
		if err := s.revokeDevice(ctx, p.Namespace, p.DeviceID, p.DeviceID); err != nil {
			return nil, err
		}
		return &bufferv1.LogoutResponse{}, nil
	}
	if s.opts.Pass != nil {
		s.opts.Hub.CloseFamily(p.Namespace, p.FamilyID, apierr.Unauthenticated(bufferv1.ErrorReason_ERROR_REASON_SESSION_REVOKED))
		return &bufferv1.LogoutResponse{}, nil
	}
	if err := s.opts.Store.RevokeFamily(p.FamilyID); err != nil && !errors.Is(err, store.ErrNotFound) {
		return nil, s.internal(ctx, "logout", err)
	}
	s.invalidateSession(p.Namespace, p.DeviceID, p.FamilyID, bufferv1.SessionInvalidatedReason_SESSION_INVALIDATED_REASON_LOGGED_OUT,
		apierr.Unauthenticated(bufferv1.ErrorReason_ERROR_REASON_SESSION_REVOKED))
	return &bufferv1.LogoutResponse{}, nil
}

// revokeDevice marks a device revoked, ends its sessions, drops envelopes
// addressed to it, sets rotation_required and broadcasts DeviceRevoked.
func (s *Server) revokeDevice(ctx context.Context, ns, deviceID, by string) error {
	unlock := s.lock(ns)
	defer unlock()
	return s.revokeDeviceLocked(ctx, ns, deviceID, by, false)
}

func (s *Server) revokeDeviceLocked(ctx context.Context, ns, deviceID, by string, directory bool) error {
	d, err := s.opts.Store.GetDevice(ns, deviceID)
	if errors.Is(err, store.ErrNotFound) {
		return apierr.New(codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_DEVICE_NOT_FOUND, "device not found")
	} else if err != nil {
		return s.internal(ctx, "revoke get", err)
	}
	if d.Revoked {
		return nil
	}
	st, err := s.opts.Store.GetNamespace(ns)
	if err != nil {
		return s.internal(ctx, "revoke state", err)
	}
	st.RotationRequired = true
	if err := s.opts.Store.PutNamespace(st); err != nil {
		return s.internal(ctx, "revoke state put", err)
	}
	now := s.now()
	d.Revoked, d.RevokedAt, d.DirectoryRevoked = true, now, directory
	if err := s.opts.Store.PutDevice(d); err != nil {
		return s.internal(ctx, "revoke put", err)
	}
	if _, err := s.opts.Store.RevokeDeviceFamilies(ns, deviceID, ""); err != nil {
		return s.internal(ctx, "revoke families", err)
	}
	if err := s.opts.Store.DeleteEnvelopes(ns, deviceID); err != nil {
		return s.internal(ctx, "revoke envelopes", err)
	}
	s.dropPartials(ctx, ns, deviceID) // CONTRACT.md §13.8
	ev := event(now)
	ev.Payload = &bufferv1.Event_DeviceRevoked{DeviceRevoked: &bufferv1.DeviceRevoked{DeviceId: deviceID, RevokedByDeviceId: by, RotationRequired: true}}
	s.publish(ns, ev, hub.Target{})
	s.opts.Hub.CloseDevice(ns, deviceID, errDeviceRevoked())
	s.opts.Log.InfoContext(ctx, "device revoked", "namespace", ns, "device", deviceID, "by", by)
	return nil
}
