package integration

import (
	"bytes"
	"crypto/rand"
	"fmt"
	"testing"
	"time"

	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/pkg/testclient"
)

// group logs in n devices of ns, subscribes them and waits until all hold epoch 1.
func group(t *testing.T, s *Server, ns, pw string, names ...string) ([]*testclient.Client, []*testclient.Subscription) {
	t.Helper()
	// The subscriptions live as long as ctx: long enough for tests that wait
	// for the once-a-minute janitor (TestSensitiveClipExpiry).
	ctx := testCtx(t, 150*time.Second)
	var cs []*testclient.Client
	var subs []*testclient.Subscription
	for _, n := range names {
		c := s.LoggedIn(ctx, t, ns, pw, n)
		cs = append(cs, c)
		subs = append(subs, subscribe(ctx, t, c, nil))
	}
	for _, c := range cs {
		if err := c.WaitForKey(ctx, 1); err != nil {
			t.Fatalf("%s: %v", c.Name, err)
		}
	}
	return cs, subs
}

func clipAdded(id string) func(*bufferv1.Event) bool {
	return func(e *bufferv1.Event) bool { return e.GetClipAdded().GetClip().GetHeader().GetClipId() == id }
}

func TestThreeDevicesTextAndImage(t *testing.T) {
	s := startServer(t, baseConfig(nsPlain("family", pwFamily)))
	ctx := testCtx(t, 120*time.Second)
	cs, subs := group(t, s, "family", pwFamily, "Mac", "Windows", "Android")

	for i, sender := range cs {
		text := fmt.Sprintf("привет от %s №%d", sender.Name, i)
		clip, err := sender.PushText(ctx, text)
		if err != nil {
			t.Fatal(err)
		}
		for j, rcv := range cs {
			waitEvent(t, subs[j], 10*time.Second, "ClipAdded", clipAdded(clip.Header.ClipId))
			got, info, err := rcv.Fetch(ctx, "") // latest
			if err != nil || string(got) != text || info.Header.SenderDeviceId != sender.DeviceID {
				t.Fatalf("%s fetch latest: %q %v", rcv.Name, got, err)
			}
		}
	}

	img := make([]byte, 15<<20)
	rand.Read(img)
	start := time.Now()
	clip, err := cs[0].Push(ctx, bufferv1.ClipKind_CLIP_KIND_IMAGE, "image/png", img)
	if err != nil {
		t.Fatal(err)
	}
	t.Logf("15 MiB push took %v", time.Since(start))
	if clip.Header.PlaintextSize != uint64(len(img)) || clip.Header.Kind != bufferv1.ClipKind_CLIP_KIND_IMAGE {
		t.Fatal(clip.Header)
	}
	for j, rcv := range cs[1:] {
		waitEvent(t, subs[j+1], 10*time.Second, "ClipAdded image", clipAdded(clip.Header.ClipId))
		got, _, err := rcv.Fetch(ctx, clip.Header.ClipId)
		if err != nil || !bytes.Equal(got, img) {
			t.Fatalf("%s: image mismatch (%d bytes, %v)", rcv.Name, len(got), err)
		}
	}
	h, err := cs[2].Clips.ListHistory(cs[2].Ctx(ctx), &bufferv1.ListHistoryRequest{})
	if err != nil || len(h.Clips) != 4 || h.Clips[0].Header.ClipId != clip.Header.ClipId {
		t.Fatalf("history %v %v", h, err)
	}
	// 21 MiB exceeds max_clip_mb = 20.
	_, err = cs[0].Push(ctx, bufferv1.ClipKind_CLIP_KIND_IMAGE, "image/png", make([]byte, 21<<20))
	wantReason(t, err, bufferv1.ErrorReason_ERROR_REASON_CLIP_TOO_LARGE)
}

func TestNewDeviceGetsKeyAndForgedProofDoesNot(t *testing.T) {
	s := startServer(t, baseConfig(nsPlain("family", pwFamily)))
	ctx := testCtx(t, 60*time.Second)
	cs, _ := group(t, s, "family", pwFamily, "A")
	a := cs[0]
	old, err := a.PushText(ctx, "written before the new device joined")
	if err != nil {
		t.Fatal(err)
	}

	// A forged device knows the password (can log in) but sends a wrong
	// device_proof: key holders must refuse to wrap K_ns for it.
	evil := s.Device(t, "family", pwFamily, "Evil")
	evil.ForgeProof = true
	if _, err := loginRetry(ctx, evil); err != nil {
		t.Fatal(err)
	}
	subEvil := subscribe(ctx, t, evil, nil)

	// An honest new device obtains the key from the online member A.
	n := s.LoggedIn(ctx, t, "family", pwFamily, "New")
	subscribe(ctx, t, n, nil)
	if err := n.WaitForKey(ctx, 1); err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(n.Key(1), a.Key(1)) {
		t.Fatal("keys differ")
	}
	got, _, err := n.Fetch(ctx, old.Header.ClipId)
	if err != nil || string(got) != "written before the new device joined" {
		t.Fatal(string(got), err)
	}

	// Evil asks again explicitly; still nothing arrives.
	if _, err := evil.Keys.RequestKey(evil.Ctx(ctx), &bufferv1.RequestKeyRequest{}); err != nil {
		t.Fatal(err)
	}
	time.Sleep(2 * time.Second)
	for {
		select {
		case ev := <-subEvil.Events:
			if ev.GetEnvelopeAvailable() != nil {
				t.Fatal("forged device received an envelope")
			}
			continue
		default:
		}
		break
	}
	envs, err := evil.Keys.GetEnvelopes(evil.Ctx(ctx), &bufferv1.GetEnvelopesRequest{})
	if err != nil || len(envs.Envelopes) != 0 || evil.Key(1) != nil {
		t.Fatalf("forged device got keys: %v %v", envs, err)
	}
	if _, _, err := evil.Fetch(ctx, old.Header.ClipId); err == nil {
		t.Fatal("forged device decrypted a clip")
	}
}

func TestRevokeRotatesEpoch(t *testing.T) {
	s := startServer(t, baseConfig(nsPlain("family", pwFamily)))
	ctx := testCtx(t, 60*time.Second)
	cs, subs := group(t, s, "family", pwFamily, "A", "B", "C")
	a, b, c := cs[0], cs[1], cs[2]

	if _, err := a.Keys.RevokeDevice(a.Ctx(ctx), &bufferv1.RevokeDeviceRequest{DeviceId: c.DeviceID}); err != nil {
		t.Fatal(err)
	}
	ev := waitEvent(t, subs[2], 10*time.Second, "DeviceRevoked (self)", func(e *bufferv1.Event) bool { return e.GetDeviceRevoked() != nil })
	if ev.GetDeviceRevoked().DeviceId != c.DeviceID {
		t.Fatal(ev)
	}
	wantReason(t, subs[2].Err(), bufferv1.ErrorReason_ERROR_REASON_DEVICE_REVOKED)
	ld, err := a.Keys.ListDevices(a.Ctx(ctx), &bufferv1.ListDevicesRequest{})
	if err != nil || !ld.RotationRequired {
		t.Fatalf("rotation_required expected: %v %v", ld, err)
	}
	// Stale epoch pushes are refused once A rotates.
	if err := a.Rotate(ctx, bufferv1.EpochReason_EPOCH_REASON_DEVICE_REVOKED); err != nil {
		t.Fatal(err)
	}
	waitEvent(t, subs[1], 10*time.Second, "EpochRotated", func(e *bufferv1.Event) bool { return e.GetEpochRotated().GetEpoch().GetEpoch() == 2 })
	if err := b.WaitForKey(ctx, 2); err != nil {
		t.Fatal(err)
	}
	ld, _ = a.Keys.ListDevices(a.Ctx(ctx), &bufferv1.ListDevicesRequest{})
	if ld.CurrentEpoch != 2 || ld.RotationRequired {
		t.Fatalf("after rotation: %v", ld)
	}
	clip, err := b.PushText(ctx, "secret after revocation")
	if err != nil {
		t.Fatal(err)
	}
	if got, _, err := a.Fetch(ctx, clip.Header.ClipId); err != nil || string(got) != "secret after revocation" {
		t.Fatal(err)
	}

	// C: every call is refused, no key for epoch 2, cannot come back by login.
	_, _, err = c.Fetch(ctx, clip.Header.ClipId)
	wantReason(t, err, bufferv1.ErrorReason_ERROR_REASON_DEVICE_REVOKED)
	_, err = c.PushText(ctx, "from revoked")
	if status.Code(err) != codes.PermissionDenied && err.Error() != "testclient: no key for epoch 2" {
		t.Fatalf("revoked push: %v", err)
	}
	if c.Key(2) != nil {
		t.Fatal("revoked device holds the new key")
	}
	_, err = loginRetry(ctx, c)
	wantReason(t, err, bufferv1.ErrorReason_ERROR_REASON_DEVICE_REVOKED)
}

func TestSubscribeResume(t *testing.T) {
	s := startServer(t, baseConfig(nsPlain("family", pwFamily)))
	ctx := testCtx(t, 60*time.Second)
	cs, _ := group(t, s, "family", pwFamily, "A", "B")
	a, b := cs[0], cs[1]

	sub, err := b.Subscribe(ctx, &bufferv1.SubscribeRequest{})
	if err != nil {
		t.Fatal(err)
	}
	w := waitEvent(t, sub, 5*time.Second, "Welcome", func(e *bufferv1.Event) bool { return e.GetWelcome() != nil }).GetWelcome()
	first, err := a.PushText(ctx, "seen live")
	if err != nil {
		t.Fatal(err)
	}
	last := waitEvent(t, sub, 5*time.Second, "ClipAdded", clipAdded(first.Header.ClipId)).Seq
	sub.Close() // connection lost
	sub.Err()

	var missed []string
	for i := 0; i < 3; i++ {
		c, err := a.PushText(ctx, fmt.Sprintf("missed %d", i))
		if err != nil {
			t.Fatal(err)
		}
		missed = append(missed, c.Header.ClipId)
	}
	sub2, err := b.Subscribe(ctx, &bufferv1.SubscribeRequest{ResumeAfterSeq: last, ResumeGeneration: w.Generation})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(sub2.Close)
	w2 := waitEvent(t, sub2, 5*time.Second, "Welcome", func(e *bufferv1.Event) bool { return e.GetWelcome() != nil }).GetWelcome()
	if !w2.Resumed || w2.Generation != w.Generation {
		t.Fatalf("not resumed: %v", w2)
	}
	for _, id := range missed {
		waitEvent(t, sub2, 5*time.Second, "replayed ClipAdded", clipAdded(id))
	}
	// A wrong generation is not resumed.
	sub3, err := b.Subscribe(ctx, &bufferv1.SubscribeRequest{ResumeAfterSeq: last, ResumeGeneration: "bogus"})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(sub3.Close)
	if w3 := waitEvent(t, sub3, 5*time.Second, "Welcome", func(e *bufferv1.Event) bool { return e.GetWelcome() != nil }).GetWelcome(); w3.Resumed {
		t.Fatal("resumed with a foreign generation")
	}
}

func TestNamespaceIsolation(t *testing.T) {
	s := startServer(t, baseConfig(nsPlain("family", pwFamily), nsPlain("work", pwWork)))
	ctx := testCtx(t, 60*time.Second)
	fam, famSubs := group(t, s, "family", pwFamily, "F1", "F2")
	work, workSubs := group(t, s, "work", pwWork, "W1")
	if bytes.Equal(fam[0].Key(1), work[0].Key(1)) {
		t.Fatal("namespaces share a key")
	}
	clip, err := fam[0].PushText(ctx, "family only")
	if err != nil {
		t.Fatal(err)
	}
	waitEvent(t, famSubs[1], 5*time.Second, "ClipAdded", clipAdded(clip.Header.ClipId))

	w := work[0]
	_, _, err = w.Fetch(ctx, clip.Header.ClipId)
	wantReason(t, err, bufferv1.ErrorReason_ERROR_REASON_CLIP_NOT_FOUND)
	_, _, err = w.Fetch(ctx, "")
	wantReason(t, err, bufferv1.ErrorReason_ERROR_REASON_CLIP_NOT_FOUND)
	h, err := w.Clips.ListHistory(w.Ctx(ctx), &bufferv1.ListHistoryRequest{})
	if err != nil || len(h.Clips) != 0 {
		t.Fatalf("work history %v %v", h, err)
	}
	ld, err := w.Keys.ListDevices(w.Ctx(ctx), &bufferv1.ListDevicesRequest{})
	if err != nil || len(ld.Devices) != 1 || ld.Devices[0].DeviceId != w.DeviceID {
		t.Fatalf("work devices %v %v", ld, err)
	}
	_, err = w.Clips.DeleteClip(w.Ctx(ctx), &bufferv1.DeleteClipRequest{ClipId: clip.Header.ClipId})
	wantReason(t, err, bufferv1.ErrorReason_ERROR_REASON_CLIP_NOT_FOUND)
	_, err = w.Keys.RevokeDevice(w.Ctx(ctx), &bufferv1.RevokeDeviceRequest{DeviceId: fam[1].DeviceID})
	wantReason(t, err, bufferv1.ErrorReason_ERROR_REASON_DEVICE_NOT_FOUND)
	// No family event leaks to the work stream.
	wc, err := w.PushText(ctx, "work only")
	if err != nil {
		t.Fatal(err)
	}
	for {
		ev := waitEvent(t, workSubs[0], 5*time.Second, "work event", func(*bufferv1.Event) bool { return true })
		if ev.GetClipAdded() != nil {
			if ev.GetClipAdded().Clip.Header.ClipId != wc.Header.ClipId {
				t.Fatal("family clip leaked into work stream")
			}
			break
		}
		for _, id := range []string{ev.GetPresenceChanged().GetDeviceId(), ev.GetDeviceJoined().GetDevice().GetDeviceId(), ev.GetKeyRequested().GetDevice().GetDeviceId()} {
			if id == fam[0].DeviceID || id == fam[1].DeviceID {
				t.Fatalf("family event leaked: %v", ev)
			}
		}
	}
}

func TestHistorySizeLimit(t *testing.T) {
	cfg := baseConfig(nsPlain("family", pwFamily))
	cfg["limits"].(map[string]any)["history_size"] = 3
	s := startServer(t, cfg)
	ctx := testCtx(t, 60*time.Second)
	cs, subs := group(t, s, "family", pwFamily, "A")
	a := cs[0]
	var ids []string
	for i := 0; i < 5; i++ {
		c, err := a.PushText(ctx, fmt.Sprintf("clip %d", i))
		if err != nil {
			t.Fatal(err)
		}
		ids = append(ids, c.Header.ClipId)
	}
	h, err := a.Clips.ListHistory(a.Ctx(ctx), &bufferv1.ListHistoryRequest{})
	if err != nil || len(h.Clips) != 3 {
		t.Fatalf("history %v %v", h, err)
	}
	for i, c := range h.Clips {
		if c.Header.ClipId != ids[4-i] {
			t.Fatalf("history order: %d = %s", i, c.Header.ClipId)
		}
	}
	for _, id := range ids[:2] {
		_, _, err := a.Fetch(ctx, id)
		wantReason(t, err, bufferv1.ErrorReason_ERROR_REASON_CLIP_NOT_FOUND)
		ev := waitEvent(t, subs[0], 5*time.Second, "ClipDeleted", func(e *bufferv1.Event) bool { return e.GetClipDeleted().GetClipId() == id })
		if ev.GetClipDeleted().Reason != bufferv1.ClipDeletedReason_CLIP_DELETED_REASON_EVICTED {
			t.Fatal(ev)
		}
	}
}
