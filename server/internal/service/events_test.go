package service

import (
	"context"
	"testing"
	"time"

	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/metadata"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/apierr"
	"buffer/server/internal/hub"
)

func TestSubscribeWelcomeAndResume(t *testing.T) {
	e := newEnv(t, "")
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	s1 := a.subscribe(&bufferv1.SubscribeRequest{})
	ev := s1.next(t)
	w := ev.GetWelcome()
	if w == nil || ev.Seq != 0 || w.Resumed || w.CurrentEpoch != 1 || w.HeartbeatIntervalSeconds != 20 || w.Generation == "" {
		t.Fatalf("welcome %v", ev)
	}
	c1 := a.pushText("one").Clip.Header.ClipId
	ev = s1.next(t)
	if ev.GetClipAdded().GetClip().GetHeader().GetClipId() != c1 || ev.Seq == 0 {
		t.Fatal(ev)
	}
	last := ev.Seq
	s1.cancel()
	c2 := a.pushText("two").Clip.Header.ClipId
	s2 := a.subscribe(&bufferv1.SubscribeRequest{ResumeAfterSeq: last, ResumeGeneration: w.Generation})
	w2 := s2.next(t).GetWelcome()
	if !w2.Resumed || w2.LatestSeq <= last {
		t.Fatalf("resume welcome %v", w2)
	}
	ev = s2.waitFor(t, "replayed ClipAdded", func(ev *bufferv1.Event) bool { return ev.GetClipAdded() != nil })
	if ev.GetClipAdded().Clip.Header.ClipId != c2 {
		t.Fatal("replay")
	}
	s3 := a.subscribe(&bufferv1.SubscribeRequest{ResumeAfterSeq: last, ResumeGeneration: "other"})
	if s3.next(t).GetWelcome().Resumed {
		t.Fatal("wrong generation must not resume")
	}
}

func TestSubscribeHeartbeatAndExpiry(t *testing.T) {
	e := newEnv(t, "", func(o *Options) { o.HeartbeatInterval = 50 * time.Millisecond })
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	s := a.subscribe(&bufferv1.SubscribeRequest{})
	hb := s.waitFor(t, "heartbeat", func(ev *bufferv1.Event) bool { return ev.GetHeartbeat() != nil })
	if hb.Seq != 0 || hb.GetHeartbeat().ServerTime == nil {
		t.Fatal(hb)
	}
	// Token that expires in 1 s.
	tok, _, _ := e.signer.Issue("family", a.id, e.srv.Config().Namespace("family").Pwv, e.familyOf(a), time.Second)
	ctx := metadata.AppendToOutgoingContext(ctxT(t), "authorization", "Bearer "+tok)
	st, err := e.events.Subscribe(ctx, &bufferv1.SubscribeRequest{})
	if err != nil {
		t.Fatal(err)
	}
	for {
		_, err = st.Recv()
		if err != nil {
			break
		}
	}
	expectErr(t, err, codes.Unauthenticated, bufferv1.ErrorReason_ERROR_REASON_TOKEN_EXPIRED)
}

func TestPresence(t *testing.T) {
	e := newEnv(t, "")
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	b := e.member("family", familyPW, "B")
	b.login()
	sa := a.subscribe(&bufferv1.SubscribeRequest{})
	sa.next(t) // registered before B comes online
	sb := b.subscribe(&bufferv1.SubscribeRequest{})
	sb.next(t)
	sa.waitFor(t, "B online", func(ev *bufferv1.Event) bool {
		p := ev.GetPresenceChanged()
		return p != nil && p.DeviceId == b.id && p.Online
	})
	sb.cancel()
	ev := sa.waitFor(t, "B offline", func(ev *bufferv1.Event) bool {
		p := ev.GetPresenceChanged()
		return p != nil && p.DeviceId == b.id && !p.Online
	})
	if ev.GetPresenceChanged().LastSeenAt == nil {
		t.Fatal("last_seen_at")
	}
	d, _ := e.store.GetDevice("family", b.id)
	if time.Since(d.LastSeenAt) > 5*time.Second {
		t.Fatal("last_seen_at not stored")
	}
}

func TestSubscribeShutdownAndSlow(t *testing.T) {
	e := newEnv(t, "", func(o *Options) { o.Hub = hub.New(hub.Options{BufferSize: 1}) })
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	s := a.subscribe(&bufferv1.SubscribeRequest{})
	s.next(t)
	e.hub.CloseAll(apierr.ShuttingDown())
	s.closedWith(t, codes.Unavailable, bufferv1.ErrorReason_ERROR_REASON_SERVER_SHUTTING_DOWN)

	// Slow subscriber: publish directly while the stream's buffer is tiny.
	r := e.hub.Subscribe("family", a.id, "f", "", 0)
	for i := 0; i < 3; i++ {
		e.hub.Publish("family", event(time.Now()), hub.Target{})
	}
	<-r.Sub.Done()
	if errSlowSubscriber() == nil {
		t.Fatal("slow error")
	}
	e.srv.unsubscribe(r.Sub)
}

func TestApplyConfigPasswordChange(t *testing.T) {
	e := newEnv(t, "")
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	s := a.subscribe(&bufferv1.SubscribeRequest{})
	s.next(t)
	w := e.member("work", workPW, "W")
	w.login()
	sw := w.subscribe(&bufferv1.SubscribeRequest{})
	sw.next(t)
	newCfg := mustConfig(t, configJSON(`"limits":{"login_attempts_per_minute":1000}`, "family", "brand-new-password", "work", workPW))
	e.srv.ApplyConfig(context.Background(), newCfg)
	evs := s.closedWith(t, codes.Unauthenticated, bufferv1.ErrorReason_ERROR_REASON_PASSWORD_CHANGED)
	if len(evs) == 0 || evs[len(evs)-1].GetSessionInvalidated().GetReason() != bufferv1.SessionInvalidatedReason_SESSION_INVALIDATED_REASON_PASSWORD_CHANGED {
		t.Fatalf("events %v", evs)
	}
	_, err := e.keys.ListDevices(a.ctx(), &bufferv1.ListDevicesRequest{})
	expectErr(t, err, codes.Unauthenticated, bufferv1.ErrorReason_ERROR_REASON_PASSWORD_CHANGED)
	// Work is untouched.
	if _, err := e.keys.ListDevices(w.ctx(), &bufferv1.ListDevicesRequest{}); err != nil {
		t.Fatal(err)
	}
	// Old password fails; new one works and reports needs_relogin/rotation.
	_, err = a.loginErr()
	expectErr(t, err, codes.Unauthenticated, bufferv1.ErrorReason_ERROR_REASON_INVALID_CREDENTIALS)
	e.srv.login.Success("bufconn", "family")
	b := e.member("family", "brand-new-password", "B")
	resp := b.login()
	if !resp.RotationRequired {
		t.Fatal("rotation_required after password change")
	}
	for _, d := range resp.Devices {
		if d.DeviceId == a.id && !d.NeedsRelogin {
			t.Fatal("A must need relogin")
		}
		if d.DeviceId == b.id && d.NeedsRelogin {
			t.Fatal("B is fresh")
		}
	}
	// Namespace removal.
	e.srv.ApplyConfig(context.Background(), mustConfig(t, configJSON("", "family", "brand-new-password")))
	sw.closedWith(t, codes.Unauthenticated, bufferv1.ErrorReason_ERROR_REASON_NAMESPACE_REMOVED)
	_, err = e.keys.ListDevices(w.ctx(), &bufferv1.ListDevicesRequest{})
	expectErr(t, err, codes.Unauthenticated, bufferv1.ErrorReason_ERROR_REASON_NAMESPACE_REMOVED)
	_, err = w.loginErr()
	expectErr(t, err, codes.Unauthenticated, bufferv1.ErrorReason_ERROR_REASON_INVALID_CREDENTIALS)
}

func TestSyncConfigDetectsOfflineChange(t *testing.T) {
	e := newEnv(t, "")
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	// Simulate a restart with a new password.
	srv2 := New(Options{Store: e.store, Hub: e.hub, Signer: e.signer, Secret: []byte("s"),
		Config: mustConfig(t, configJSON("", "family", "other-password-x"))})
	if err := srv2.SyncConfig(context.Background()); err != nil {
		t.Fatal(err)
	}
	st, _ := e.store.GetNamespace("family")
	if !st.RotationRequired || st.Pwv != srv2.Config().Namespace("family").Pwv {
		t.Fatalf("state %+v", st)
	}
}

func TestSweep(t *testing.T) {
	now := time.Now()
	clock := func() time.Time { return now }
	e := newEnv(t, "", func(o *Options) { o.Now = clock })
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	s := a.subscribe(&bufferv1.SubscribeRequest{})
	s.next(t)
	id := a.pushText("old").Clip.Header.ClipId
	w := e.member("work", workPW, "W")
	w.bootstrap()
	w.pushText("work clip")
	now = now.Add(169 * time.Hour)
	e.srv.Sweep(context.Background())
	ev := s.waitFor(t, "expired", func(ev *bufferv1.Event) bool { return ev.GetClipDeleted() != nil })
	if ev.GetClipDeleted().ClipId != id || ev.GetClipDeleted().Reason != bufferv1.ClipDeletedReason_CLIP_DELETED_REASON_EXPIRED {
		t.Fatal(ev)
	}
	// Removed namespace: data deleted after the TTL.
	e.srv.ApplyConfig(context.Background(), mustConfig(t, configJSON("", "family", familyPW)))
	e.srv.Sweep(context.Background())
	if l, _ := e.store.ListDevices("work"); len(l) == 0 {
		t.Fatal("deleted too early")
	}
	now = now.Add(169 * time.Hour)
	e.srv.Sweep(context.Background())
	if l, _ := e.store.ListDevices("work"); len(l) != 0 {
		t.Fatal("removed namespace data kept")
	}
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() { e.srv.RunJanitor(ctx, time.Millisecond); close(done) }()
	time.Sleep(10 * time.Millisecond)
	cancel()
	<-done
}
