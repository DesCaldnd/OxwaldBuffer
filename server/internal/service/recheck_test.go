package service

import (
	"bytes"
	"context"
	"testing"
	"time"

	"google.golang.org/grpc"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/metadata"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/pkg/e2e"
)

// A device revoked while its push/upload is in flight must not commit it.
func TestRevokedDuringPushAndUpload(t *testing.T) {
	e := newEnv(t, "")
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	type tc struct {
		name  string
		start func(b *member) (send func(), finish func() error)
	}
	cases := []tc{
		{"push", func(b *member) (func(), func() error) {
			_, msgs := b.clipMsgs(1, bufferv1.ClipKind_CLIP_KIND_TEXT, e2e.MimeText, bytes.Repeat([]byte{'b'}, 2*MinChunkSize), MinChunkSize)
			st, err := e.clips.Push(b.ctx())
			if err != nil {
				t.Fatal(err)
			}
			st.Send(msgs[0])
			st.Send(msgs[1])
			return func() { st.Send(msgs[2]) }, func() error { _, err := st.CloseAndRecv(); return err }
		}},
		{"upload", func(b *member) (func(), func() error) {
			_, msgs := b.fileMsgs(1, "f", randBytes(2*MinChunkSize), MinChunkSize)
			st, err := e.files.Upload(b.ctx())
			if err != nil {
				t.Fatal(err)
			}
			st.Send(msgs[0])
			st.Send(msgs[1])
			return func() { st.Send(msgs[2]) }, func() error { _, err := st.CloseAndRecv(); return err }
		}},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			b := e.member("family", familyPW, "B")
			b.login()
			b.keys = a.keys
			send, finish := c.start(b)
			time.Sleep(50 * time.Millisecond) // header accepted
			if _, err := e.keys.RevokeDevice(a.ctx(), &bufferv1.RevokeDeviceRequest{DeviceId: b.id}); err != nil {
				t.Fatal(err)
			}
			send()
			expectErr(t, finish(), codes.PermissionDenied, bufferv1.ErrorReason_ERROR_REASON_DEVICE_REVOKED)
		})
	}
	hist, _ := e.clips.ListHistory(a.ctx(), &bufferv1.ListHistoryRequest{})
	if len(hist.Clips) != 0 {
		t.Fatal("revoked device's clip stored")
	}
	if r := a.mustList(); len(r.Files) != 0 {
		t.Fatal("revoked device's file stored")
	}
	if ids, _ := e.blobs.List("family"); len(ids) != 0 {
		t.Fatalf("blobs left %v", ids)
	}
	a.waitUsed(0)
}

// An upload spanning a key rotation is rejected at commit like a push.
func TestUploadStaleAfterRotation(t *testing.T) {
	e := newEnv(t, "")
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	_, msgs := a.fileMsgs(1, "f", randBytes(2*MinChunkSize), MinChunkSize)
	st, _ := e.files.Upload(a.ctx())
	st.Send(msgs[0])
	st.Send(msgs[1])
	time.Sleep(50 * time.Millisecond)
	if _, err := e.keys.CreateEpoch(a.ctx(), &bufferv1.CreateEpochRequest{Epoch: 2}); err != nil {
		t.Fatal(err)
	}
	st.Send(msgs[2])
	_, err := st.CloseAndRecv()
	expectErr(t, err, codes.FailedPrecondition, bufferv1.ErrorReason_ERROR_REASON_STALE_EPOCH)
	if ids, _ := e.blobs.List("family"); len(ids) != 0 {
		t.Fatalf("blobs left %v", ids)
	}
}

type fakeSubscribeStream struct {
	grpc.ServerStream
	ctx  context.Context
	sent []*bufferv1.Event
}

func (f *fakeSubscribeStream) Context() context.Context { return f.ctx }
func (f *fakeSubscribeStream) Send(ev *bufferv1.Event) error {
	f.sent = append(f.sent, ev)
	return nil
}

// A revocation between authentication and hub registration (which closes
// only registered streams) must still end the Subscribe.
func TestSubscribeRevokedAfterAuth(t *testing.T) {
	e := newEnv(t, "")
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	b := e.member("family", familyPW, "B")
	b.login()
	in := metadata.NewIncomingContext(ctxT(t), metadata.Pairs("authorization", "Bearer "+b.tokens.AccessToken))
	p, err := e.srv.Authenticate(in)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := e.keys.RevokeDevice(a.ctx(), &bufferv1.RevokeDeviceRequest{DeviceId: b.id}); err != nil {
		t.Fatal(err)
	}
	fs := &fakeSubscribeStream{ctx: WithPrincipal(in, p)}
	err = (&EventService{s: e.srv}).Subscribe(&bufferv1.SubscribeRequest{}, fs)
	expectErr(t, err, codes.PermissionDenied, bufferv1.ErrorReason_ERROR_REASON_DEVICE_REVOKED)
	if len(fs.sent) != 0 {
		t.Fatalf("sent %v", fs.sent)
	}
}
