package testclient

import (
	"bytes"
	"context"
	"testing"
	"time"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/pkg/e2e"
)

func TestV12Features(t *testing.T) {
	conn, _ := startServer(t)
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	a, _ := New(conn, "family", "family-password-long", "A")
	if _, err := a.RegisterSigningKey(ctx); err == nil {
		t.Fatal("RegisterSigningKey without a key")
	}
	if err := a.EnableSigning(); err != nil {
		t.Fatal(err)
	}
	resp, err := a.Login(ctx)
	if err != nil {
		t.Fatal(err)
	}
	if resp.ContractRevision != 2 || resp.Limits.MaxPinned != 50 {
		t.Fatalf("login %v", resp)
	}
	for _, d := range resp.Devices {
		if d.DeviceId == a.DeviceID && !bytes.Equal(d.SigningPublicKey, a.SigningPublicKey()) {
			t.Fatal("signing key not registered at login")
		}
	}
	b, _ := New(conn, "family", "family-password-long", "B")
	if _, err := b.Login(ctx); err != nil {
		t.Fatal(err)
	}
	if b.SigningPublicKey() != nil {
		t.Fatal("B has no signing key")
	}
	if _, err := b.PushWith(ctx, bufferv1.ClipKind_CLIP_KIND_TEXT, e2e.MimeText, []byte("x"), PushOptions{Sign: true}); err == nil {
		t.Fatal("Sign without key")
	}
	subB, err := b.Subscribe(ctx, &bufferv1.SubscribeRequest{})
	if err != nil {
		t.Fatal(err)
	}
	defer subB.Close()
	subA, err := a.Subscribe(ctx, &bufferv1.SubscribeRequest{})
	if err != nil {
		t.Fatal(err)
	}
	defer subA.Close()
	if err := b.WaitForKey(ctx, 1); err != nil {
		t.Fatal(err)
	}

	// Signed + sensitive + opaque.
	info, err := a.PushWith(ctx, bufferv1.ClipKind_CLIP_KIND_TEXT, e2e.MimeHTML, []byte("<b>hi</b>"),
		PushOptions{Sign: true, Opaque: true, SensitiveTTL: 60})
	if err != nil {
		t.Fatal(err)
	}
	if !info.Signed || info.Header.Kind != bufferv1.ClipKind_CLIP_KIND_OPAQUE || info.Header.SensitiveTtlSeconds != 60 {
		t.Fatalf("pushed %v", info)
	}
	f, err := b.FetchWith(ctx, info.Header.ClipId, true)
	if err != nil {
		t.Fatal(err)
	}
	if f.Kind != bufferv1.ClipKind_CLIP_KIND_TEXT || f.Mime != e2e.MimeHTML || string(f.Content) != "<b>hi</b>" || f.Signature == nil {
		t.Fatalf("fetched %v %q", f.Kind, f.Content)
	}
	if st, err := b.VerifySignature(ctx, f); err != nil || st != Verified {
		t.Fatalf("status %v %v", st, err)
	}
	// Without the trailer: unverified.
	f, err = b.FetchWith(ctx, info.Header.ClipId, false)
	if err != nil || f.Signature != nil {
		t.Fatal(err)
	}
	if st, _ := b.VerifySignature(ctx, f); st != Unverified || st.String() != "unverified" {
		t.Fatal(st)
	}
	// A 64-byte signature that does not verify: invalid.
	bad, err := a.PushWith(ctx, bufferv1.ClipKind_CLIP_KIND_TEXT, e2e.MimeText, []byte("t"), PushOptions{Signature: make([]byte, 64)})
	if err != nil {
		t.Fatal(err)
	}
	f, _ = b.FetchWith(ctx, bad.Header.ClipId, true)
	if st, _ := b.VerifySignature(ctx, f); st != Invalid || st.String() != "invalid" {
		t.Fatal(st)
	}
	// B signs after registering its key.
	if err := b.EnableSigning(); err != nil {
		t.Fatal(err)
	}
	d, err := b.RegisterSigningKey(ctx)
	if err != nil || !bytes.Equal(d.SigningPublicKey, b.SigningPublicKey()) {
		t.Fatalf("register %v %v", d, err)
	}
	signed, err := b.PushWith(ctx, bufferv1.ClipKind_CLIP_KIND_TEXT, e2e.MimeText, []byte("from b"), PushOptions{Sign: true})
	if err != nil {
		t.Fatal(err)
	}
	f, _ = a.FetchWith(ctx, signed.Header.ClipId, true)
	if st, _ := a.VerifySignature(ctx, f); st != Verified || st.String() != "verified" {
		t.Fatal(st)
	}
	// Fetch (latest) of the plain API still works for signed clips.
	if got, _, err := a.Fetch(ctx, ""); err != nil || string(got) != "from b" {
		t.Fatalf("fetch %q %v", got, err)
	}
	// Pin + history + epochs.
	p, err := a.Pin(ctx, bad.Header.ClipId, true)
	if err != nil || !p.Pinned {
		t.Fatalf("pin %v %v", p, err)
	}
	h, err := a.History(ctx, 0)
	if err != nil || len(h) != 3 {
		t.Fatalf("history %v %v", h, err)
	}
	if _, err := a.Pin(ctx, "nope", true); Reason(err) != bufferv1.ErrorReason_ERROR_REASON_INVALID_ID {
		t.Fatal(err)
	}
	if _, err := a.History(ctx, 0); err != nil {
		t.Fatal(err)
	}
	le, err := a.ListEpochs(ctx)
	if err != nil || le.CurrentEpoch != 1 || le.MinLiveEpoch != 1 || len(le.Epochs) != 1 {
		t.Fatalf("epochs %v %v", le, err)
	}
	// Push errors surface.
	if _, err := a.PushWith(ctx, bufferv1.ClipKind_CLIP_KIND_TEXT, e2e.MimeText, []byte("x"), PushOptions{SensitiveTTL: 5}); Reason(err) != bufferv1.ErrorReason_ERROR_REASON_INVALID_CLIP_HEADER {
		t.Fatal(err)
	}
	if _, err := a.PushWith(ctx, bufferv1.ClipKind_CLIP_KIND_TEXT, e2e.MimeText, nil, PushOptions{Opaque: true}); err == nil {
		t.Fatal("empty opaque content accepted")
	}
}
