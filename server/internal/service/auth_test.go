package service

import (
	"bytes"
	"context"
	"strings"
	"testing"
	"time"

	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/metadata"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/apierr"
	"buffer/server/internal/auth"
	"buffer/server/pkg/e2e"
)

const (
	rInvalidCreds = bufferv1.ErrorReason_ERROR_REASON_INVALID_CREDENTIALS
	rMalformed    = bufferv1.ErrorReason_ERROR_REASON_MALFORMED_REQUEST
)

func TestGetNamespaceParams(t *testing.T) {
	e := newEnv(t, "")
	resp, err := e.auth.GetNamespaceParams(ctxT(t), &bufferv1.GetNamespaceParamsRequest{Namespace: "family"})
	if err != nil {
		t.Fatal(err)
	}
	h, _ := e2e.ParsePasswordHash(hashFor(familyPW))
	if !bytes.Equal(resp.Salt, h.Salt) || resp.Argon2.MemoryKib != 64 || resp.Argon2.Iterations != 1 || resp.Argon2.Parallelism != 1 ||
		resp.ProtocolVersion != 1 || resp.ServerVersion == "" {
		t.Fatalf("params %v", resp)
	}
	fake, err := e.auth.GetNamespaceParams(ctxT(t), &bufferv1.GetNamespaceParamsRequest{Namespace: "ghost"})
	if err != nil {
		t.Fatal(err)
	}
	// unknown namespaces get the parameters of configured ones, not the default
	if !bytes.Equal(fake.Salt, auth.FakeSalt(bytes.Repeat([]byte{42}, 32), "ghost")) || fake.Argon2.MemoryKib != 64 ||
		fake.Argon2.Iterations != 1 || fake.Argon2.Parallelism != 1 || fake.ProtocolVersion != 1 {
		t.Fatalf("fake %v", fake)
	}
	e2 := newEnv(t, `{"namespaces":[]}`)
	fake, err = e2.auth.GetNamespaceParams(ctxT(t), &bufferv1.GetNamespaceParamsRequest{Namespace: "ghost"})
	if err != nil || fake.Argon2.MemoryKib != e2e.DefaultArgon2.MemoryKiB || fake.Argon2.Iterations != e2e.DefaultArgon2.Iterations {
		t.Fatalf("fake without namespaces %v %v", fake, err)
	}
	_, err = e.auth.GetNamespaceParams(ctxT(t), &bufferv1.GetNamespaceParamsRequest{Namespace: "Bad Name"})
	expectErr(t, err, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_NAMESPACE_NAME)
}

func TestGetNamespaceParamsRateLimit(t *testing.T) {
	e := newEnv(t, "")
	var err error
	for i := 0; i < ParamsPerMinutePerIP+1 && err == nil; i++ {
		_, err = e.auth.GetNamespaceParams(ctxT(t), &bufferv1.GetNamespaceParamsRequest{Namespace: "family"})
	}
	expectErr(t, err, codes.ResourceExhausted, bufferv1.ErrorReason_ERROR_REASON_RATE_LIMITED)
	if apierr.MetadataOf(err)["retry_after_seconds"] == "" {
		t.Fatal("retry_after_seconds missing")
	}
}

func TestLoginFirstDevice(t *testing.T) {
	e := newEnv(t, "")
	m := e.member("family", familyPW, "MacBook")
	resp := m.login()
	if resp.DeviceId != m.id || resp.CurrentEpoch != 0 || resp.RotationRequired || resp.ProtocolVersion != 1 || resp.ServerTime == nil {
		t.Fatalf("login %v", resp)
	}
	if len(resp.Devices) != 1 || resp.Devices[0].DisplayName != "MacBook" || !bytes.Equal(resp.Devices[0].PublicKey, m.pub()) ||
		resp.Devices[0].NeedsRelogin || resp.Devices[0].Platform != bufferv1.Platform_PLATFORM_LINUX || resp.Devices[0].ClientVersion != "1.0.0" {
		t.Fatalf("devices %v", resp.Devices)
	}
	l := resp.Limits
	if l.MaxClipBytes != 20<<20 || l.MaxTextBytes != 1<<20 || l.HistorySize != 20 || l.ClipTtlSeconds != 168*3600 ||
		l.MaxDevices != 50 || l.MaxChunkSize != 1<<20 || l.HeartbeatIntervalSeconds != 20 || l.AccessTokenTtlSeconds != 900 ||
		l.RefreshTokenTtlSeconds != 30*86400 {
		t.Fatalf("limits %v", l)
	}
	tp := resp.Tokens
	if tp.AccessToken == "" || len(tp.RefreshToken) != 43 || tp.AccessExpiresAt.AsTime().Sub(time.Now()) < 14*time.Minute ||
		tp.RefreshExpiresAt.AsTime().Sub(time.Now()) < 29*24*time.Hour {
		t.Fatalf("tokens %v", tp)
	}
	// The token works.
	if _, err := e.keys.ListDevices(m.ctx(), &bufferv1.ListDevicesRequest{}); err != nil {
		t.Fatal(err)
	}
	if strings.Contains(e.logs.String(), tp.AccessToken) || strings.Contains(e.logs.String(), tp.RefreshToken) {
		t.Fatal("tokens logged")
	}
}

func TestLoginEvents(t *testing.T) {
	e := newEnv(t, "")
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	sa := a.subscribe(&bufferv1.SubscribeRequest{})
	sa.next(t) // welcome
	b := e.member("family", familyPW, "B")
	resp := b.login()
	if resp.CurrentEpoch != 1 || len(resp.Devices) != 2 {
		t.Fatalf("login %v", resp)
	}
	ev := sa.next(t)
	if ev.GetDeviceJoined().GetDevice().GetDeviceId() != b.id || ev.Seq == 0 {
		t.Fatalf("expected DeviceJoined, got %v", ev)
	}
	ev = sa.next(t)
	kr := ev.GetKeyRequested()
	if kr.GetDevice().GetDeviceId() != b.id || kr.Epoch != 1 {
		t.Fatalf("expected KeyRequested, got %v", ev)
	}
	// Re-login with a new name: DeviceUpdated, old family revoked.
	sb := b.subscribe(&bufferv1.SubscribeRequest{})
	sb.next(t)
	oldTokens := b.tokens
	b.name = "B renamed"
	b.login()
	ev = sa.waitFor(t, "DeviceUpdated", func(ev *bufferv1.Event) bool { return ev.GetDeviceUpdated() != nil })
	if ev.GetDeviceUpdated().Device.DisplayName != "B renamed" {
		t.Fatal(ev)
	}
	evs := sb.closedWith(t, codes.Unauthenticated, bufferv1.ErrorReason_ERROR_REASON_SESSION_REVOKED)
	found := false
	for _, ev := range evs {
		if ev.GetSessionInvalidated().GetReason() == bufferv1.SessionInvalidatedReason_SESSION_INVALIDATED_REASON_SUPERSEDED {
			found = true
		}
	}
	if !found {
		t.Fatalf("no SessionInvalidated(SUPERSEDED) in %v", evs)
	}
	oldCtx := metadata.AppendToOutgoingContext(ctxT(t), "authorization", "Bearer "+oldTokens.AccessToken)
	_, err := e.keys.ListDevices(oldCtx, &bufferv1.ListDevicesRequest{})
	expectErr(t, err, codes.Unauthenticated, bufferv1.ErrorReason_ERROR_REASON_SESSION_REVOKED)
	_, err = e.auth.Refresh(ctxT(t), &bufferv1.RefreshRequest{RefreshToken: oldTokens.RefreshToken})
	expectErr(t, err, codes.Unauthenticated, bufferv1.ErrorReason_ERROR_REASON_REFRESH_TOKEN_INVALID)
}

func TestLoginValidation(t *testing.T) {
	e := newEnv(t, "")
	m := e.member("family", familyPW, "A")
	cases := []struct {
		name   string
		mutate func(r *bufferv1.LoginRequest)
		code   codes.Code
		reason bufferv1.ErrorReason
		field  string
	}{
		{"protocol", func(r *bufferv1.LoginRequest) { r.ProtocolVersion = 2 }, codes.FailedPrecondition, bufferv1.ErrorReason_ERROR_REASON_UNSUPPORTED_PROTOCOL_VERSION, ""},
		{"ns", func(r *bufferv1.LoginRequest) { r.Namespace = "UPPER" }, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_NAMESPACE_NAME, ""},
		{"secret", func(r *bufferv1.LoginRequest) { r.AuthSecret = r.AuthSecret[:31] }, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_KEY_MATERIAL, "auth_secret"},
		{"id", func(r *bufferv1.LoginRequest) { r.DeviceId = "not-a-uuid" }, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_ID, "device_id"},
		{"name", func(r *bufferv1.LoginRequest) { r.DisplayName = "  " }, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_DISPLAY_NAME, ""},
		{"pub", func(r *bufferv1.LoginRequest) { r.PublicKey = []byte{1} }, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_KEY_MATERIAL, "public_key"},
		{"proof", func(r *bufferv1.LoginRequest) { r.DeviceProof = nil }, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_KEY_MATERIAL, "device_proof"},
		{"wrong secret", func(r *bufferv1.LoginRequest) { r.AuthSecret = bytes.Repeat([]byte{1}, 32) }, codes.Unauthenticated, rInvalidCreds, ""},
		{"unknown ns", func(r *bufferv1.LoginRequest) { r.Namespace = "ghost" }, codes.Unauthenticated, rInvalidCreds, ""},
	}
	for _, c := range cases {
		r := m.loginReq()
		c.mutate(r)
		_, err := e.auth.Login(ctxT(t), r)
		expectErr(t, err, c.code, c.reason)
		if c.field != "" && apierr.MetadataOf(err)["field"] != c.field {
			t.Errorf("%s: field %v", c.name, apierr.MetadataOf(err))
		}
		if c.reason == bufferv1.ErrorReason_ERROR_REASON_UNSUPPORTED_PROTOCOL_VERSION && apierr.MetadataOf(err)["server_protocol_version"] != "1" {
			t.Errorf("server_protocol_version missing")
		}
		e.srv.login.Success(PeerIP(context.Background()), "family") // keep backoff out of the way
		e.srv.login.Success("bufconn", "family")
		e.srv.login.Success("bufconn", "ghost")
	}
}

func TestLoginUniformFailure(t *testing.T) {
	e := newEnv(t, "")
	m := e.member("family", familyPW, "A")
	r := m.loginReq()
	r.AuthSecret = bytes.Repeat([]byte{1}, 32)
	_, err1 := e.auth.Login(ctxT(t), r)
	e.srv.login.Success("bufconn", "family")
	r.Namespace = "ghost"
	_, err2 := e.auth.Login(ctxT(t), r)
	if err1.Error() != err2.Error() {
		t.Fatalf("errors differ: %v vs %v", err1, err2)
	}
}

func TestLoginConflictAndRevoked(t *testing.T) {
	e := newEnv(t, "")
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	b := e.member("family", familyPW, "B")
	b.login()
	// Same id, other key.
	c := e.member("family", familyPW, "C")
	c.id = b.id
	_, err := c.loginErr()
	expectErr(t, err, codes.AlreadyExists, bufferv1.ErrorReason_ERROR_REASON_DEVICE_ID_CONFLICT)
	if _, err := e.keys.RevokeDevice(a.ctx(), &bufferv1.RevokeDeviceRequest{DeviceId: b.id}); err != nil {
		t.Fatal(err)
	}
	_, err = b.loginErr()
	expectErr(t, err, codes.PermissionDenied, bufferv1.ErrorReason_ERROR_REASON_DEVICE_REVOKED)
}

func TestLoginTooManyDevices(t *testing.T) {
	e := newEnv(t, configJSON(`"limits":{"max_devices_per_namespace":2,"login_attempts_per_minute":100}`, "family", familyPW))
	a := e.member("family", familyPW, "A")
	a.login()
	b := e.member("family", familyPW, "B")
	b.login()
	c := e.member("family", familyPW, "C")
	_, err := c.loginErr()
	expectErr(t, err, codes.ResourceExhausted, bufferv1.ErrorReason_ERROR_REASON_TOO_MANY_DEVICES)
	if apierr.MetadataOf(err)["max_devices"] != "2" {
		t.Fatal("max_devices metadata")
	}
	// Re-login of an existing device is still fine; a revoked slot frees space.
	b.login()
	e.keys.RevokeDevice(a.ctx(), &bufferv1.RevokeDeviceRequest{DeviceId: b.id})
	c.login()
}

func TestLoginRateLimit(t *testing.T) {
	e := newEnv(t, configJSON(`"limits":{"login_attempts_per_minute":2}`, "family", familyPW))
	m := e.member("family", familyPW, "A")
	m.login()
	m.login()
	_, err := m.loginErr()
	expectErr(t, err, codes.ResourceExhausted, bufferv1.ErrorReason_ERROR_REASON_RATE_LIMITED)
}

func TestLoginFailureBackoff(t *testing.T) {
	e := newEnv(t, "")
	m := e.member("family", familyPW, "A")
	r := m.loginReq()
	r.AuthSecret = bytes.Repeat([]byte{1}, 32)
	_, err := e.auth.Login(ctxT(t), r)
	expectErr(t, err, codes.Unauthenticated, rInvalidCreds)
	// Immediately after a failure the correct password is delayed too.
	_, err = m.loginErr()
	expectErr(t, err, codes.ResourceExhausted, bufferv1.ErrorReason_ERROR_REASON_RATE_LIMITED)
	if apierr.MetadataOf(err)["retry_after_seconds"] != "1" {
		t.Fatalf("retry %v", apierr.MetadataOf(err))
	}
}

func TestRefresh(t *testing.T) {
	e := newEnv(t, "")
	m := e.member("family", familyPW, "A")
	m.login()
	first := m.tokens
	resp, err := e.auth.Refresh(ctxT(t), &bufferv1.RefreshRequest{RefreshToken: first.RefreshToken})
	if err != nil {
		t.Fatal(err)
	}
	if resp.Tokens.RefreshToken == first.RefreshToken || resp.Tokens.AccessToken == "" || resp.Tokens.RefreshExpiresAt == nil {
		t.Fatalf("refresh %v", resp)
	}
	m.tokens = resp.Tokens
	if _, err := e.keys.ListDevices(m.ctx(), &bufferv1.ListDevicesRequest{}); err != nil {
		t.Fatal(err)
	}
	s := m.subscribe(&bufferv1.SubscribeRequest{})
	s.next(t)
	// Reuse of the first token: family revoked, stream told and closed.
	_, err = e.auth.Refresh(ctxT(t), &bufferv1.RefreshRequest{RefreshToken: first.RefreshToken})
	expectErr(t, err, codes.Unauthenticated, bufferv1.ErrorReason_ERROR_REASON_REFRESH_TOKEN_REUSED)
	evs := s.closedWith(t, codes.Unauthenticated, bufferv1.ErrorReason_ERROR_REASON_REFRESH_TOKEN_REUSED)
	if len(evs) == 0 || evs[len(evs)-1].GetSessionInvalidated().GetReason() != bufferv1.SessionInvalidatedReason_SESSION_INVALIDATED_REASON_REFRESH_TOKEN_REUSED {
		t.Fatalf("events %v", evs)
	}
	_, err = e.auth.Refresh(ctxT(t), &bufferv1.RefreshRequest{RefreshToken: resp.Tokens.RefreshToken})
	expectErr(t, err, codes.Unauthenticated, bufferv1.ErrorReason_ERROR_REASON_REFRESH_TOKEN_INVALID)
	_, err = e.keys.ListDevices(m.ctx(), &bufferv1.ListDevicesRequest{})
	expectErr(t, err, codes.Unauthenticated, bufferv1.ErrorReason_ERROR_REASON_SESSION_REVOKED)
	for _, tok := range []string{"", "unknown"} {
		_, err = e.auth.Refresh(ctxT(t), &bufferv1.RefreshRequest{RefreshToken: tok})
		expectErr(t, err, codes.Unauthenticated, bufferv1.ErrorReason_ERROR_REASON_REFRESH_TOKEN_INVALID)
	}
}

func TestRefreshAfterConfigChanges(t *testing.T) {
	e := newEnv(t, "")
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	b := e.member("family", familyPW, "B")
	b.login()
	w := e.member("work", workPW, "W")
	w.login()
	e.keys.RevokeDevice(a.ctx(), &bufferv1.RevokeDeviceRequest{DeviceId: b.id})
	_, err := e.auth.Refresh(ctxT(t), &bufferv1.RefreshRequest{RefreshToken: b.tokens.RefreshToken})
	expectErr(t, err, codes.Unauthenticated, bufferv1.ErrorReason_ERROR_REASON_REFRESH_TOKEN_INVALID)

	e.srv.ApplyConfig(ctxT(t), mustConfig(t, configJSON(`"limits":{"login_attempts_per_minute":1000}`, "family", "new-family-password")))
	_, err = e.auth.Refresh(ctxT(t), &bufferv1.RefreshRequest{RefreshToken: a.tokens.RefreshToken})
	expectErr(t, err, codes.Unauthenticated, bufferv1.ErrorReason_ERROR_REASON_PASSWORD_CHANGED)
	_, err = e.auth.Refresh(ctxT(t), &bufferv1.RefreshRequest{RefreshToken: w.tokens.RefreshToken})
	expectErr(t, err, codes.Unauthenticated, bufferv1.ErrorReason_ERROR_REASON_NAMESPACE_REMOVED)
}

func TestLogout(t *testing.T) {
	e := newEnv(t, "")
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	sa := a.subscribe(&bufferv1.SubscribeRequest{})
	sa.next(t)
	if _, err := e.auth.Logout(a.ctx(), &bufferv1.LogoutRequest{}); err != nil {
		t.Fatal(err)
	}
	sa.closedWith(t, codes.Unauthenticated, bufferv1.ErrorReason_ERROR_REASON_SESSION_REVOKED)
	_, err := e.keys.ListDevices(a.ctx(), &bufferv1.ListDevicesRequest{})
	expectErr(t, err, codes.Unauthenticated, bufferv1.ErrorReason_ERROR_REASON_SESSION_REVOKED)
	_, err = e.auth.Refresh(ctxT(t), &bufferv1.RefreshRequest{RefreshToken: a.tokens.RefreshToken})
	expectErr(t, err, codes.Unauthenticated, bufferv1.ErrorReason_ERROR_REASON_REFRESH_TOKEN_INVALID)
	// Can log in again with the password.
	a.login()

	b := e.member("family", familyPW, "B")
	b.login()
	sa = a.subscribe(&bufferv1.SubscribeRequest{})
	sa.next(t)
	if _, err := e.auth.Logout(b.ctx(), &bufferv1.LogoutRequest{RevokeDevice: true}); err != nil {
		t.Fatal(err)
	}
	ev := sa.waitFor(t, "DeviceRevoked", func(ev *bufferv1.Event) bool { return ev.GetDeviceRevoked() != nil })
	dr := ev.GetDeviceRevoked()
	if dr.DeviceId != b.id || dr.RevokedByDeviceId != b.id || !dr.RotationRequired {
		t.Fatal(dr)
	}
	ld, _ := e.keys.ListDevices(a.ctx(), &bufferv1.ListDevicesRequest{})
	if !ld.RotationRequired || len(ld.Devices) != 1 {
		t.Fatalf("list %v", ld)
	}
	_, err = b.loginErr()
	expectErr(t, err, codes.PermissionDenied, bufferv1.ErrorReason_ERROR_REASON_DEVICE_REVOKED)
}

func TestInterceptor(t *testing.T) {
	e := newEnv(t, "")
	m := e.member("family", familyPW, "A")
	m.login()
	call := func(authz string) error {
		ctx := ctxT(t)
		if authz != "" {
			ctx = metadata.AppendToOutgoingContext(ctx, "authorization", authz)
		}
		_, err := e.keys.ListDevices(ctx, &bufferv1.ListDevicesRequest{})
		return err
	}
	expectErr(t, call(""), codes.Unauthenticated, bufferv1.ErrorReason_ERROR_REASON_TOKEN_MISSING)
	expectErr(t, call("Basic abc"), codes.Unauthenticated, bufferv1.ErrorReason_ERROR_REASON_TOKEN_MISSING)
	expectErr(t, call("Bearer garbage"), codes.Unauthenticated, bufferv1.ErrorReason_ERROR_REASON_TOKEN_INVALID)
	fam := e.familyOf(m)
	pwv := e.srv.Config().Namespace("family").Pwv
	tok, _, _ := e.signer.Issue("family", m.id, pwv, fam, -time.Second)
	expectErr(t, call("Bearer "+tok), codes.Unauthenticated, bufferv1.ErrorReason_ERROR_REASON_TOKEN_EXPIRED)
	tok, _, _ = e.signer.Issue("family", newUUIDv7(), pwv, fam, time.Minute)
	expectErr(t, call("Bearer "+tok), codes.Unauthenticated, bufferv1.ErrorReason_ERROR_REASON_TOKEN_INVALID)
	tok, _, _ = e.signer.Issue("family", m.id, "0000000000000000", fam, time.Minute)
	expectErr(t, call("Bearer "+tok), codes.Unauthenticated, bufferv1.ErrorReason_ERROR_REASON_PASSWORD_CHANGED)
	tok, _, _ = e.signer.Issue("gone", m.id, pwv, fam, time.Minute)
	expectErr(t, call("Bearer "+tok), codes.Unauthenticated, bufferv1.ErrorReason_ERROR_REASON_NAMESPACE_REMOVED)
	tok, _, _ = e.signer.Issue("family", m.id, pwv, "nofamily", time.Minute)
	expectErr(t, call("Bearer "+tok), codes.Unauthenticated, bufferv1.ErrorReason_ERROR_REASON_SESSION_REVOKED)
	// Streams are checked too.
	st, err := e.events.Subscribe(ctxT(t), &bufferv1.SubscribeRequest{})
	if err == nil {
		_, err = st.Recv()
	}
	expectErr(t, err, codes.Unauthenticated, bufferv1.ErrorReason_ERROR_REASON_TOKEN_MISSING)
	// Logout needs a token.
	_, err = e.auth.Logout(ctxT(t), &bufferv1.LogoutRequest{})
	expectErr(t, err, codes.Unauthenticated, bufferv1.ErrorReason_ERROR_REASON_TOKEN_MISSING)
}

// familyOf returns the refresh family of m's current access token.
func (e *env) familyOf(m *member) string {
	c, err := e.signer.Verify(m.tokens.AccessToken)
	if err != nil {
		e.t.Fatal(err)
	}
	return c.FamilyID
}
