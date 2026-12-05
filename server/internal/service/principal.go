package service

import (
	"context"
	"errors"
	"net"
	"strings"
	"time"

	"google.golang.org/grpc"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/metadata"
	"google.golang.org/grpc/peer"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/apierr"
	"buffer/server/internal/store"
	"buffer/server/internal/token"
)

// Principal is the authenticated caller (namespace and device come only
// from the token).
type Principal struct {
	Namespace          string
	DeviceID           string
	FamilyID           string
	Pwv                string
	ExpiresAt          time.Time
	UserID             string
	ManageOtherDevices bool
}

type principalKey struct{}

// WithPrincipal stores p in ctx.
func WithPrincipal(ctx context.Context, p Principal) context.Context {
	return context.WithValue(ctx, principalKey{}, p)
}

// PrincipalFrom returns the principal set by the auth interceptor.
func PrincipalFrom(ctx context.Context) (Principal, bool) {
	p, ok := ctx.Value(principalKey{}).(Principal)
	return p, ok
}

func mustPrincipal(ctx context.Context) (Principal, error) {
	p, ok := PrincipalFrom(ctx)
	if !ok {
		return Principal{}, apierr.Unauthenticated(bufferv1.ErrorReason_ERROR_REASON_TOKEN_MISSING)
	}
	return p, nil
}

// PublicMethods do not require an access token.
var PublicMethods = map[string]bool{
	bufferv1.AuthService_GetNamespaceParams_FullMethodName: true,
	bufferv1.AuthService_Login_FullMethodName:              true,
	bufferv1.AuthService_Refresh_FullMethodName:            true,
}

func isPublic(method string) bool {
	return PublicMethods[method] || strings.HasPrefix(method, "/grpc.health.v1.Health/")
}

func bearer(ctx context.Context) string {
	md, _ := metadata.FromIncomingContext(ctx)
	for _, v := range md.Get("authorization") {
		if len(v) > 7 && strings.EqualFold(v[:7], "bearer ") {
			return strings.TrimSpace(v[7:])
		}
	}
	return ""
}

// Authenticate validates the bearer token of ctx (CONTRACT.md §2):
// signature/exp/iss, namespace still configured, pwv, device exists and is
// not revoked, family not revoked.
func (s *Server) Authenticate(ctx context.Context) (Principal, error) {
	if s.opts.Pass != nil {
		return s.authenticatePass(ctx, passNamespace(ctx))
	}
	raw := bearer(ctx)
	if raw == "" {
		return Principal{}, apierr.Unauthenticated(bufferv1.ErrorReason_ERROR_REASON_TOKEN_MISSING)
	}
	c, err := s.opts.Signer.Verify(raw)
	switch {
	case errors.Is(err, token.ErrExpired):
		return Principal{}, apierr.Unauthenticated(bufferv1.ErrorReason_ERROR_REASON_TOKEN_EXPIRED)
	case err != nil:
		return Principal{}, apierr.Unauthenticated(bufferv1.ErrorReason_ERROR_REASON_TOKEN_INVALID)
	}
	if err := s.checkSession(ctx, c.Namespace, c.DeviceID, c.FamilyID, c.Pwv); err != nil {
		return Principal{}, err
	}
	s.touch(c.Namespace, c.DeviceID)
	return Principal{Namespace: c.Namespace, DeviceID: c.DeviceID, FamilyID: c.FamilyID, Pwv: c.Pwv, ExpiresAt: c.ExpiresAt}, nil
}

// checkSession verifies that a session is still valid: namespace still
// configured with the same pwv, device exists and is not revoked, family not
// revoked. Streams re-check it where a revocation may have raced them.
func (s *Server) checkSession(ctx context.Context, ns, deviceID, familyID, pwv string) error {
	nsCfg := s.Config().Namespace(ns)
	if nsCfg == nil {
		return apierr.Unauthenticated(bufferv1.ErrorReason_ERROR_REASON_NAMESPACE_REMOVED)
	}
	if pwv != nsCfg.Pwv {
		return apierr.Unauthenticated(bufferv1.ErrorReason_ERROR_REASON_PASSWORD_CHANGED)
	}
	d, err := s.opts.Store.GetDevice(ns, deviceID)
	if errors.Is(err, store.ErrNotFound) {
		return apierr.Unauthenticated(bufferv1.ErrorReason_ERROR_REASON_TOKEN_INVALID)
	} else if err != nil {
		return s.internal(ctx, "auth device", err)
	}
	if d.Revoked {
		return errDeviceRevoked()
	}
	f, err := s.opts.Store.GetFamily(familyID)
	if errors.Is(err, store.ErrNotFound) || (err == nil && (f.Revoked || f.DeviceID != deviceID)) {
		return apierr.Unauthenticated(bufferv1.ErrorReason_ERROR_REASON_SESSION_REVOKED)
	} else if err != nil {
		return s.internal(ctx, "auth family", err)
	}
	return nil
}

// recheck is checkSession for an authenticated principal.
func (s *Server) recheck(ctx context.Context, p Principal) error {
	if s.opts.Pass != nil {
		_, _, err := s.passPrincipal(ctx, p.Namespace)
		return err
	}
	return s.checkSession(ctx, p.Namespace, p.DeviceID, p.FamilyID, p.Pwv)
}

func (s *Server) recheckLocked(ctx context.Context, p Principal) error {
	if s.opts.Pass == nil {
		return s.recheck(ctx, p)
	}
	_, access, err := s.passPrincipal(ctx, p.Namespace)
	if err != nil {
		return err
	}
	return s.prunePassDevicesLocked(ctx, p.Namespace, access)
}

func errDeviceRevoked() error {
	return apierr.New(codes.PermissionDenied, bufferv1.ErrorReason_ERROR_REASON_DEVICE_REVOKED, "device revoked")
}

// touch updates LastSeenAt at most once per minute per device.
func (s *Server) touch(ns, deviceID string) {
	now := s.now()
	key := ns + "\x00" + deviceID
	s.mu.Lock()
	if now.Sub(s.lastSeen[key]) < lastSeenWriteGranularity {
		s.mu.Unlock()
		return
	}
	s.lastSeen[key] = now
	s.mu.Unlock()
	s.setLastSeen(ns, deviceID, now)
}

func (s *Server) setLastSeen(ns, deviceID string, at time.Time) {
	defer s.lock(ns)()
	d, err := s.opts.Store.GetDevice(ns, deviceID)
	if err != nil {
		return
	}
	d.LastSeenAt = at
	if err := s.opts.Store.PutDevice(d); err != nil {
		s.opts.Log.Warn("updating last_seen_at failed", "error", err.Error())
	}
}

// UnaryAuth is the unary auth interceptor.
func (s *Server) UnaryAuth(ctx context.Context, req any, info *grpc.UnaryServerInfo, handler grpc.UnaryHandler) (any, error) {
	if isPublic(info.FullMethod) {
		return handler(ctx, req)
	}
	p, err := s.Authenticate(ctx)
	if err != nil {
		return nil, err
	}
	return handler(WithPrincipal(ctx, p), req)
}

type authStream struct {
	grpc.ServerStream
	ctx context.Context
}

func (a *authStream) Context() context.Context { return a.ctx }

// StreamAuth is the stream auth interceptor.
func (s *Server) StreamAuth(srv any, ss grpc.ServerStream, info *grpc.StreamServerInfo, handler grpc.StreamHandler) error {
	if isPublic(info.FullMethod) {
		return handler(srv, ss)
	}
	p, err := s.Authenticate(ss.Context())
	if err != nil {
		return err
	}
	return handler(srv, &authStream{ServerStream: ss, ctx: WithPrincipal(ss.Context(), p)})
}

// PeerIP returns the caller's IP (or the raw address) for rate limiting.
func PeerIP(ctx context.Context) string {
	p, ok := peer.FromContext(ctx)
	if !ok || p.Addr == nil {
		return "unknown"
	}
	a := p.Addr.String()
	if host, _, err := net.SplitHostPort(a); err == nil {
		return host
	}
	return a
}
