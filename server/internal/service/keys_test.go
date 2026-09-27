package service

import (
	"bytes"
	"testing"

	"google.golang.org/grpc/codes"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/apierr"
)

func TestKeyExchangeFlow(t *testing.T) {
	e := newEnv(t, "")
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	sa := a.subscribe(&bufferv1.SubscribeRequest{})
	sa.next(t)
	b := e.member("family", familyPW, "B")
	b.login()
	sb := b.subscribe(&bufferv1.SubscribeRequest{})
	w := sb.next(t).GetWelcome()
	if w == nil || w.CurrentEpoch != 1 {
		t.Fatalf("welcome %v", w)
	}
	// A serves B after KeyRequested.
	kr := sa.waitFor(t, "KeyRequested", func(ev *bufferv1.Event) bool { return ev.GetKeyRequested() != nil }).GetKeyRequested()
	if kr.Device.DeviceId != b.id {
		t.Fatal(kr)
	}
	resp, err := e.keys.SubmitEnvelopes(a.ctx(), &bufferv1.SubmitEnvelopesRequest{Envelopes: []*bufferv1.KeyEnvelope{a.wrapFor(b, 1)}})
	if err != nil || resp.Stored != 1 {
		t.Fatalf("submit %v %v", resp, err)
	}
	ev := sb.waitFor(t, "EnvelopeAvailable", func(ev *bufferv1.Event) bool { return ev.GetEnvelopeAvailable() != nil })
	ke := ev.GetEnvelopeAvailable().Envelope
	if !bytes.Equal(ke.SenderPublicKey, a.pub()) || ke.CreatedAt == nil {
		t.Fatal(ke)
	}
	b.unwrap(ke)
	if !bytes.Equal(b.keys[1], a.keys[1]) {
		t.Fatal("key mismatch")
	}
	got, err := e.keys.GetEnvelopes(b.ctx(), &bufferv1.GetEnvelopesRequest{})
	if err != nil || len(got.Envelopes) != 1 {
		t.Fatalf("get %v %v", got, err)
	}
	ld, _ := e.keys.ListDevices(a.ctx(), &bufferv1.ListDevicesRequest{})
	for _, d := range ld.Devices {
		if d.KeyEpoch != 1 || !d.Online {
			t.Fatalf("device %v", d)
		}
	}
	if ld.CurrentEpoch != 1 || ld.CurrentEpochInfo.CreatedByDeviceId != a.id || ld.CurrentEpochInfo.Reason != bufferv1.EpochReason_EPOCH_REASON_INITIAL {
		t.Fatal(ld)
	}
	// Rotation with envelopes: EpochRotated to all, EnvelopeAvailable to B.
	a.keys[2] = bytes.Repeat([]byte{9}, 32)
	cr, err := e.keys.CreateEpoch(a.ctx(), &bufferv1.CreateEpochRequest{Epoch: 2, Reason: bufferv1.EpochReason_EPOCH_REASON_MANUAL,
		Envelopes: []*bufferv1.KeyEnvelope{a.wrapFor(b, 2)}})
	if err != nil || cr.Epoch.Epoch != 2 {
		t.Fatalf("create %v %v", cr, err)
	}
	sb.waitFor(t, "EpochRotated", func(ev *bufferv1.Event) bool { return ev.GetEpochRotated().GetEpoch().GetEpoch() == 2 })
	b.unwrap(sb.waitFor(t, "env2", func(ev *bufferv1.Event) bool { return ev.GetEnvelopeAvailable() != nil }).GetEnvelopeAvailable().Envelope)
	got, _ = e.keys.GetEnvelopes(b.ctx(), &bufferv1.GetEnvelopesRequest{MinEpoch: 2})
	if len(got.Envelopes) != 1 || got.Envelopes[0].Epoch != 2 {
		t.Fatal(got)
	}
}

func TestCreateEpochErrors(t *testing.T) {
	e := newEnv(t, "")
	a := e.member("family", familyPW, "A")
	a.login()
	b := e.member("family", familyPW, "B")
	b.login()
	a.keys[1] = bytes.Repeat([]byte{1}, 32)
	_, err := e.keys.CreateEpoch(a.ctx(), &bufferv1.CreateEpochRequest{Epoch: 2})
	expectErr(t, err, codes.FailedPrecondition, bufferv1.ErrorReason_ERROR_REASON_EPOCH_NOT_NEXT)
	if apierr.MetadataOf(err)["current_epoch"] != "0" {
		t.Fatal("current_epoch")
	}
	good := func() *bufferv1.KeyEnvelope { return a.wrapFor(b, 1) }
	cases := []struct {
		name   string
		mut    func(*bufferv1.KeyEnvelope)
		code   codes.Code
		reason bufferv1.ErrorReason
	}{
		{"epoch", func(k *bufferv1.KeyEnvelope) { k.Epoch = 3 }, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_ENVELOPE},
		{"sender", func(k *bufferv1.KeyEnvelope) { k.SenderDeviceId = b.id }, codes.PermissionDenied, bufferv1.ErrorReason_ERROR_REASON_SENDER_MISMATCH},
		{"salt", func(k *bufferv1.KeyEnvelope) { k.HkdfSalt = k.HkdfSalt[:5] }, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_ENVELOPE},
		{"nonce", func(k *bufferv1.KeyEnvelope) { k.Nonce = nil }, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_ENVELOPE},
		{"ct", func(k *bufferv1.KeyEnvelope) { k.Ciphertext = k.Ciphertext[:47] }, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_ENVELOPE},
		{"recipient id", func(k *bufferv1.KeyEnvelope) { k.RecipientDeviceId = "x" }, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_ENVELOPE},
		{"recipient", func(k *bufferv1.KeyEnvelope) { k.RecipientDeviceId = newUUIDv7() }, codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_DEVICE_NOT_FOUND},
	}
	for _, c := range cases {
		k := good()
		c.mut(k)
		_, err := e.keys.CreateEpoch(a.ctx(), &bufferv1.CreateEpochRequest{Epoch: 1, Envelopes: []*bufferv1.KeyEnvelope{k}})
		expectErr(t, err, c.code, c.reason)
	}
	if _, err := e.keys.CreateEpoch(a.ctx(), &bufferv1.CreateEpochRequest{Epoch: 1}); err != nil {
		t.Fatal(err)
	}
	_, err = e.keys.CreateEpoch(b.ctx(), &bufferv1.CreateEpochRequest{Epoch: 1})
	expectErr(t, err, codes.AlreadyExists, bufferv1.ErrorReason_ERROR_REASON_EPOCH_ALREADY_EXISTS)
	if apierr.MetadataOf(err)["current_epoch"] != "1" {
		t.Fatal("current_epoch")
	}
	// Revoked recipient is invalid.
	c := e.member("family", familyPW, "C")
	c.login()
	e.keys.RevokeDevice(a.ctx(), &bufferv1.RevokeDeviceRequest{DeviceId: c.id})
	_, err = e.keys.SubmitEnvelopes(a.ctx(), &bufferv1.SubmitEnvelopesRequest{Envelopes: []*bufferv1.KeyEnvelope{a.wrapFor(c, 1)}})
	expectErr(t, err, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_ENVELOPE)
}

func TestCreateEpochKeyRequestedForSkipped(t *testing.T) {
	e := newEnv(t, "")
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	b := e.member("family", familyPW, "B")
	b.login()
	sa := a.subscribe(&bufferv1.SubscribeRequest{})
	sa.next(t)
	a.keys[2] = bytes.Repeat([]byte{2}, 32)
	if _, err := e.keys.CreateEpoch(a.ctx(), &bufferv1.CreateEpochRequest{Epoch: 2}); err != nil {
		t.Fatal(err)
	}
	// B got no envelope: server asks on its behalf (A itself is excluded only as subject).
	ev := sa.waitFor(t, "KeyRequested", func(ev *bufferv1.Event) bool { return ev.GetKeyRequested() != nil })
	if ev.GetKeyRequested().Device.DeviceId != b.id || ev.GetKeyRequested().Epoch != 2 {
		t.Fatal(ev)
	}
}

func TestSubmitEnvelopesErrors(t *testing.T) {
	e := newEnv(t, "")
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	b := e.member("family", familyPW, "B")
	b.login()
	a.keys[5] = a.keys[1]
	_, err := e.keys.SubmitEnvelopes(a.ctx(), &bufferv1.SubmitEnvelopesRequest{Envelopes: []*bufferv1.KeyEnvelope{a.wrapFor(b, 5)}})
	expectErr(t, err, codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_EPOCH_NOT_FOUND)
	k := a.wrapFor(b, 1)
	k.SenderDeviceId = b.id
	_, err = e.keys.SubmitEnvelopes(a.ctx(), &bufferv1.SubmitEnvelopesRequest{Envelopes: []*bufferv1.KeyEnvelope{k}})
	expectErr(t, err, codes.PermissionDenied, bufferv1.ErrorReason_ERROR_REASON_SENDER_MISMATCH)
	r, err := e.keys.SubmitEnvelopes(a.ctx(), &bufferv1.SubmitEnvelopesRequest{})
	if err != nil || r.Stored != 0 {
		t.Fatal(err)
	}
}

func TestRequestKey(t *testing.T) {
	e := newEnv(t, "")
	a := e.member("family", familyPW, "A")
	a.login()
	_, err := e.keys.RequestKey(a.ctx(), &bufferv1.RequestKeyRequest{})
	expectErr(t, err, codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_EPOCH_NOT_FOUND)
	a.bootstrap()
	sa := a.subscribe(&bufferv1.SubscribeRequest{})
	sa.next(t)
	b := e.member("family", familyPW, "B")
	b.login()
	r, err := e.keys.RequestKey(b.ctx(), &bufferv1.RequestKeyRequest{})
	if err != nil || r.OnlineDevices != 1 {
		t.Fatalf("%v %v", r, err)
	}
	_, err = e.keys.RequestKey(b.ctx(), &bufferv1.RequestKeyRequest{Epoch: 9})
	expectErr(t, err, codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_EPOCH_NOT_FOUND)
	for i := 0; i < RequestKeyPerMinute; i++ {
		_, err = e.keys.RequestKey(b.ctx(), &bufferv1.RequestKeyRequest{Epoch: 1})
	}
	expectErr(t, err, codes.ResourceExhausted, bufferv1.ErrorReason_ERROR_REASON_RATE_LIMITED)
}

func TestRevokeAndRename(t *testing.T) {
	e := newEnv(t, "")
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	b := e.member("family", familyPW, "B")
	b.login()
	sb := b.subscribe(&bufferv1.SubscribeRequest{})
	sb.next(t)
	sa := a.subscribe(&bufferv1.SubscribeRequest{})
	sa.next(t)
	_, err := e.keys.RevokeDevice(a.ctx(), &bufferv1.RevokeDeviceRequest{DeviceId: a.id})
	expectErr(t, err, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_CANNOT_REVOKE_SELF)
	_, err = e.keys.RevokeDevice(a.ctx(), &bufferv1.RevokeDeviceRequest{DeviceId: "bad"})
	expectErr(t, err, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_ID)
	_, err = e.keys.RevokeDevice(a.ctx(), &bufferv1.RevokeDeviceRequest{DeviceId: newUUIDv7()})
	expectErr(t, err, codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_DEVICE_NOT_FOUND)

	rn, err := e.keys.RenameDevice(a.ctx(), &bufferv1.RenameDeviceRequest{DeviceId: b.id, DisplayName: " Phone "})
	if err != nil || rn.Device.DisplayName != "Phone" {
		t.Fatalf("%v %v", rn, err)
	}
	sb.waitFor(t, "DeviceUpdated", func(ev *bufferv1.Event) bool { return ev.GetDeviceUpdated() != nil })
	_, err = e.keys.RenameDevice(a.ctx(), &bufferv1.RenameDeviceRequest{DeviceId: b.id, DisplayName: "a\x01"})
	expectErr(t, err, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_DISPLAY_NAME)
	_, err = e.keys.RenameDevice(a.ctx(), &bufferv1.RenameDeviceRequest{DeviceId: "x", DisplayName: "n"})
	expectErr(t, err, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_ID)
	_, err = e.keys.RenameDevice(a.ctx(), &bufferv1.RenameDeviceRequest{DeviceId: newUUIDv7(), DisplayName: "n"})
	expectErr(t, err, codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_DEVICE_NOT_FOUND)

	r, err := e.keys.RevokeDevice(a.ctx(), &bufferv1.RevokeDeviceRequest{DeviceId: b.id})
	if err != nil || !r.RotationRequired {
		t.Fatal(err)
	}
	evs := sb.closedWith(t, codes.PermissionDenied, bufferv1.ErrorReason_ERROR_REASON_DEVICE_REVOKED)
	if len(evs) == 0 || evs[len(evs)-1].GetDeviceRevoked().GetDeviceId() != b.id {
		t.Fatalf("revoked device must see DeviceRevoked first: %v", evs)
	}
	sa.waitFor(t, "DeviceRevoked", func(ev *bufferv1.Event) bool { return ev.GetDeviceRevoked() != nil })
	// Idempotent.
	if _, err := e.keys.RevokeDevice(a.ctx(), &bufferv1.RevokeDeviceRequest{DeviceId: b.id}); err != nil {
		t.Fatal(err)
	}
	_, err = e.keys.RenameDevice(a.ctx(), &bufferv1.RenameDeviceRequest{DeviceId: b.id, DisplayName: "n"})
	expectErr(t, err, codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_DEVICE_NOT_FOUND)
	_, err = e.keys.ListDevices(b.ctx(), &bufferv1.ListDevicesRequest{})
	expectErr(t, err, codes.PermissionDenied, bufferv1.ErrorReason_ERROR_REASON_DEVICE_REVOKED)
	ld, _ := e.keys.ListDevices(a.ctx(), &bufferv1.ListDevicesRequest{IncludeRevoked: true})
	if len(ld.Devices) != 2 || !ld.RotationRequired {
		t.Fatal(ld)
	}
	// Rotation clears rotation_required.
	a.keys[2] = bytes.Repeat([]byte{2}, 32)
	e.keys.CreateEpoch(a.ctx(), &bufferv1.CreateEpochRequest{Epoch: 2, Reason: bufferv1.EpochReason_EPOCH_REASON_DEVICE_REVOKED})
	ld, _ = e.keys.ListDevices(a.ctx(), &bufferv1.ListDevicesRequest{})
	if ld.RotationRequired || len(ld.Devices) != 1 {
		t.Fatal(ld)
	}
}
