package integration

import (
	"bytes"
	"os"
	"strings"
	"testing"
	"time"

	"google.golang.org/genproto/googleapis/rpc/errdetails"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"
	"google.golang.org/protobuf/proto"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/pkg/testclient"
)

func TestLogin(t *testing.T) {
	s := startServer(t, baseConfig(nsPlain("family", pwFamily), nsHashed(t, "work", pwWork)))
	ctx := testCtx(t, 60*time.Second)

	// Both kinds of namespace entries accept the right password.
	a := s.LoggedIn(ctx, t, "family", pwFamily, "A")
	if a.CurrentEpoch() != 1 || a.Key(1) == nil {
		t.Fatal("first device must create epoch 1")
	}
	w := s.LoggedIn(ctx, t, "work", pwWork, "W")
	if w.CurrentEpoch() != 1 {
		t.Fatal("work: epoch 1 expected")
	}

	// Wrong password and unknown namespace are indistinguishable.
	_, errWrong := s.Device(t, "family", "not-the-password", "X").Login(ctx)
	_, errUnknown := loginRetry(ctx, s.Device(t, "no-such-ns", "whatever-password", "Y"))
	wantReason(t, errWrong, bufferv1.ErrorReason_ERROR_REASON_INVALID_CREDENTIALS)
	stW, stU := status.Convert(errWrong), status.Convert(errUnknown)
	if stW.Code() != codes.Unauthenticated || stW.Code() != stU.Code() || stW.Message() != stU.Message() ||
		!proto.Equal(stW.Proto(), stU.Proto()) {
		t.Fatalf("wrong password %v and unknown namespace %v differ", stW.Proto(), stU.Proto())
	}
	// Fake params for an unknown namespace are stable.
	p1, err := a.Auth.GetNamespaceParams(ctx, &bufferv1.GetNamespaceParamsRequest{Namespace: "no-such-ns"})
	if err != nil {
		t.Fatal(err)
	}
	p2, _ := a.Auth.GetNamespaceParams(ctx, &bufferv1.GetNamespaceParamsRequest{Namespace: "no-such-ns"})
	if !proto.Equal(p1, p2) || len(p1.Salt) == 0 {
		t.Fatal("fake params must be stable")
	}
	// Tokens work.
	if _, err := a.Keys.ListDevices(a.Ctx(ctx), &bufferv1.ListDevicesRequest{}); err != nil {
		t.Fatal(err)
	}
	if _, err := a.Keys.ListDevices(ctx, &bufferv1.ListDevicesRequest{}); status.Code(err) != codes.Unauthenticated {
		t.Fatalf("no token: %v", err)
	}
}

func TestLoginRateLimit(t *testing.T) {
	cfg := baseConfig(nsPlain("family", pwFamily))
	cfg["limits"] = map[string]any{"login_attempts_per_minute": 5}
	s := startServer(t, cfg)
	ctx := testCtx(t, 60*time.Second)
	bad := s.Device(t, "family", "wrong-password-guess", "X")
	var limited error
	for i := 0; i < 10 && limited == nil; i++ {
		_, err := bad.Login(ctx)
		switch testclient.Reason(err) {
		case bufferv1.ErrorReason_ERROR_REASON_RATE_LIMITED:
			limited = err
		case bufferv1.ErrorReason_ERROR_REASON_INVALID_CREDENTIALS:
		default:
			t.Fatalf("attempt %d: %v", i, err)
		}
	}
	if limited == nil {
		t.Fatal("10 wrong logins were never rate limited")
	}
	st := status.Convert(limited)
	if st.Code() != codes.ResourceExhausted {
		t.Fatal(st)
	}
	var retry string
	for _, d := range st.Details() {
		if info, ok := d.(*errdetails.ErrorInfo); ok {
			retry = info.Metadata["retry_after_seconds"]
		}
	}
	if retry == "" || retry == "0" {
		t.Fatalf("retry_after_seconds missing: %v", st.Details())
	}
	// Even the right password is refused while blocked.
	if _, err := s.Device(t, "family", pwFamily, "A").Login(ctx); testclient.Reason(err) != bufferv1.ErrorReason_ERROR_REASON_RATE_LIMITED {
		t.Fatalf("right password during block: %v", err)
	}
}

func TestConfigAutoHash(t *testing.T) {
	work := nsHashed(t, "work", pwWork)
	workHash := work["password_hash"].(string)
	s := startServer(t, baseConfig(nsPlain("family", pwFamily), work))
	before, err := os.Stat(s.ConfigPath)
	if err != nil {
		t.Fatal(err)
	}
	data, _ := os.ReadFile(s.ConfigPath)
	if bytes.Contains(data, []byte(pwFamily)) || bytes.Contains(data, []byte(`"password"`)) || bytes.Contains(data, []byte(`"argon2"`)) {
		t.Fatalf("plaintext password left in config:\n%s", data)
	}
	cfg := s.ReadConfig(t)
	fam := namespaceEntry(t, cfg, "family")
	if h, _ := fam["password_hash"].(string); !strings.HasPrefix(h, "$buffer$v1$argon2id$m=64,t=1,p=1$") {
		t.Fatalf("family hash %q", h)
	}
	if namespaceEntry(t, cfg, "work")["password_hash"] != workHash {
		t.Fatal("existing password_hash must not change")
	}
	if before.Mode().Perm() != 0o640 {
		t.Fatalf("config mode changed to %v", before.Mode().Perm())
	}
	assertSameOwner(t, s.OrigConfig, s.ConfigPath)
	// The hashed password still logs in, also after a restart.
	ctx := testCtx(t, 60*time.Second)
	s.LoggedIn(ctx, t, "family", pwFamily, "A")
	if code := s.Stop(); code != 0 {
		t.Fatalf("exit code %d", code)
	}
	s.Start()
	after, _ := os.ReadFile(s.ConfigPath)
	if !bytes.Equal(after, data) {
		t.Fatalf("already hashed config rewritten on restart:\n%s\n---\n%s", data, after)
	}
	s.LoggedIn(ctx, t, "family", pwFamily, "B")
}

func TestPasswordChangeOnTheFly(t *testing.T) {
	s := startServer(t, baseConfig(nsPlain("family", pwFamily), nsPlain("work", pwWork)))
	ctx := testCtx(t, 90*time.Second)
	a := s.LoggedIn(ctx, t, "family", pwFamily, "A")
	subA := subscribe(ctx, t, a, nil)
	b := s.LoggedIn(ctx, t, "family", pwFamily, "B")
	subB := subscribe(ctx, t, b, nil)
	if err := b.WaitForKey(ctx, 1); err != nil {
		t.Fatal(err)
	}
	w := s.LoggedIn(ctx, t, "work", pwWork, "W")
	subW := subscribe(ctx, t, w, nil)
	oldA := a.Tokens()

	const newPw = "family-new-passphrase-after-change-3Zp"
	s.EditConfig(t, func(cfg map[string]any) {
		fam := namespaceEntry(t, cfg, "family")
		delete(fam, "password_hash")
		fam["password"] = newPw
		fam["argon2"] = map[string]any{"memory_kib": 64, "iterations": 1}
	})
	for name, sub := range map[string]*testclient.Subscription{"A": subA, "B": subB} {
		ev := waitEvent(t, sub, 20*time.Second, name+" SessionInvalidated", func(e *bufferv1.Event) bool { return e.GetSessionInvalidated() != nil })
		if r := ev.GetSessionInvalidated().Reason; r != bufferv1.SessionInvalidatedReason_SESSION_INVALIDATED_REASON_PASSWORD_CHANGED {
			t.Fatalf("%s: reason %v", name, r)
		}
		wantReason(t, sub.Err(), bufferv1.ErrorReason_ERROR_REASON_PASSWORD_CHANGED)
	}
	// Old tokens are rejected, old password too.
	_, err := a.Keys.ListDevices(a.Ctx(ctx), &bufferv1.ListDevicesRequest{})
	wantReason(t, err, bufferv1.ErrorReason_ERROR_REASON_PASSWORD_CHANGED)
	if _, err := a.Auth.Refresh(ctx, &bufferv1.RefreshRequest{RefreshToken: oldA.RefreshToken}); status.Code(err) != codes.Unauthenticated {
		t.Fatalf("old refresh token: %v", err)
	}
	if _, err := loginRetry(ctx, a); testclient.Reason(err) != bufferv1.ErrorReason_ERROR_REASON_INVALID_CREDENTIALS {
		t.Fatalf("old password: %v", err)
	}
	// The other namespace is untouched.
	if _, err := w.Keys.ListDevices(w.Ctx(ctx), &bufferv1.ListDevicesRequest{}); err != nil {
		t.Fatal("work namespace affected:", err)
	}
	select {
	case ev := <-subW.Events:
		if ev.GetSessionInvalidated() != nil {
			t.Fatal("work stream invalidated")
		}
	default:
	}
	// The new password is hashed into the file too.
	waitFor(t, 10*time.Second, "config rewrite", func() bool {
		data, _ := os.ReadFile(s.ConfigPath)
		return !bytes.Contains(data, []byte(newPw))
	})

	// Relogin with the new password (same device identity); rotation is required.
	a.SetPassword(newPw)
	resp, err := loginRetry(ctx, a)
	if err != nil {
		t.Fatal(err)
	}
	if !resp.RotationRequired {
		t.Fatal("rotation_required expected after a password change")
	}
	subscribe(ctx, t, a, nil)
	if err := a.Rotate(ctx, bufferv1.EpochReason_EPOCH_REASON_PASSWORD_CHANGED); err != nil {
		t.Fatal(err)
	}
	b.SetPassword(newPw)
	if _, err := loginRetry(ctx, b); err != nil {
		t.Fatal(err)
	}
	subscribe(ctx, t, b, nil)
	if err := b.WaitForKey(ctx, 2); err != nil {
		t.Fatal(err)
	}
	clip, err := b.PushText(ctx, "after password change")
	if err != nil {
		t.Fatal(err)
	}
	got, _, err := a.Fetch(ctx, clip.Header.ClipId)
	if err != nil || string(got) != "after password change" {
		t.Fatal(string(got), err)
	}
}

func TestRefreshReuseRevokesFamily(t *testing.T) {
	s := startServer(t, baseConfig(nsPlain("family", pwFamily)))
	ctx := testCtx(t, 60*time.Second)
	a := s.LoggedIn(ctx, t, "family", pwFamily, "A")
	sub := subscribe(ctx, t, a, nil)
	old := a.Tokens()
	if err := a.Refresh(ctx); err != nil {
		t.Fatal(err)
	}
	fresh := a.Tokens()
	if fresh.RefreshToken == old.RefreshToken {
		t.Fatal("refresh must rotate")
	}
	_, err := a.Auth.Refresh(ctx, &bufferv1.RefreshRequest{RefreshToken: old.RefreshToken})
	wantReason(t, err, bufferv1.ErrorReason_ERROR_REASON_REFRESH_TOKEN_REUSED)

	ev := waitEvent(t, sub, 10*time.Second, "SessionInvalidated", func(e *bufferv1.Event) bool { return e.GetSessionInvalidated() != nil })
	if r := ev.GetSessionInvalidated().Reason; r != bufferv1.SessionInvalidatedReason_SESSION_INVALIDATED_REASON_REFRESH_TOKEN_REUSED {
		t.Fatal(r)
	}
	wantReason(t, sub.Err(), bufferv1.ErrorReason_ERROR_REASON_REFRESH_TOKEN_REUSED)
	// The whole family is dead: the rotated refresh token and its access token.
	if _, err := a.Auth.Refresh(ctx, &bufferv1.RefreshRequest{RefreshToken: fresh.RefreshToken}); status.Code(err) != codes.Unauthenticated {
		t.Fatalf("rotated refresh token still works: %v", err)
	}
	_, err = a.Keys.ListDevices(a.Ctx(ctx), &bufferv1.ListDevicesRequest{})
	wantReason(t, err, bufferv1.ErrorReason_ERROR_REASON_SESSION_REVOKED)
	// Logging in again starts a new family.
	if _, err := a.Login(ctx); err != nil {
		t.Fatal(err)
	}
	if _, err := a.Keys.ListDevices(a.Ctx(ctx), &bufferv1.ListDevicesRequest{}); err != nil {
		t.Fatal(err)
	}
}

func TestNamespaceAddAndRemoveOnTheFly(t *testing.T) {
	s := startServer(t, baseConfig(nsPlain("family", pwFamily), nsPlain("work", pwWork)))
	ctx := testCtx(t, 60*time.Second)
	const pwAdded = "added-namespace-passphrase-8Lw"
	if _, err := s.Device(t, "added", pwAdded, "N").Login(ctx); testclient.Reason(err) != bufferv1.ErrorReason_ERROR_REASON_INVALID_CREDENTIALS {
		t.Fatalf("unknown namespace: %v", err)
	}
	w := s.LoggedIn(ctx, t, "work", pwWork, "W")
	subW := subscribe(ctx, t, w, nil)

	s.EditConfig(t, func(cfg map[string]any) {
		cfg["namespaces"] = append(cfg["namespaces"].([]any), nsPlain("added", pwAdded))
	})
	s.waitLog(t, `namespace \"added\": пароль захэширован`, 1, 20*time.Second)
	n := s.LoggedIn(ctx, t, "added", pwAdded, "N")
	waitFor(t, 10*time.Second, "config rewrite", func() bool {
		data, _ := os.ReadFile(s.ConfigPath)
		return !bytes.Contains(data, []byte(pwAdded))
	})
	if _, err := n.PushText(ctx, "hello from a namespace added on the fly"); err != nil {
		t.Fatal(err)
	}

	// Removing a namespace closes its sessions.
	s.EditConfig(t, func(cfg map[string]any) {
		var keep []any
		for _, e := range cfg["namespaces"].([]any) {
			if e.(map[string]any)["name"] != "work" {
				keep = append(keep, e)
			}
		}
		cfg["namespaces"] = keep
	})
	ev := waitEvent(t, subW, 20*time.Second, "SessionInvalidated", func(e *bufferv1.Event) bool { return e.GetSessionInvalidated() != nil })
	if ev.GetSessionInvalidated().Reason != bufferv1.SessionInvalidatedReason_SESSION_INVALIDATED_REASON_NAMESPACE_REMOVED {
		t.Fatal(ev)
	}
	_, err := w.Keys.ListDevices(w.Ctx(ctx), &bufferv1.ListDevicesRequest{})
	wantReason(t, err, bufferv1.ErrorReason_ERROR_REASON_NAMESPACE_REMOVED)
}
