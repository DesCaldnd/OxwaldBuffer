package service

import (
	"bytes"
	"io"
	"testing"
	"time"

	"google.golang.org/grpc/codes"
	"google.golang.org/protobuf/proto"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/apierr"
	"buffer/server/pkg/e2e"
)

func fetchAll(t *testing.T, m *member, id string) (*bufferv1.ClipInfo, []e2e.Chunk, error) {
	st, err := m.e.clips.Fetch(m.ctx(), &bufferv1.FetchRequest{ClipId: id})
	if err != nil {
		return nil, nil, err
	}
	var info *bufferv1.ClipInfo
	var chunks []e2e.Chunk
	for {
		r, err := st.Recv()
		if err == io.EOF {
			return info, chunks, nil
		}
		if err != nil {
			return nil, nil, err
		}
		if r.GetInfo() != nil {
			info = r.GetInfo()
		} else {
			c := r.GetChunk()
			chunks = append(chunks, e2e.Chunk{Index: c.Index, IsLast: c.IsLast, Ciphertext: c.Ciphertext})
		}
	}
}

func hdr(h *bufferv1.ClipHeader) e2e.ClipHeader {
	return e2e.ClipHeader{ClipID: h.ClipId, Epoch: h.Epoch, SenderDeviceID: h.SenderDeviceId, Kind: uint32(h.Kind), Mime: h.Mime,
		PlaintextSize: h.PlaintextSize, ChunkSize: h.ChunkSize, ChunkCount: h.ChunkCount, NoncePrefix: h.NoncePrefix,
		CreatedAtSeconds: h.CreatedAt.Seconds, CreatedAtNanos: h.CreatedAt.Nanos}
}

func TestPushFetchRoundTrip(t *testing.T) {
	e := newEnv(t, "")
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	sa := a.subscribe(&bufferv1.SubscribeRequest{})
	sa.next(t)
	plain := bytes.Repeat([]byte("0123456789"), 1024) // 10240 bytes, chunks of 4096
	h, msgs := a.clipMsgs(1, bufferv1.ClipKind_CLIP_KIND_IMAGE, "image/png", plain, MinChunkSize)
	resp, err := a.pushMsgs(msgs)
	if err != nil {
		t.Fatal(err)
	}
	if !proto.Equal(resp.Clip.Header, h) || resp.Clip.SenderDisplayName != "A" || resp.Clip.CiphertextSize != 10240+3*16 ||
		resp.Clip.SenderPlatform != bufferv1.Platform_PLATFORM_LINUX || resp.Clip.ReceivedAt == nil {
		t.Fatalf("push resp %v", resp)
	}
	ev := sa.next(t)
	if !proto.Equal(ev.GetClipAdded().GetClip().GetHeader(), h) {
		t.Fatalf("ClipAdded %v", ev)
	}
	for _, id := range []string{"", h.ClipId} {
		info, chunks, err := fetchAll(t, a, id)
		if err != nil {
			t.Fatal(err)
		}
		if !proto.Equal(info.Header, h) || len(chunks) != 3 {
			t.Fatalf("fetch %v %d", info, len(chunks))
		}
		got, err := e2e.DecryptClip(a.keys[1], "family", hdr(info.Header), chunks)
		if err != nil || !bytes.Equal(got, plain) {
			t.Fatalf("decrypt %v", err)
		}
	}
	a.pushText("second")
	hist, err := e.clips.ListHistory(a.ctx(), &bufferv1.ListHistoryRequest{})
	if err != nil || len(hist.Clips) != 2 || hist.Clips[1].Header.ClipId != h.ClipId {
		t.Fatalf("history %v %v", hist, err)
	}
	hist, _ = e.clips.ListHistory(a.ctx(), &bufferv1.ListHistoryRequest{Limit: 1})
	if len(hist.Clips) != 1 || hist.Clips[0].Header.ClipId == h.ClipId {
		t.Fatal("limit / order")
	}
	if _, err := e.clips.DeleteClip(a.ctx(), &bufferv1.DeleteClipRequest{ClipId: h.ClipId}); err != nil {
		t.Fatal(err)
	}
	ev = sa.waitFor(t, "ClipDeleted", func(ev *bufferv1.Event) bool { return ev.GetClipDeleted() != nil })
	cd := ev.GetClipDeleted()
	if cd.ClipId != h.ClipId || cd.Reason != bufferv1.ClipDeletedReason_CLIP_DELETED_REASON_USER || cd.DeletedByDeviceId != a.id {
		t.Fatal(cd)
	}
	_, err = e.clips.DeleteClip(a.ctx(), &bufferv1.DeleteClipRequest{ClipId: h.ClipId})
	expectErr(t, err, codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_CLIP_NOT_FOUND)
	_, err = e.clips.DeleteClip(a.ctx(), &bufferv1.DeleteClipRequest{ClipId: "x"})
	expectErr(t, err, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_ID)
	_, _, err = fetchAll(t, a, h.ClipId)
	expectErr(t, err, codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_CLIP_NOT_FOUND)
	_, _, err = fetchAll(t, a, "x")
	expectErr(t, err, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_ID)
}

func TestFetchEmpty(t *testing.T) {
	e := newEnv(t, "")
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	_, _, err := fetchAll(t, a, "")
	expectErr(t, err, codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_CLIP_NOT_FOUND)
}

func TestHistoryEviction(t *testing.T) {
	e := newEnv(t, configJSON(`"limits":{"history_size":2,"login_attempts_per_minute":100}`, "family", familyPW))
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	sa := a.subscribe(&bufferv1.SubscribeRequest{})
	sa.next(t)
	first := a.pushText("1").Clip.Header.ClipId
	a.pushText("2")
	a.pushText("3")
	ev := sa.waitFor(t, "evicted", func(ev *bufferv1.Event) bool { return ev.GetClipDeleted() != nil })
	if ev.GetClipDeleted().ClipId != first || ev.GetClipDeleted().Reason != bufferv1.ClipDeletedReason_CLIP_DELETED_REASON_EVICTED {
		t.Fatal(ev)
	}
	hist, _ := e.clips.ListHistory(a.ctx(), &bufferv1.ListHistoryRequest{})
	if len(hist.Clips) != 2 {
		t.Fatal(len(hist.Clips))
	}
}

func TestPushHeaderErrors(t *testing.T) {
	e := newEnv(t, configJSON(`"limits":{"max_text_kb":1,"max_clip_mb":1,"login_attempts_per_minute":100}`, "family", familyPW))
	a := e.member("family", familyPW, "A")
	a.login()
	// No epoch yet.
	_, msgs := a.clipMsgs(1, bufferv1.ClipKind_CLIP_KIND_TEXT, e2e.MimeText, []byte("x"), 1024)
	_, err := a.pushMsgs(msgs)
	expectErr(t, err, codes.FailedPrecondition, bufferv1.ErrorReason_ERROR_REASON_NO_EPOCH)
	a.bootstrap()
	b := e.member("family", familyPW, "B")
	b.login()
	type tc struct {
		name   string
		mut    func(h *bufferv1.ClipHeader)
		code   codes.Code
		reason bufferv1.ErrorReason
		field  string
	}
	hdrErr := bufferv1.ErrorReason_ERROR_REASON_INVALID_CLIP_HEADER
	cases := []tc{
		{"id", func(h *bufferv1.ClipHeader) { h.ClipId = "x" }, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_ID, "clip_id"},
		{"sender", func(h *bufferv1.ClipHeader) { h.SenderDeviceId = b.id }, codes.PermissionDenied, bufferv1.ErrorReason_ERROR_REASON_SENDER_MISMATCH, ""},
		{"kind", func(h *bufferv1.ClipHeader) { h.Kind = 0 }, codes.InvalidArgument, hdrErr, "kind"},
		{"mime", func(h *bufferv1.ClipHeader) { h.Mime = "image/png" }, codes.InvalidArgument, hdrErr, "mime"},
		{"size0", func(h *bufferv1.ClipHeader) { h.PlaintextSize = 0 }, codes.InvalidArgument, hdrErr, "plaintext_size"},
		{"too large", func(h *bufferv1.ClipHeader) { h.PlaintextSize = 1025; h.ChunkCount = 2 }, codes.ResourceExhausted, bufferv1.ErrorReason_ERROR_REASON_CLIP_TOO_LARGE, ""},
		{"chunk0", func(h *bufferv1.ClipHeader) { h.ChunkSize = 0 }, codes.InvalidArgument, hdrErr, "chunk_size"},
		{"chunkbig", func(h *bufferv1.ClipHeader) { h.ChunkSize = 1<<20 + 1 }, codes.InvalidArgument, hdrErr, "chunk_size"},
		{"chunk tiny", func(h *bufferv1.ClipHeader) { h.PlaintextSize, h.ChunkSize, h.ChunkCount = 1000, 1, 1000 }, codes.InvalidArgument, hdrErr, "chunk_size"},
		{"chunk small", func(h *bufferv1.ClipHeader) { h.PlaintextSize, h.ChunkSize, h.ChunkCount = 1024, MinChunkSize/8, 2 }, codes.InvalidArgument, hdrErr, "chunk_size"},
		{"count", func(h *bufferv1.ClipHeader) { h.ChunkCount = 2 }, codes.InvalidArgument, hdrErr, "chunk_count"},
		{"nonce", func(h *bufferv1.ClipHeader) { h.NoncePrefix = h.NoncePrefix[:7] }, codes.InvalidArgument, hdrErr, "nonce_prefix"},
		{"created", func(h *bufferv1.ClipHeader) { h.CreatedAt = nil }, codes.InvalidArgument, hdrErr, "created_at"},
		{"nanos", func(h *bufferv1.ClipHeader) { h.CreatedAt.Nanos = -1 }, codes.InvalidArgument, hdrErr, "created_at"},
		{"stale", func(h *bufferv1.ClipHeader) { h.Epoch = 7 }, codes.FailedPrecondition, bufferv1.ErrorReason_ERROR_REASON_STALE_EPOCH, ""},
	}
	for _, c := range cases {
		_, msgs := a.clipMsgs(1, bufferv1.ClipKind_CLIP_KIND_TEXT, e2e.MimeText, []byte("hello"), 1024)
		c.mut(msgs[0].GetHeader())
		_, err := a.pushMsgs(msgs)
		expectErr(t, err, c.code, c.reason)
		if c.field != "" && apierr.MetadataOf(err)["field"] != c.field {
			t.Errorf("%s: field %v", c.name, apierr.MetadataOf(err))
		}
	}
	// Image limit and metadata.
	_, msgs = a.clipMsgs(1, bufferv1.ClipKind_CLIP_KIND_IMAGE, "image/gif", make([]byte, 1<<20+1), 1<<20)
	_, err = a.pushMsgs(msgs[:1])
	expectErr(t, err, codes.ResourceExhausted, bufferv1.ErrorReason_ERROR_REASON_CLIP_TOO_LARGE)
	if md := apierr.MetadataOf(err); md["kind"] != "image" || md["max_bytes"] != "1048576" {
		t.Fatal(md)
	}
	// Chunk first.
	_, err = a.pushMsgs(msgs[1:2])
	expectErr(t, err, codes.InvalidArgument, hdrErr)
	// Empty stream.
	_, err = a.pushMsgs(nil)
	expectErr(t, err, codes.InvalidArgument, hdrErr)
	// Duplicate id.
	h, msgs := a.clipMsgs(1, bufferv1.ClipKind_CLIP_KIND_TEXT, e2e.MimeText, []byte("dup"), 1024)
	if _, err := a.pushMsgs(msgs); err != nil {
		t.Fatal(err)
	}
	_, msgs2 := a.clipMsgs(1, bufferv1.ClipKind_CLIP_KIND_TEXT, e2e.MimeText, []byte("dup"), 1024)
	msgs2[0].GetHeader().ClipId = h.ClipId
	_, err = a.pushMsgs(msgs2)
	expectErr(t, err, codes.AlreadyExists, bufferv1.ErrorReason_ERROR_REASON_CLIP_ALREADY_EXISTS)
}

func TestPushChunkErrors(t *testing.T) {
	e := newEnv(t, "")
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	seq := bufferv1.ErrorReason_ERROR_REASON_INVALID_CHUNK_SEQUENCE
	mk := func() []*bufferv1.PushRequest {
		_, msgs := a.clipMsgs(1, bufferv1.ClipKind_CLIP_KIND_TEXT, e2e.MimeText, bytes.Repeat([]byte{'a'}, 2*MinChunkSize+25), MinChunkSize)
		return msgs // header + 3 chunks
	}
	cases := map[string]func([]*bufferv1.PushRequest) []*bufferv1.PushRequest{
		"missing chunk": func(m []*bufferv1.PushRequest) []*bufferv1.PushRequest { return m[:3] },
		"order": func(m []*bufferv1.PushRequest) []*bufferv1.PushRequest {
			return []*bufferv1.PushRequest{m[0], m[2], m[1], m[3]}
		},
		"is_last": func(m []*bufferv1.PushRequest) []*bufferv1.PushRequest {
			m[1].GetChunk().IsLast = true
			return m
		},
		"length": func(m []*bufferv1.PushRequest) []*bufferv1.PushRequest {
			m[3].GetChunk().Ciphertext = m[3].GetChunk().Ciphertext[1:]
			return m
		},
		"extra":         func(m []*bufferv1.PushRequest) []*bufferv1.PushRequest { return append(m, m[3]) },
		"second header": func(m []*bufferv1.PushRequest) []*bufferv1.PushRequest { return append(m[:2], m[0]) },
	}
	for name, f := range cases {
		_, err := a.pushMsgs(f(mk()))
		if err == nil {
			t.Fatalf("%s: expected error", name)
		}
		expectErr(t, err, codes.InvalidArgument, seq)
	}
	hist, _ := e.clips.ListHistory(a.ctx(), &bufferv1.ListHistoryRequest{})
	if len(hist.Clips) != 0 {
		t.Fatal("failed pushes stored clips")
	}
}

func TestPushIdleTimeout(t *testing.T) {
	e := newEnv(t, "", func(o *Options) { o.PushIdleTimeout = 100 * time.Millisecond })
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	_, msgs := a.clipMsgs(1, bufferv1.ClipKind_CLIP_KIND_TEXT, e2e.MimeText, []byte("x"), 10)
	st, err := e.clips.Push(a.ctx())
	if err != nil {
		t.Fatal(err)
	}
	st.Send(msgs[0])
	time.Sleep(300 * time.Millisecond)
	_, err = st.CloseAndRecv()
	expectErr(t, err, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_CHUNK_SEQUENCE)
}

func TestPushStaleAfterRotation(t *testing.T) {
	e := newEnv(t, "")
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	_, msgs := a.clipMsgs(1, bufferv1.ClipKind_CLIP_KIND_TEXT, e2e.MimeText, []byte("x"), 10)
	st, _ := e.clips.Push(a.ctx())
	st.Send(msgs[0])
	st.Send(msgs[1])
	time.Sleep(50 * time.Millisecond)
	if _, err := e.keys.CreateEpoch(a.ctx(), &bufferv1.CreateEpochRequest{Epoch: 2}); err != nil {
		t.Fatal(err)
	}
	_, err := st.CloseAndRecv()
	expectErr(t, err, codes.FailedPrecondition, bufferv1.ErrorReason_ERROR_REASON_STALE_EPOCH)
	if apierr.MetadataOf(err)["current_epoch"] != "2" {
		t.Fatal("current_epoch")
	}
}
