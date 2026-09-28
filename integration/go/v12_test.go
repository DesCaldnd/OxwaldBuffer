package integration

import (
	"fmt"
	"testing"
	"time"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/pkg/e2e"
	"buffer/server/pkg/testclient"
)

// Contract v1.2 end-to-end tests against the real binary: pinning,
// sensitive, opaque and signed clips, signing keys, per-namespace settings
// with hot reload, min_live_epoch.

func clipDeleted(id string) func(*bufferv1.Event) bool {
	return func(e *bufferv1.Event) bool { return e.GetClipDeleted().GetClipId() == id }
}

func historyIDs(t *testing.T, c *testclient.Client, limit uint32) []string {
	t.Helper()
	h, err := c.History(testCtx(t, 10*time.Second), limit)
	if err != nil {
		t.Fatal(err)
	}
	var out []string
	for _, ci := range h {
		out = append(out, ci.Header.ClipId)
	}
	return out
}

func TestPinnedClips(t *testing.T) {
	cfg := baseConfig(nsPlain("family", pwFamily))
	cfg["limits"].(map[string]any)["history_size"] = 2
	cfg["limits"].(map[string]any)["max_pinned"] = 1
	s := startServer(t, cfg)
	ctx := testCtx(t, 60*time.Second)
	cs, subs := group(t, s, "family", pwFamily, "A", "B")
	a, b := cs[0], cs[1]
	first, err := a.PushText(ctx, "keep me")
	if err != nil {
		t.Fatal(err)
	}
	id := first.Header.ClipId
	pinned, err := b.Pin(ctx, id, true)
	if err != nil || !pinned.Pinned || pinned.PinnedByDeviceId != b.DeviceID || pinned.ExpiresAt != nil {
		t.Fatalf("pin %v %v", pinned, err)
	}
	ev := waitEvent(t, subs[0], 10*time.Second, "ClipPinned", func(e *bufferv1.Event) bool { return e.GetClipPinned() != nil })
	if cp := ev.GetClipPinned(); cp.ClipId != id || !cp.Pinned || cp.ByDeviceId != b.DeviceID || !cp.Clip.Pinned {
		t.Fatalf("ClipPinned %v", cp)
	}
	var ids []string
	for i := range 3 {
		c, err := a.PushText(ctx, fmt.Sprintf("clip %d", i))
		if err != nil {
			t.Fatal(err)
		}
		ids = append(ids, c.Header.ClipId)
	}
	// ids[0] was evicted, the pinned clip was not.
	waitEvent(t, subs[1], 10*time.Second, "evicted", clipDeleted(ids[0]))
	if got := fmt.Sprint(historyIDs(t, b, 0)); got != fmt.Sprint([]string{ids[2], ids[1], id}) {
		t.Fatalf("history %s", got)
	}
	if got, _, err := b.Fetch(ctx, id); err != nil || string(got) != "keep me" {
		t.Fatalf("pinned fetch %q %v", got, err)
	}
	_, err = a.Pin(ctx, ids[2], true)
	wantReason(t, err, bufferv1.ErrorReason_ERROR_REASON_TOO_MANY_PINNED)
	// Unpin: it counts towards history_size again and is evicted at once.
	if _, err := a.Pin(ctx, id, false); err != nil {
		t.Fatal(err)
	}
	ev = waitEvent(t, subs[1], 10*time.Second, "evicted on unpin", clipDeleted(id))
	if ev.GetClipDeleted().Reason != bufferv1.ClipDeletedReason_CLIP_DELETED_REASON_EVICTED {
		t.Fatal(ev)
	}
	_, err = a.Pin(ctx, id, true)
	wantReason(t, err, bufferv1.ErrorReason_ERROR_REASON_CLIP_NOT_FOUND)
}

func TestSensitiveClipExpiry(t *testing.T) {
	s := startServer(t, baseConfig(nsPlain("family", pwFamily)))
	ctx := testCtx(t, 120*time.Second)
	cs, subs := group(t, s, "family", pwFamily, "A", "B")
	a, b := cs[0], cs[1]
	_, err := a.PushWith(ctx, bufferv1.ClipKind_CLIP_KIND_TEXT, e2e.MimeText, []byte("x"), testclient.PushOptions{SensitiveTTL: 9})
	wantReason(t, err, bufferv1.ErrorReason_ERROR_REASON_INVALID_CLIP_HEADER)
	normal, err := a.PushText(ctx, "normal")
	if err != nil {
		t.Fatal(err)
	}
	info, err := a.PushWith(ctx, bufferv1.ClipKind_CLIP_KIND_TEXT, e2e.MimeText, []byte("one-time code 123456"),
		testclient.PushOptions{SensitiveTTL: 10})
	if err != nil {
		t.Fatal(err)
	}
	if info.ExpiresAt == nil || !info.ExpiresAt.AsTime().Equal(info.ReceivedAt.AsTime().Add(10*time.Second)) {
		t.Fatalf("expires_at %v", info)
	}
	waitEvent(t, subs[1], 10*time.Second, "ClipAdded", clipAdded(info.Header.ClipId))
	f, err := b.FetchWith(ctx, "", false)
	if err != nil || string(f.Content) != "one-time code 123456" || f.Info.Header.SensitiveTtlSeconds != 10 {
		t.Fatalf("fetch %v", err)
	}
	// Pinned sensitive clips still expire.
	if _, err := b.Pin(ctx, info.Header.ClipId, true); err != nil {
		t.Fatal(err)
	}
	// Invisible as soon as it expires (the janitor deletes it later).
	waitFor(t, 20*time.Second, "sensitive clip hidden", func() bool {
		ids := historyIDs(t, b, 0)
		return len(ids) == 1 && ids[0] == normal.Header.ClipId
	})
	_, _, err = b.Fetch(ctx, info.Header.ClipId)
	wantReason(t, err, bufferv1.ErrorReason_ERROR_REASON_CLIP_NOT_FOUND)
	if got, _, err := b.Fetch(ctx, ""); err != nil || string(got) != "normal" {
		t.Fatalf("latest %q %v", got, err)
	}
	if testing.Short() {
		return // the janitor runs once a minute
	}
	ev := waitEvent(t, subs[1], 90*time.Second, "SENSITIVE_EXPIRED", clipDeleted(info.Header.ClipId))
	if ev.GetClipDeleted().Reason != bufferv1.ClipDeletedReason_CLIP_DELETED_REASON_SENSITIVE_EXPIRED {
		t.Fatal(ev)
	}
}

func TestSignedOpaqueClipsAndHiddenMetadata(t *testing.T) {
	fam := nsPlain("family", pwFamily)
	fam["hide_metadata"] = true
	s := startServer(t, baseConfig(fam))
	ctx := testCtx(t, 60*time.Second)
	a := s.Device(t, "family", pwFamily, "A")
	if err := a.EnableSigning(); err != nil {
		t.Fatal(err)
	}
	resp, err := loginRetry(ctx, a)
	if err != nil {
		t.Fatal(err)
	}
	if !resp.Options.GetHideMetadata() || resp.ContractRevision != 2 {
		t.Fatalf("login %v", resp)
	}
	subA := subscribe(ctx, t, a, nil)
	b := s.LoggedIn(ctx, t, "family", pwFamily, "B")
	subB := subscribe(ctx, t, b, nil)
	if err := b.WaitForKey(ctx, 1); err != nil {
		t.Fatal(err)
	}
	_, err = a.PushText(ctx, "plain")
	wantReason(t, err, bufferv1.ErrorReason_ERROR_REASON_OPAQUE_REQUIRED)
	md := []byte("# Title\n\n*markdown*")
	info, err := a.PushWith(ctx, bufferv1.ClipKind_CLIP_KIND_TEXT, e2e.MimeMarkdown, md, testclient.PushOptions{Opaque: true, Sign: true})
	if err != nil {
		t.Fatal(err)
	}
	if info.Header.Kind != bufferv1.ClipKind_CLIP_KIND_OPAQUE || info.Header.Mime != e2e.MimeOpaque || !info.Signed ||
		info.Header.PlaintextSize != e2e.OpaquePaddedSize(uint64(13+len(e2e.MimeMarkdown)+len(md))) {
		t.Fatalf("pushed %v", info.Header)
	}
	waitEvent(t, subB, 10*time.Second, "ClipAdded", clipAdded(info.Header.ClipId))
	f, err := b.FetchWith(ctx, info.Header.ClipId, true)
	if err != nil {
		t.Fatal(err)
	}
	if f.Kind != bufferv1.ClipKind_CLIP_KIND_TEXT || f.Mime != e2e.MimeMarkdown || string(f.Content) != string(md) {
		t.Fatalf("opaque content %v %q", f.Mime, f.Content)
	}
	if st, err := b.VerifySignature(ctx, f); err != nil || st != testclient.Verified {
		t.Fatalf("signature %v %v", st, err)
	}
	// A v1 fetch never sees the trailer.
	if f, err := b.FetchWith(ctx, info.Header.ClipId, false); err != nil || f.Signature != nil {
		t.Fatalf("v1 fetch %v", err)
	}
	_, err = a.PushWith(ctx, bufferv1.ClipKind_CLIP_KIND_TEXT, e2e.MimeText, []byte("x"), testclient.PushOptions{Opaque: true, Signature: make([]byte, 65)})
	wantReason(t, err, bufferv1.ErrorReason_ERROR_REASON_INVALID_SIGNATURE)
	// B registers a signing key later: DeviceUpdated to the others.
	if err := b.EnableSigning(); err != nil {
		t.Fatal(err)
	}
	if _, err := b.RegisterSigningKey(ctx); err != nil {
		t.Fatal(err)
	}
	ev := waitEvent(t, subA, 10*time.Second, "DeviceUpdated", func(e *bufferv1.Event) bool {
		return e.GetDeviceUpdated().GetDevice().GetDeviceId() == b.DeviceID
	})
	if len(ev.GetDeviceUpdated().Device.SigningPublicKey) != 32 {
		t.Fatal(ev)
	}
}

func TestNamespaceSettingsHotReload(t *testing.T) {
	s := startServer(t, baseConfig(nsPlain("family", pwFamily), nsPlain("work", pwWork)))
	ctx := testCtx(t, 60*time.Second)
	a := s.LoggedIn(ctx, t, "family", pwFamily, "A")
	if l := (func() *bufferv1.ServerLimits { r, _ := loginRetry(ctx, a); return r.Limits })(); l.HistorySize != 20 || l.MaxPinned != 50 || l.UploadResumeSeconds != 86400 {
		t.Fatalf("limits %v", l)
	}
	subA := subscribe(ctx, t, a, nil)
	w := s.LoggedIn(ctx, t, "work", pwWork, "W")
	subW := subscribe(ctx, t, w, nil)
	s.EditConfig(t, func(cfg map[string]any) {
		fam := namespaceEntry(t, cfg, "family")
		fam["limits"] = map[string]any{"history_size": 5, "max_pinned": 3}
		fam["key_rotation_days"] = 30
	})
	ev := waitEvent(t, subA, 20*time.Second, "NamespaceSettingsChanged", func(e *bufferv1.Event) bool { return e.GetNamespaceSettingsChanged() != nil })
	nsc := ev.GetNamespaceSettingsChanged()
	if nsc.Limits.HistorySize != 5 || nsc.Limits.MaxPinned != 3 || nsc.Options.KeyRotationDays != 30 || nsc.Options.HideMetadata {
		t.Fatalf("settings %v", nsc)
	}
	// Work is unaffected: its next event is its own push.
	c, err := w.PushText(ctx, "work")
	if err != nil {
		t.Fatal(err)
	}
	ev = waitEvent(t, subW, 10*time.Second, "work event", func(e *bufferv1.Event) bool {
		return e.GetClipAdded() != nil || e.GetNamespaceSettingsChanged() != nil
	})
	if ev.GetClipAdded().GetClip().GetHeader().GetClipId() != c.Header.ClipId {
		t.Fatalf("work got %v", ev)
	}
	// New sessions see the values.
	resp, err := loginRetry(ctx, a)
	if err != nil || resp.Limits.HistorySize != 5 || resp.Options.KeyRotationDays != 30 {
		t.Fatalf("login %v %v", resp, err)
	}
}

func TestMinLiveEpochAndScheduledRotation(t *testing.T) {
	s := startServer(t, baseConfig(nsPlain("family", pwFamily)))
	ctx := testCtx(t, 60*time.Second)
	cs, subs := group(t, s, "family", pwFamily, "A", "B")
	a, b := cs[0], cs[1]
	old, err := a.PushText(ctx, "epoch 1")
	if err != nil {
		t.Fatal(err)
	}
	if err := a.Rotate(ctx, bufferv1.EpochReason_EPOCH_REASON_SCHEDULED); err != nil {
		t.Fatal(err)
	}
	if err := b.WaitForKey(ctx, 2); err != nil {
		t.Fatal(err)
	}
	le, err := b.ListEpochs(ctx)
	if err != nil || le.CurrentEpoch != 2 || le.MinLiveEpoch != 1 || len(le.Epochs) != 2 ||
		le.Epochs[1].Reason != bufferv1.EpochReason_EPOCH_REASON_SCHEDULED {
		t.Fatalf("epochs %v %v", le, err)
	}
	// The old clip still decrypts with the epoch-1 key.
	if got, _, err := b.Fetch(ctx, old.Header.ClipId); err != nil || string(got) != "epoch 1" {
		t.Fatalf("old clip %q %v", got, err)
	}
	if _, err := b.Keys.RequestKey(b.Ctx(ctx), &bufferv1.RequestKeyRequest{Epoch: 1}); err != nil {
		t.Fatal(err)
	}
	if _, err := a.Clips.DeleteClip(a.Ctx(ctx), &bufferv1.DeleteClipRequest{ClipId: old.Header.ClipId}); err != nil {
		t.Fatal(err)
	}
	ev := waitEvent(t, subs[1], 10*time.Second, "MinLiveEpochChanged", func(e *bufferv1.Event) bool { return e.GetMinLiveEpochChanged() != nil })
	if ev.GetMinLiveEpochChanged().MinLiveEpoch != 2 {
		t.Fatal(ev)
	}
	_, err = b.Keys.RequestKey(b.Ctx(ctx), &bufferv1.RequestKeyRequest{Epoch: 1})
	wantReason(t, err, bufferv1.ErrorReason_ERROR_REASON_EPOCH_NOT_FOUND)
	envs, err := b.Keys.GetEnvelopes(b.Ctx(ctx), &bufferv1.GetEnvelopesRequest{})
	if err != nil {
		t.Fatal(err)
	}
	for _, e := range envs.Envelopes {
		if e.Epoch < 2 {
			t.Fatalf("envelope of collected epoch %d", e.Epoch)
		}
	}
	ld, err := b.Keys.ListDevices(b.Ctx(ctx), &bufferv1.ListDevicesRequest{})
	if err != nil || ld.MinLiveEpoch != 2 {
		t.Fatalf("list devices %v %v", ld, err)
	}
}
