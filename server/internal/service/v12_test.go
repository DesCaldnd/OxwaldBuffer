package service

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"fmt"
	"io"
	"testing"
	"time"

	"google.golang.org/grpc/codes"
	"google.golang.org/protobuf/proto"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/apierr"
	"buffer/server/internal/store"
	"buffer/server/pkg/e2e"
)

// Contract v1.2 service tests (pinning, sensitive/opaque/signed clips,
// signing keys, per-namespace settings, min_live_epoch).

// v12Config builds a config with the family and work namespaces; famExtra /
// workExtra are extra members of the namespace objects.
func v12Config(global, famExtra, workExtra string) string {
	ns := func(name, pw, extra string) string {
		if extra != "" {
			extra = "," + extra
		}
		return fmt.Sprintf(`{"name":%q,"password_hash":%q%s}`, name, hashFor(pw), extra)
	}
	if global != "" {
		global += ","
	}
	return `{` + global + `"namespaces":[` + ns("family", familyPW, famExtra) + `,` + ns("work", workPW, workExtra) + `]}`
}

// sensitiveMsgs builds Push messages for a clip with a sensitive TTL (part of
// the AAD, spec §8.2).
func (m *member) sensitiveMsgs(epoch uint32, kind bufferv1.ClipKind, mime string, plain []byte, ttl uint32) (*bufferv1.ClipHeader, []e2e.Chunk, []*bufferv1.PushRequest) {
	m.t.Helper()
	now := time.Now()
	h, err := e2e.NewClipHeader(rand.Reader, newUUIDv7(), epoch, m.id, uint32(kind), mime, uint64(len(plain)), e2e.DefaultChunkSize, now.Unix(), int32(now.Nanosecond()))
	if err != nil {
		m.t.Fatal(err)
	}
	h.SensitiveTTLSeconds = ttl
	key := m.keys[epoch]
	if key == nil {
		key = make([]byte, 32)
	}
	chunks, err := e2e.EncryptClip(key, m.ns, h, plain)
	if err != nil {
		m.t.Fatal(err)
	}
	ph := &bufferv1.ClipHeader{ClipId: h.ClipID, Epoch: h.Epoch, SenderDeviceId: h.SenderDeviceID, Kind: kind, Mime: mime,
		PlaintextSize: h.PlaintextSize, ChunkSize: h.ChunkSize, ChunkCount: h.ChunkCount, NoncePrefix: h.NoncePrefix,
		CreatedAt: ts(time.Unix(h.CreatedAtSeconds, int64(h.CreatedAtNanos))), SensitiveTtlSeconds: ttl}
	msgs := []*bufferv1.PushRequest{{Msg: &bufferv1.PushRequest_Header{Header: ph}}}
	for _, c := range chunks {
		msgs = append(msgs, &bufferv1.PushRequest{Msg: &bufferv1.PushRequest_Chunk{Chunk: &bufferv1.EncryptedChunk{Index: c.Index, IsLast: c.IsLast, Ciphertext: c.Ciphertext}}})
	}
	return ph, chunks, msgs
}

func sigMsg(sig []byte) *bufferv1.PushRequest {
	return &bufferv1.PushRequest{Msg: &bufferv1.PushRequest_Signature{Signature: &bufferv1.ContentSignature{Signature: sig}}}
}

// fetchSig fetches a clip and returns info, chunks and the trailer (nil if none).
func fetchSig(t *testing.T, m *member, id string, include bool) (*bufferv1.ClipInfo, []e2e.Chunk, []byte, error) {
	st, err := m.e.clips.Fetch(m.ctx(), &bufferv1.FetchRequest{ClipId: id, IncludeSignature: include})
	if err != nil {
		return nil, nil, nil, err
	}
	var info *bufferv1.ClipInfo
	var chunks []e2e.Chunk
	var sig []byte
	for {
		r, err := st.Recv()
		if err == io.EOF {
			return info, chunks, sig, nil
		}
		if err != nil {
			return nil, nil, nil, err
		}
		switch {
		case r.GetInfo() != nil:
			info = r.GetInfo()
		case r.GetChunk() != nil:
			if sig != nil {
				t.Fatal("chunk after signature")
			}
			c := r.GetChunk()
			chunks = append(chunks, e2e.Chunk{Index: c.Index, IsLast: c.IsLast, Ciphertext: c.Ciphertext})
		default:
			sig = r.GetSignature().Signature
		}
	}
}

func (m *member) pin(id string, pinned bool) (*bufferv1.ClipInfo, error) {
	resp, err := m.e.clips.PinClip(m.ctx(), &bufferv1.PinClipRequest{ClipId: id, Pinned: pinned})
	if err != nil {
		return nil, err
	}
	return resp.Clip, nil
}

func (m *member) mustPin(id string, pinned bool) *bufferv1.ClipInfo {
	m.t.Helper()
	c, err := m.pin(id, pinned)
	if err != nil {
		m.t.Fatal(err)
	}
	return c
}

func historyIDs(t *testing.T, m *member, limit uint32) []string {
	t.Helper()
	h, err := m.e.clips.ListHistory(m.ctx(), &bufferv1.ListHistoryRequest{Limit: limit})
	if err != nil {
		t.Fatal(err)
	}
	var out []string
	for _, c := range h.Clips {
		out = append(out, c.Header.ClipId)
	}
	return out
}

func isClipAdded(ev *bufferv1.Event) bool { return ev.GetClipAdded() != nil }

func TestPinClip(t *testing.T) {
	clock := newFakeClock()
	e := newEnv(t, v12Config(`"limits":{"history_size":2,"max_pinned":2,"login_attempts_per_minute":1000}`, "", ""),
		func(o *Options) { o.Now = clock.Now })
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	s := a.subscribe(&bufferv1.SubscribeRequest{})
	s.next(t)
	c1 := a.pushText("1").Clip
	if c1.Pinned || c1.PinnedAt != nil || c1.ExpiresAt == nil || !c1.ExpiresAt.AsTime().Equal(c1.ReceivedAt.AsTime().Add(168*time.Hour)) {
		t.Fatalf("unpinned info %v", c1)
	}
	s.waitFor(t, "added", isClipAdded)
	id1 := c1.Header.ClipId

	pinned := a.mustPin(id1, true)
	if !pinned.Pinned || pinned.PinnedByDeviceId != a.id || pinned.PinnedAt == nil || pinned.ExpiresAt != nil {
		t.Fatalf("pinned info %v", pinned)
	}
	ev := s.next(t).GetClipPinned()
	if ev == nil || ev.ClipId != id1 || !ev.Pinned || ev.ByDeviceId != a.id || !proto.Equal(ev.Clip, pinned) {
		t.Fatalf("ClipPinned %v", ev)
	}
	// Idempotent: no event (the next event is the following push).
	if again := a.mustPin(id1, true); !proto.Equal(again, pinned) {
		t.Fatalf("idempotent %v", again)
	}
	id2 := a.pushText("2").Clip.Header.ClipId
	if ev := s.next(t); ev.GetClipAdded().GetClip().GetHeader().GetClipId() != id2 {
		t.Fatalf("expected ClipAdded, got %v", ev)
	}
	id3 := a.pushText("3").Clip.Header.ClipId
	s.waitFor(t, "added 3", isClipAdded)
	// The pinned clip does not count towards history_size 2.
	id4 := a.pushText("4").Clip.Header.ClipId
	s.waitFor(t, "added 4", isClipAdded)
	del := s.next(t).GetClipDeleted()
	if del == nil || del.ClipId != id2 || del.Reason != bufferv1.ClipDeletedReason_CLIP_DELETED_REASON_EVICTED {
		t.Fatalf("evicted %v", del)
	}
	if got := fmt.Sprint(historyIDs(t, a, 0)); got != fmt.Sprint([]string{id4, id3, id1}) {
		t.Fatalf("history %s", got)
	}
	if got := historyIDs(t, a, 2); len(got) != 2 || got[0] != id4 {
		t.Fatalf("limit caps the total: %v", got)
	}
	// max_pinned 2.
	a.mustPin(id3, true)
	s.next(t)
	_, err := a.pin(id4, true)
	expectErr(t, err, codes.ResourceExhausted, bufferv1.ErrorReason_ERROR_REASON_TOO_MANY_PINNED)
	if md := apierr.MetadataOf(err); md["max_pinned"] != "2" {
		t.Fatalf("metadata %v", md)
	}
	// Pinned clips survive the TTL; unpinned ones do not.
	clock.Add(169 * time.Hour)
	e.srv.Sweep(context.Background())
	del = s.next(t).GetClipDeleted()
	if del == nil || del.ClipId != id4 || del.Reason != bufferv1.ClipDeletedReason_CLIP_DELETED_REASON_EXPIRED {
		t.Fatalf("expired %v", del)
	}
	if got := historyIDs(t, a, 0); fmt.Sprint(got) != fmt.Sprint([]string{id3, id1}) {
		t.Fatalf("after sweep %v", got)
	}
	// Unpinning an old clip: expires_at in the past, deleted by the next
	// janitor run (EXPIRED).
	un := a.mustPin(id3, false)
	if un.Pinned || un.PinnedAt != nil || un.PinnedByDeviceId != "" || un.ExpiresAt == nil {
		t.Fatalf("unpinned %v", un)
	}
	if ev := s.next(t).GetClipPinned(); ev == nil || ev.Pinned || ev.ClipId != id3 {
		t.Fatalf("unpin event %v", ev)
	}
	e.srv.Sweep(context.Background())
	del = s.next(t).GetClipDeleted()
	if del == nil || del.ClipId != id3 || del.Reason != bufferv1.ClipDeletedReason_CLIP_DELETED_REASON_EXPIRED {
		t.Fatalf("expired after unpin %v", del)
	}
	// Unpin runs history eviction immediately.
	id5 := a.pushText("5").Clip.Header.ClipId
	s.waitFor(t, "added 5", isClipAdded)
	id6 := a.pushText("6").Clip.Header.ClipId
	s.waitFor(t, "added 6", isClipAdded)
	a.mustPin(id1, false)
	if ev := s.next(t).GetClipPinned(); ev == nil || ev.Pinned {
		t.Fatalf("unpin %v", ev)
	}
	del = s.next(t).GetClipDeleted()
	if del == nil || del.ClipId != id1 || del.Reason != bufferv1.ClipDeletedReason_CLIP_DELETED_REASON_EVICTED {
		t.Fatalf("evicted on unpin %v", del)
	}
	if got := historyIDs(t, a, 0); fmt.Sprint(got) != fmt.Sprint([]string{id6, id5}) {
		t.Fatalf("history %v", got)
	}
	// Errors.
	_, err = a.pin(id1, true)
	expectErr(t, err, codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_CLIP_NOT_FOUND)
	_, err = a.pin("nope", true)
	expectErr(t, err, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_ID)
	// Another namespace cannot see it.
	w := e.member("work", workPW, "W")
	w.bootstrap()
	_, err = w.pin(id5, true)
	expectErr(t, err, codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_CLIP_NOT_FOUND)
	// Pin state shows in Fetch.
	a.mustPin(id5, true)
	info, _, _, err := fetchSig(t, a, id5, false)
	if err != nil || !info.Pinned || info.PinnedByDeviceId != a.id {
		t.Fatalf("fetch %v %v", info, err)
	}
}

func TestPinningDisabled(t *testing.T) {
	e := newEnv(t, v12Config(`"limits":{"max_pinned":5,"login_attempts_per_minute":1000}`, `"limits":{"max_pinned":0}`, ""))
	a := e.member("family", familyPW, "A")
	if l := a.login().Limits; l.MaxPinned != 0 {
		t.Fatalf("limits %v", l)
	}
	a.bootstrap()
	id := a.pushText("x").Clip.Header.ClipId
	_, err := a.pin(id, true)
	expectErr(t, err, codes.ResourceExhausted, bufferv1.ErrorReason_ERROR_REASON_TOO_MANY_PINNED)
	// Unpinning an unpinned clip is a no-op even when disabled.
	if c := a.mustPin(id, false); c.Pinned {
		t.Fatal(c)
	}
	w := e.member("work", workPW, "W")
	if l := w.login().Limits; l.MaxPinned != 5 {
		t.Fatalf("work limits %v", l)
	}
}

func TestSensitiveClips(t *testing.T) {
	clock := newFakeClock()
	e := newEnv(t, "", func(o *Options) { o.Now = clock.Now })
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	s := a.subscribe(&bufferv1.SubscribeRequest{})
	s.next(t)
	for _, ttl := range []uint32{1, 9, 86401} {
		_, _, msgs := a.sensitiveMsgs(1, bufferv1.ClipKind_CLIP_KIND_TEXT, e2e.MimeText, []byte("x"), ttl)
		_, err := a.pushMsgs(msgs)
		expectErr(t, err, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_CLIP_HEADER)
		if md := apierr.MetadataOf(err); md["field"] != "sensitive_ttl_seconds" {
			t.Fatalf("ttl %d: %v", ttl, md)
		}
	}
	normal := a.pushText("normal").Clip.Header.ClipId
	s.waitFor(t, "normal", isClipAdded)
	ph, _, msgs := a.sensitiveMsgs(1, bufferv1.ClipKind_CLIP_KIND_TEXT, e2e.MimeText, []byte("secret"), 10)
	resp, err := a.pushMsgs(msgs)
	if err != nil {
		t.Fatal(err)
	}
	ci := resp.Clip
	if !proto.Equal(ci.Header, ph) || ci.ExpiresAt == nil || !ci.ExpiresAt.AsTime().Equal(ci.ReceivedAt.AsTime().Add(10*time.Second)) {
		t.Fatalf("sensitive info %v", ci)
	}
	s.waitFor(t, "sensitive", isClipAdded)
	// Round trip: the TTL is authenticated.
	info, chunks, _, err := fetchSig(t, a, "", false)
	if err != nil || info.Header.ClipId != ph.ClipId {
		t.Fatalf("latest %v %v", info, err)
	}
	eh := hdr(info.Header)
	eh.SensitiveTTLSeconds = info.Header.SensitiveTtlSeconds
	if got, err := e2e.DecryptClip(a.keys[1], "family", eh, chunks); err != nil || string(got) != "secret" {
		t.Fatalf("decrypt %q %v", got, err)
	}
	// Pinned: expiry still applies, expires_at is the sensitive expiry.
	if p := a.mustPin(ph.ClipId, true); !p.ExpiresAt.AsTime().Equal(ci.ExpiresAt.AsTime()) {
		t.Fatalf("pinned expires_at %v", p.ExpiresAt)
	}
	s.next(t)
	// Expired: invisible before the janitor runs (received_at is 1 ns after
	// the previous clip's).
	clock.Add(10*time.Second + time.Nanosecond)
	if got := historyIDs(t, a, 0); fmt.Sprint(got) != fmt.Sprint([]string{normal}) {
		t.Fatalf("history %v", got)
	}
	if info, _, _, err := fetchSig(t, a, "", false); err != nil || info.Header.ClipId != normal {
		t.Fatalf("latest after expiry %v %v", info, err)
	}
	_, _, _, err = fetchSig(t, a, ph.ClipId, false)
	expectErr(t, err, codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_CLIP_NOT_FOUND)
	_, err = a.pin(ph.ClipId, false)
	expectErr(t, err, codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_CLIP_NOT_FOUND)
	e.srv.Sweep(context.Background())
	del := s.next(t).GetClipDeleted()
	if del == nil || del.ClipId != ph.ClipId || del.Reason != bufferv1.ClipDeletedReason_CLIP_DELETED_REASON_SENSITIVE_EXPIRED {
		t.Fatalf("deleted %v", del)
	}
	if ok, _ := e.store.HasClip("family", ph.ClipId); ok {
		t.Fatal("still stored")
	}
	// Only sensitive clip in the namespace: Fetch latest finds nothing.
	_, err = e.clips.DeleteClip(a.ctx(), &bufferv1.DeleteClipRequest{ClipId: normal})
	if err != nil {
		t.Fatal(err)
	}
	_, _, msgs = a.sensitiveMsgs(1, bufferv1.ClipKind_CLIP_KIND_TEXT, e2e.MimeText, []byte("s"), 10)
	if _, err := a.pushMsgs(msgs); err != nil {
		t.Fatal(err)
	}
	clock.Add(11 * time.Second)
	_, _, _, err = fetchSig(t, a, "", false)
	expectErr(t, err, codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_CLIP_NOT_FOUND)
}

func opaqueMsgs(t *testing.T, m *member, inner e2e.OpaqueContent) []*bufferv1.PushRequest {
	t.Helper()
	plain, err := e2e.EncodeOpaque(inner)
	if err != nil {
		t.Fatal(err)
	}
	_, msgs := m.clipMsgs(1, bufferv1.ClipKind_CLIP_KIND_OPAQUE, e2e.MimeOpaque, plain, e2e.DefaultChunkSize)
	return msgs
}

func TestOpaqueClips(t *testing.T) {
	e := newEnv(t, v12Config(`"limits":{"max_clip_mb":1,"max_text_kb":1,"login_attempts_per_minute":1000}`, `"hide_metadata":true`, ""))
	a := e.member("family", familyPW, "A")
	resp := a.login()
	if !resp.Options.HideMetadata {
		t.Fatalf("options %v", resp.Options)
	}
	a.bootstrap()
	// hide_metadata: TEXT and IMAGE are refused.
	_, msgs := a.clipMsgs(1, bufferv1.ClipKind_CLIP_KIND_TEXT, e2e.MimeText, []byte("t"), e2e.DefaultChunkSize)
	_, err := a.pushMsgs(msgs)
	expectErr(t, err, codes.FailedPrecondition, bufferv1.ErrorReason_ERROR_REASON_OPAQUE_REQUIRED)
	_, msgs = a.clipMsgs(1, bufferv1.ClipKind_CLIP_KIND_IMAGE, "image/png", []byte("t"), e2e.DefaultChunkSize)
	_, err = a.pushMsgs(msgs)
	expectErr(t, err, codes.FailedPrecondition, bufferv1.ErrorReason_ERROR_REASON_OPAQUE_REQUIRED)
	// An opaque text above the text limit (padded) is fine under the image limit.
	inner := e2e.OpaqueContent{Kind: e2e.ClipKindText, Mime: e2e.MimeText, Content: bytes.Repeat([]byte("a"), 2000)}
	pr, err := a.pushMsgs(opaqueMsgs(t, a, inner))
	if err != nil {
		t.Fatal(err)
	}
	if pr.Clip.Header.Kind != bufferv1.ClipKind_CLIP_KIND_OPAQUE {
		t.Fatal(pr.Clip)
	}
	info, chunks, _, err := fetchSig(t, a, pr.Clip.Header.ClipId, false)
	if err != nil {
		t.Fatal(err)
	}
	plain, err := e2e.DecryptClip(a.keys[1], "family", hdr(info.Header), chunks)
	if err != nil {
		t.Fatal(err)
	}
	if got, err := e2e.DecodeOpaque(plain); err != nil || !bytes.Equal(got.Content, inner.Content) || got.Mime != e2e.MimeText {
		t.Fatalf("decode %v", err)
	}
	// Image limit on the padded size, kind "opaque".
	big := e2e.OpaqueContent{Kind: e2e.ClipKindImage, Mime: "image/png", Content: make([]byte, 1<<20)}
	_, err = a.pushMsgs(opaqueMsgs(t, a, big))
	expectErr(t, err, codes.ResourceExhausted, bufferv1.ErrorReason_ERROR_REASON_CLIP_TOO_LARGE)
	if md := apierr.MetadataOf(err); md["kind"] != "opaque" || md["max_bytes"] != itoa(uint64(1<<20)) {
		t.Fatalf("metadata %v", md)
	}
	// Wrong mime for OPAQUE.
	_, msgs = a.clipMsgs(1, bufferv1.ClipKind_CLIP_KIND_OPAQUE, e2e.MimeText, make([]byte, 256), e2e.DefaultChunkSize)
	_, err = a.pushMsgs(msgs)
	expectErr(t, err, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_CLIP_HEADER)
	// Unknown kind still rejected.
	_, msgs = a.clipMsgs(1, bufferv1.ClipKind(4), e2e.MimeOpaque, make([]byte, 256), e2e.DefaultChunkSize)
	_, err = a.pushMsgs(msgs)
	expectErr(t, err, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_CLIP_HEADER)
	// The work namespace (no hide_metadata) accepts both.
	w := e.member("work", workPW, "W")
	w.bootstrap()
	if o := w.login().Options; o == nil || o.HideMetadata {
		t.Fatalf("work options %v", o)
	}
	w.pushText("plain")
	if _, err := w.pushMsgs(opaqueMsgs(t, w, inner)); err != nil {
		t.Fatal(err)
	}
}

func TestClipSignature(t *testing.T) {
	e := newEnv(t, "")
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	_, priv, _ := ed25519.GenerateKey(rand.Reader)
	plain := bytes.Repeat([]byte("s"), 10000)
	h, msgs := a.clipMsgs(1, bufferv1.ClipKind_CLIP_KIND_TEXT, e2e.MimeText, plain, MinChunkSize)
	var chunks []e2e.Chunk
	for _, m := range msgs[1:] {
		c := m.GetChunk()
		chunks = append(chunks, e2e.Chunk{Index: c.Index, IsLast: c.IsLast, Ciphertext: c.Ciphertext})
	}
	sig := e2e.SignClip(priv, "family", hdr(h), chunks)
	resp, err := a.pushMsgs(append(msgs, sigMsg(sig)))
	if err != nil {
		t.Fatal(err)
	}
	if !resp.Clip.Signed {
		t.Fatal("not signed")
	}
	// Without include_signature: the v1 sequence (no trailer).
	info, got, trailer, err := fetchSig(t, a, h.ClipId, false)
	if err != nil || trailer != nil || !info.Signed || len(got) != 3 {
		t.Fatalf("fetch %v %v %v", info, trailer, err)
	}
	info, got, trailer, err = fetchSig(t, a, h.ClipId, true)
	if err != nil || !bytes.Equal(trailer, sig) || len(got) != 3 {
		t.Fatalf("fetch with signature %v %v", trailer, err)
	}
	if err := e2e.VerifyClipSignature(priv.Public().(ed25519.PublicKey), "family", hdr(info.Header), got, trailer); err != nil {
		t.Fatal(err)
	}
	hist, _ := e.clips.ListHistory(a.ctx(), &bufferv1.ListHistoryRequest{})
	if !hist.Clips[0].Signed {
		t.Fatal("history signed")
	}
	// Unsigned clip: no trailer even when requested.
	id := a.pushText("unsigned").Clip.Header.ClipId
	if info, _, trailer, err := fetchSig(t, a, id, true); err != nil || trailer != nil || info.Signed {
		t.Fatalf("unsigned %v %v", trailer, err)
	}
	// Errors.
	cases := []struct {
		name   string
		msgs   func() []*bufferv1.PushRequest
		reason bufferv1.ErrorReason
	}{
		{"short", func() []*bufferv1.PushRequest {
			_, m := a.clipMsgs(1, bufferv1.ClipKind_CLIP_KIND_TEXT, e2e.MimeText, []byte("x"), MinChunkSize)
			return append(m, sigMsg(make([]byte, 63)))
		}, bufferv1.ErrorReason_ERROR_REASON_INVALID_SIGNATURE},
		{"empty", func() []*bufferv1.PushRequest {
			_, m := a.clipMsgs(1, bufferv1.ClipKind_CLIP_KIND_TEXT, e2e.MimeText, []byte("x"), MinChunkSize)
			return append(m, sigMsg(nil))
		}, bufferv1.ErrorReason_ERROR_REASON_INVALID_SIGNATURE},
		{"before last chunk", func() []*bufferv1.PushRequest {
			_, m := a.clipMsgs(1, bufferv1.ClipKind_CLIP_KIND_TEXT, e2e.MimeText, plain, MinChunkSize)
			return append([]*bufferv1.PushRequest{m[0], m[1], sigMsg(sig)}, m[2:]...)
		}, bufferv1.ErrorReason_ERROR_REASON_INVALID_CHUNK_SEQUENCE},
		{"right after header", func() []*bufferv1.PushRequest {
			_, m := a.clipMsgs(1, bufferv1.ClipKind_CLIP_KIND_TEXT, e2e.MimeText, []byte("x"), MinChunkSize)
			return append([]*bufferv1.PushRequest{m[0], sigMsg(sig)}, m[1:]...)
		}, bufferv1.ErrorReason_ERROR_REASON_INVALID_CHUNK_SEQUENCE},
		{"twice", func() []*bufferv1.PushRequest {
			_, m := a.clipMsgs(1, bufferv1.ClipKind_CLIP_KIND_TEXT, e2e.MimeText, []byte("x"), MinChunkSize)
			return append(m, sigMsg(sig), sigMsg(sig))
		}, bufferv1.ErrorReason_ERROR_REASON_INVALID_CHUNK_SEQUENCE},
		{"chunk after signature", func() []*bufferv1.PushRequest {
			_, m := a.clipMsgs(1, bufferv1.ClipKind_CLIP_KIND_TEXT, e2e.MimeText, []byte("x"), MinChunkSize)
			return append(m, sigMsg(sig), m[1])
		}, bufferv1.ErrorReason_ERROR_REASON_INVALID_CHUNK_SEQUENCE},
	}
	for _, tc := range cases {
		msgs := tc.msgs()
		_, err := a.pushMsgs(msgs)
		code := codes.InvalidArgument
		expectErr(t, err, code, tc.reason)
		if tc.reason == bufferv1.ErrorReason_ERROR_REASON_INVALID_SIGNATURE && apierr.MetadataOf(err)["field"] != "signature" {
			t.Fatalf("%s: metadata %v", tc.name, apierr.MetadataOf(err))
		}
		if ok, _ := e.store.HasClip("family", msgs[0].GetHeader().ClipId); ok {
			t.Fatalf("%s: stored", tc.name)
		}
	}
}

func signingKey(t *testing.T, m *member) (pub, proof []byte) {
	t.Helper()
	priv, err := e2e.GenerateSigningKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	pub = e2e.SigningPublicKey(priv)
	return pub, e2e.SigningKeyProof(m.proofKey, m.ns, m.id, pub)
}

func TestSigningKeys(t *testing.T) {
	e := newEnv(t, "")
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	s := a.subscribe(&bufferv1.SubscribeRequest{})
	s.next(t)
	b := e.member("family", familyPW, "B")
	// Validation.
	pub, proof := signingKey(t, b)
	bad := []struct {
		pub, proof []byte
		field      string
	}{
		{pub[:31], proof, "signing_public_key"},
		{nil, proof, "signing_public_key"},
		{pub, nil, "signing_key_proof"},
		{pub, append(proof, 0), "signing_key_proof"},
	}
	for _, tc := range bad {
		req := b.loginReq()
		req.SigningPublicKey, req.SigningKeyProof = tc.pub, tc.proof
		_, err := e.auth.Login(ctxT(t), req)
		expectErr(t, err, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_KEY_MATERIAL)
		if md := apierr.MetadataOf(err); md["field"] != tc.field {
			t.Fatalf("field %v want %s", md, tc.field)
		}
	}
	// New device with a signing key.
	req := b.loginReq()
	req.SigningPublicKey, req.SigningKeyProof = pub, proof
	resp, err := e.auth.Login(ctxT(t), req)
	if err != nil {
		t.Fatal(err)
	}
	b.tokens = resp.Tokens
	joined := s.waitFor(t, "joined", func(ev *bufferv1.Event) bool { return ev.GetDeviceJoined() != nil }).GetDeviceJoined().Device
	if !bytes.Equal(joined.SigningPublicKey, pub) || !bytes.Equal(joined.SigningKeyProof, proof) {
		t.Fatalf("joined %v", joined)
	}
	if !e2e.VerifySigningKeyProof(a.proofKey, "family", b.id, joined.SigningPublicKey, joined.SigningKeyProof) {
		t.Fatal("proof does not verify for a member")
	}
	// Re-login without signing fields keeps the key (and no DeviceUpdated:
	// nothing changed).
	b.login()
	ld, _ := e.keys.ListDevices(a.ctx(), &bufferv1.ListDevicesRequest{})
	for _, d := range ld.Devices {
		if d.DeviceId == b.id && !bytes.Equal(d.SigningPublicKey, pub) {
			t.Fatalf("key lost %v", d)
		}
	}
	// Re-login with a new key replaces it (DeviceUpdated).
	pub2, proof2 := signingKey(t, b)
	req = b.loginReq()
	req.SigningPublicKey, req.SigningKeyProof = pub2, proof2
	if resp, err = e.auth.Login(ctxT(t), req); err != nil {
		t.Fatal(err)
	}
	b.tokens = resp.Tokens
	up := s.waitFor(t, "updated", func(ev *bufferv1.Event) bool { return ev.GetDeviceUpdated() != nil }).GetDeviceUpdated().Device
	if up.DeviceId != b.id || !bytes.Equal(up.SigningPublicKey, pub2) {
		t.Fatalf("updated %v", up)
	}
	// RegisterSigningKey for a logged-in device.
	pubA, proofA := signingKey(t, a)
	for _, tc := range bad[:3] {
		_, err := e.keys.RegisterSigningKey(a.ctx(), &bufferv1.RegisterSigningKeyRequest{SigningPublicKey: tc.pub, SigningKeyProof: tc.proof})
		expectErr(t, err, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_KEY_MATERIAL)
	}
	rr, err := e.keys.RegisterSigningKey(a.ctx(), &bufferv1.RegisterSigningKeyRequest{SigningPublicKey: pubA, SigningKeyProof: proofA})
	if err != nil || rr.Device.DeviceId != a.id || !bytes.Equal(rr.Device.SigningPublicKey, pubA) || !bytes.Equal(rr.Device.SigningKeyProof, proofA) {
		t.Fatalf("register %v %v", rr, err)
	}
	up = s.waitFor(t, "updated A", func(ev *bufferv1.Event) bool { return ev.GetDeviceUpdated() != nil }).GetDeviceUpdated().Device
	if up.DeviceId != a.id || !bytes.Equal(up.SigningPublicKey, pubA) {
		t.Fatalf("updated %v", up)
	}
	// Same key again: no event (the next event is the push).
	if _, err := e.keys.RegisterSigningKey(a.ctx(), &bufferv1.RegisterSigningKeyRequest{SigningPublicKey: pubA, SigningKeyProof: proofA}); err != nil {
		t.Fatal(err)
	}
	a.pushText("marker")
	if ev := s.next(t); ev.GetClipAdded() == nil {
		t.Fatalf("expected ClipAdded, got %v", ev)
	}
	_, err = bufferv1.NewKeyServiceClient(e.conn).RegisterSigningKey(ctxT(t), &bufferv1.RegisterSigningKeyRequest{SigningPublicKey: pubA, SigningKeyProof: proofA})
	expectErr(t, err, codes.Unauthenticated, bufferv1.ErrorReason_ERROR_REASON_TOKEN_MISSING)
}

func TestV12LoginAndWelcomeFields(t *testing.T) {
	e := newEnv(t, v12Config(`"limits":{"max_pinned":7,"upload_resume_hours":2,"history_size":5,"login_attempts_per_minute":1000}`,
		`"key_rotation_days":30,"limits":{"history_size":9,"max_text_kb":2,"files_quota_mb":3,"upload_resume_hours":0}`, ""))
	params, err := e.auth.GetNamespaceParams(ctxT(t), &bufferv1.GetNamespaceParamsRequest{Namespace: "family"})
	if err != nil || params.ContractRevision != ContractRevision {
		t.Fatalf("params %v %v", params, err)
	}
	a := e.member("family", familyPW, "A")
	resp := a.login()
	if resp.ContractRevision != 2 || resp.MinLiveEpoch != 0 || resp.Options.GetKeyRotationDays() != 30 || resp.Options.GetHideMetadata() {
		t.Fatalf("login %v", resp)
	}
	l := resp.Limits
	if l.HistorySize != 9 || l.MaxTextBytes != 2048 || l.FilesQuotaBytes != 3*mib || l.UploadResumeSeconds != 0 || l.MaxPinned != 7 ||
		l.MaxClipBytes != 20*mib {
		t.Fatalf("family limits %v", l)
	}
	w := e.member("work", workPW, "W")
	wl := w.login().Limits
	if wl.HistorySize != 5 || wl.UploadResumeSeconds != 7200 || wl.MaxPinned != 7 || wl.FilesQuotaBytes != 2048*mib {
		t.Fatalf("work limits %v", wl)
	}
	a.bootstrap()
	st := a.subscribe(&bufferv1.SubscribeRequest{})
	wel := st.next(t).GetWelcome()
	if wel == nil || wel.MinLiveEpoch != 1 || wel.Options.GetKeyRotationDays() != 30 || !proto.Equal(wel.Limits, l) {
		t.Fatalf("welcome %v", wel)
	}
	if relog := a.login(); relog.MinLiveEpoch != 1 {
		t.Fatalf("relogin %v", relog.MinLiveEpoch)
	}
}

func TestPerNamespaceLimitsEnforced(t *testing.T) {
	clock := newFakeClock()
	e := newEnv(t, v12Config(`"limits":{"login_attempts_per_minute":1000}`,
		`"limits":{"history_size":1,"max_text_kb":1,"max_devices_per_namespace":1,"clip_ttl_hours":1,"max_file_mb":1,"files_quota_mb":1}`, ""),
		func(o *Options) { o.Now = clock.Now })
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	// max devices 1.
	_, err := e.member("family", familyPW, "B").loginErr()
	expectErr(t, err, codes.ResourceExhausted, bufferv1.ErrorReason_ERROR_REASON_TOO_MANY_DEVICES)
	// text limit 1 KiB.
	_, msgs := a.clipMsgs(1, bufferv1.ClipKind_CLIP_KIND_TEXT, e2e.MimeText, make([]byte, 1025), e2e.DefaultChunkSize)
	_, err = a.pushMsgs(msgs)
	expectErr(t, err, codes.ResourceExhausted, bufferv1.ErrorReason_ERROR_REASON_CLIP_TOO_LARGE)
	// history 1.
	a.pushText("1")
	id2 := a.pushText("2").Clip.Header.ClipId
	if got := historyIDs(t, a, 0); fmt.Sprint(got) != fmt.Sprint([]string{id2}) {
		t.Fatalf("history %v", got)
	}
	// file limit 1 MiB and quota 1 MiB.
	_, fmsgs := a.fileMsgs(1, "f", make([]byte, mib+1), e2e.DefaultChunkSize)
	_, err = a.uploadMsgs(fmsgs)
	expectErr(t, err, codes.ResourceExhausted, bufferv1.ErrorReason_ERROR_REASON_FILE_TOO_LARGE)
	if q := a.mustList().QuotaBytes; q != mib {
		t.Fatalf("quota %d", q)
	}
	fi := a.upload("small", []byte("x"))
	if !fi.ExpiresAt.AsTime().Equal(fi.ReceivedAt.AsTime().Add(168 * time.Hour)) {
		t.Fatalf("file ttl is not overridden: %v", fi.ExpiresAt)
	}
	// The work namespace keeps the global limits.
	w := e.member("work", workPW, "W")
	w.bootstrap()
	w.pushText(string(make([]byte, 2000)))
	w.pushText("b")
	if got := historyIDs(t, w, 0); len(got) != 2 {
		t.Fatalf("work history %v", got)
	}
	// Per-namespace clip TTL 1 h.
	clock.Add(2 * time.Hour)
	e.srv.Sweep(context.Background())
	if got := historyIDs(t, a, 0); len(got) != 0 {
		t.Fatalf("family clips not expired %v", got)
	}
	if got := historyIDs(t, w, 0); len(got) != 2 {
		t.Fatalf("work clips expired %v", got)
	}
}

func TestNamespaceSettingsChanged(t *testing.T) {
	global := `"limits":{"login_attempts_per_minute":1000}`
	e := newEnv(t, v12Config(global, "", ""))
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	w := e.member("work", workPW, "W")
	w.bootstrap()
	sa := a.subscribe(&bufferv1.SubscribeRequest{})
	sa.next(t)
	sw := w.subscribe(&bufferv1.SubscribeRequest{})
	sw.next(t)
	// Unchanged config: nothing.
	e.srv.ApplyConfig(context.Background(), mustConfig(t, v12Config(global, "", "")))
	// Family changes limits and options; work does not.
	e.srv.ApplyConfig(context.Background(), mustConfig(t, v12Config(global, `"hide_metadata":true,"limits":{"history_size":3}`, "")))
	ev := sa.next(t).GetNamespaceSettingsChanged()
	if ev == nil || ev.Limits.HistorySize != 3 || !ev.Options.HideMetadata || ev.Options.KeyRotationDays != 0 || ev.Limits.MaxPinned != 50 {
		t.Fatalf("settings %v", ev)
	}
	// A global change reaches every namespace that inherits it.
	e.srv.ApplyConfig(context.Background(), mustConfig(t, v12Config(`"limits":{"max_pinned":4,"login_attempts_per_minute":1000}`,
		`"hide_metadata":true,"limits":{"history_size":3}`, "")))
	if ev := sa.next(t).GetNamespaceSettingsChanged(); ev == nil || ev.Limits.MaxPinned != 4 || ev.Limits.HistorySize != 3 {
		t.Fatalf("family %v", ev)
	}
	if ev := sw.next(t).GetNamespaceSettingsChanged(); ev == nil || ev.Limits.MaxPinned != 4 || ev.Limits.HistorySize != 20 {
		t.Fatalf("work %v", ev)
	}
	// Key rotation period only.
	e.srv.ApplyConfig(context.Background(), mustConfig(t, v12Config(`"limits":{"max_pinned":4,"login_attempts_per_minute":1000}`,
		`"hide_metadata":true,"limits":{"history_size":3}`, `"key_rotation_days":7`)))
	if ev := sw.next(t).GetNamespaceSettingsChanged(); ev == nil || ev.Options.KeyRotationDays != 7 {
		t.Fatalf("work rotation %v", ev)
	}
	// The first work event after the unchanged reload was the global change,
	// and family got nothing for the work-only change: check with a marker.
	if _, err := e.keys.RenameDevice(a.ctx(), &bufferv1.RenameDeviceRequest{DeviceId: a.id, DisplayName: "marker"}); err != nil {
		t.Fatal(err)
	}
	if ev := sa.next(t); ev.GetDeviceUpdated() == nil {
		t.Fatalf("family got %v", ev)
	}
	// Welcome carries the new values.
	s2 := a.subscribe(&bufferv1.SubscribeRequest{})
	wel := s2.next(t).GetWelcome()
	if wel.Limits.HistorySize != 3 || !wel.Options.HideMetadata {
		t.Fatalf("welcome %v", wel)
	}
}

func TestMinLiveEpoch(t *testing.T) {
	e := newEnv(t, "")
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	b := e.member("family", familyPW, "B")
	b.login()
	if _, err := e.keys.SubmitEnvelopes(a.ctx(), &bufferv1.SubmitEnvelopesRequest{Envelopes: []*bufferv1.KeyEnvelope{a.wrapFor(b, 1)}}); err != nil {
		t.Fatal(err)
	}
	s := a.subscribe(&bufferv1.SubscribeRequest{})
	if wel := s.next(t).GetWelcome(); wel.MinLiveEpoch != 1 {
		t.Fatalf("welcome %v", wel)
	}
	clip1 := a.pushText("epoch 1").Clip.Header.ClipId
	s.waitFor(t, "added", isClipAdded)
	rotate := func(epoch uint32) {
		t.Helper()
		a.keys[epoch] = bytes.Repeat([]byte{byte(epoch)}, 32)
		if _, err := e.keys.CreateEpoch(a.ctx(), &bufferv1.CreateEpochRequest{Epoch: epoch, Reason: bufferv1.EpochReason_EPOCH_REASON_SCHEDULED,
			Envelopes: []*bufferv1.KeyEnvelope{a.wrapFor(b, epoch)}}); err != nil {
			t.Fatal(err)
		}
		er := s.waitFor(t, "rotated", func(ev *bufferv1.Event) bool { return ev.GetEpochRotated() != nil }).GetEpochRotated()
		if er.Epoch.Epoch != epoch || er.Epoch.Reason != bufferv1.EpochReason_EPOCH_REASON_SCHEDULED {
			t.Fatalf("rotated %v", er)
		}
	}
	rotate(2)
	fi := a.upload("f", []byte("epoch 2 file"))
	s.waitFor(t, "file", func(ev *bufferv1.Event) bool { return ev.GetFileAdded() != nil })
	rotate(3)
	le, err := e.keys.ListEpochs(a.ctx(), &bufferv1.ListEpochsRequest{})
	if err != nil || le.CurrentEpoch != 3 || le.MinLiveEpoch != 1 || len(le.Epochs) != 3 {
		t.Fatalf("list epochs %v %v", le, err)
	}
	for i, ep := range le.Epochs {
		if ep.Epoch != uint32(i+1) || ep.CreatedAt == nil || ep.CreatedByDeviceId != a.id {
			t.Fatalf("epoch %d %v", i, ep)
		}
	}
	if le.Epochs[0].Reason != bufferv1.EpochReason_EPOCH_REASON_INITIAL || le.Epochs[2].Reason != bufferv1.EpochReason_EPOCH_REASON_SCHEDULED {
		t.Fatalf("reasons %v", le.Epochs)
	}
	// Deleting the only epoch-1 clip: min_live_epoch 2 (the file), epoch 1
	// envelopes are collected, RequestKey(1) fails.
	if _, err := e.clips.DeleteClip(a.ctx(), &bufferv1.DeleteClipRequest{ClipId: clip1}); err != nil {
		t.Fatal(err)
	}
	s.waitFor(t, "deleted", func(ev *bufferv1.Event) bool { return ev.GetClipDeleted() != nil })
	if ev := s.next(t).GetMinLiveEpochChanged(); ev == nil || ev.MinLiveEpoch != 2 {
		t.Fatalf("min live %v", ev)
	}
	envs, _ := e.keys.GetEnvelopes(b.ctx(), &bufferv1.GetEnvelopesRequest{})
	for _, env := range envs.Envelopes {
		if env.Epoch < 2 {
			t.Fatalf("envelope of epoch %d kept", env.Epoch)
		}
	}
	if len(envs.Envelopes) != 2 {
		t.Fatalf("envelopes %d", len(envs.Envelopes))
	}
	_, err = e.keys.RequestKey(b.ctx(), &bufferv1.RequestKeyRequest{Epoch: 1})
	expectErr(t, err, codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_EPOCH_NOT_FOUND)
	if _, err := e.keys.RequestKey(b.ctx(), &bufferv1.RequestKeyRequest{Epoch: 2}); err != nil {
		t.Fatal(err)
	}
	// Envelopes for a collected epoch are dropped, the others stored.
	sr, err := e.keys.SubmitEnvelopes(a.ctx(), &bufferv1.SubmitEnvelopesRequest{Envelopes: []*bufferv1.KeyEnvelope{
		a.wrapFor(b, 1), a.wrapFor(b, 3)}})
	if err != nil || sr.Stored != 1 {
		t.Fatalf("submit %v %v", sr, err)
	}
	ld, _ := e.keys.ListDevices(a.ctx(), &bufferv1.ListDevicesRequest{})
	if ld.MinLiveEpoch != 2 {
		t.Fatalf("list devices %d", ld.MinLiveEpoch)
	}
	// Deleting the file: nothing older than the current epoch is left.
	if _, err := e.files.DeleteFile(a.ctx(), &bufferv1.DeleteFileRequest{FileId: fi.Header.FileId}); err != nil {
		t.Fatal(err)
	}
	if ev := s.waitFor(t, "min live 3", func(ev *bufferv1.Event) bool { return ev.GetMinLiveEpochChanged() != nil }); ev.GetMinLiveEpochChanged().MinLiveEpoch != 3 {
		t.Fatal(ev)
	}
	if resp := a.login(); resp.MinLiveEpoch != 3 {
		t.Fatalf("login %d", resp.MinLiveEpoch)
	}
	s = a.subscribe(&bufferv1.SubscribeRequest{}) // the login ended the old stream
	if wel := s.next(t).GetWelcome(); wel.MinLiveEpoch != 3 {
		t.Fatalf("welcome %v", wel)
	}
	// Never decreases; rotation with nothing live raises it at once.
	rotate(4)
	if ev := s.waitFor(t, "min live 4", func(ev *bufferv1.Event) bool { return ev.GetMinLiveEpochChanged() != nil }); ev.GetMinLiveEpochChanged().MinLiveEpoch != 4 {
		t.Fatal(ev)
	}
	st, _ := e.store.GetNamespace("family")
	if st.MinLiveEpoch != 4 {
		t.Fatalf("stored %d", st.MinLiveEpoch)
	}
}

func TestMinLiveEpochPinnedAndJanitor(t *testing.T) {
	clock := newFakeClock()
	e := newEnv(t, "", func(o *Options) { o.Now = clock.Now })
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	s := a.subscribe(&bufferv1.SubscribeRequest{})
	s.next(t)
	pinned := a.pushText("pinned").Clip.Header.ClipId
	a.pushText("expires")
	a.mustPin(pinned, true)
	a.keys[2] = bytes.Repeat([]byte{2}, 32)
	if _, err := e.keys.CreateEpoch(a.ctx(), &bufferv1.CreateEpochRequest{Epoch: 2}); err != nil {
		t.Fatal(err)
	}
	// TTL expiry of the unpinned clip: the pinned epoch-1 clip keeps 1 live.
	clock.Add(169 * time.Hour)
	e.srv.Sweep(context.Background())
	s.waitFor(t, "expired", func(ev *bufferv1.Event) bool { return ev.GetClipDeleted() != nil })
	le, _ := e.keys.ListEpochs(a.ctx(), &bufferv1.ListEpochsRequest{})
	if le.MinLiveEpoch != 1 {
		t.Fatalf("min live %d", le.MinLiveEpoch)
	}
	// Unpin + janitor.
	a.mustPin(pinned, false)
	e.srv.Sweep(context.Background())
	if ev := s.waitFor(t, "min live", func(ev *bufferv1.Event) bool { return ev.GetMinLiveEpochChanged() != nil }); ev.GetMinLiveEpochChanged().MinLiveEpoch != 2 {
		t.Fatal(ev)
	}
}

// An expired sensitive clip is no longer live: it does not hold
// min_live_epoch back even before the janitor deletes it.
func TestMinLiveEpochIgnoresExpiredSensitive(t *testing.T) {
	clock := newFakeClock()
	e := newEnv(t, "", func(o *Options) { o.Now = clock.Now })
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	s := a.subscribe(&bufferv1.SubscribeRequest{})
	s.next(t)
	_, _, msgs := a.sensitiveMsgs(1, bufferv1.ClipKind_CLIP_KIND_TEXT, e2e.MimeText, []byte("secret"), 10)
	if _, err := a.pushMsgs(msgs); err != nil {
		t.Fatal(err)
	}
	a.keys[2] = bytes.Repeat([]byte{2}, 32)
	if _, err := e.keys.CreateEpoch(a.ctx(), &bufferv1.CreateEpochRequest{Epoch: 2}); err != nil {
		t.Fatal(err)
	}
	if le, _ := e.keys.ListEpochs(a.ctx(), &bufferv1.ListEpochsRequest{}); le.MinLiveEpoch != 1 {
		t.Fatalf("live sensitive clip: min live %d", le.MinLiveEpoch)
	}
	clock.Add(10 * time.Second)
	a.keys[3] = bytes.Repeat([]byte{3}, 32)
	if _, err := e.keys.CreateEpoch(a.ctx(), &bufferv1.CreateEpochRequest{Epoch: 3}); err != nil {
		t.Fatal(err)
	}
	if le, _ := e.keys.ListEpochs(a.ctx(), &bufferv1.ListEpochsRequest{}); le.MinLiveEpoch != 3 {
		t.Fatalf("expired sensitive clip (not yet swept): min live %d", le.MinLiveEpoch)
	}
}

func TestMinLiveEpochStartupAndStoredEnvelopes(t *testing.T) {
	// A pre-v1.2 namespace (MinLiveEpoch unset) with epochs and an old
	// envelope: SyncConfig computes the value and collects the envelopes;
	// the janitor removes envelopes stored for collected epochs.
	e := newEnv(t, "")
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	b := e.member("family", familyPW, "B")
	b.login()
	a.keys[2] = bytes.Repeat([]byte{2}, 32)
	if _, err := e.keys.CreateEpoch(a.ctx(), &bufferv1.CreateEpochRequest{Epoch: 2}); err != nil {
		t.Fatal(err)
	}
	st, _ := e.store.GetNamespace("family")
	st.MinLiveEpoch = 0
	if err := e.store.PutNamespace(st); err != nil {
		t.Fatal(err)
	}
	if ld, _ := e.keys.ListDevices(a.ctx(), &bufferv1.ListDevicesRequest{}); ld.MinLiveEpoch != 1 {
		t.Fatalf("lower bound %d", ld.MinLiveEpoch)
	}
	env := a.wrapFor(b, 1)
	dev, _ := e.store.GetDevice("family", a.id)
	if err := e.store.PutEnvelopes("family", []store.Envelope{{Namespace: "family", Epoch: 1, Sender: a.id, Recipient: b.id,
		HKDFSalt: env.HkdfSalt, Nonce: env.Nonce, Ciphertext: env.Ciphertext, SenderPublicKey: dev.PublicKey, SenderProof: dev.Proof}}); err != nil {
		t.Fatal(err)
	}
	if err := e.srv.SyncConfig(context.Background()); err != nil {
		t.Fatal(err)
	}
	if st, _ := e.store.GetNamespace("family"); st.MinLiveEpoch != 2 {
		t.Fatalf("synced %d", st.MinLiveEpoch)
	}
	if envs, _ := e.store.ListEnvelopes("family", b.id, 0); len(envs) != 0 {
		t.Fatalf("envelopes %v", envs)
	}
	// Stored behind the server's back again: the janitor collects it.
	if err := e.store.PutEnvelopes("family", []store.Envelope{{Namespace: "family", Epoch: 1, Sender: a.id, Recipient: b.id,
		HKDFSalt: env.HkdfSalt, Nonce: env.Nonce, Ciphertext: env.Ciphertext}}); err != nil {
		t.Fatal(err)
	}
	e.srv.Sweep(context.Background())
	if envs, _ := e.store.ListEnvelopes("family", b.id, 0); len(envs) != 0 {
		t.Fatalf("envelopes after sweep %v", envs)
	}
}

func TestHistorySelection(t *testing.T) {
	now := time.Now()
	m := func(id string, pinned bool, ttl uint32, age time.Duration) store.ClipMeta {
		return store.ClipMeta{ID: id, Pinned: pinned, SensitiveTTLSeconds: ttl, ReceivedAt: now.Add(-age)}
	}
	metas := []store.ClipMeta{
		m("a", false, 0, 0), m("b", true, 0, 1), m("c", false, 10, time.Minute), m("d", false, 0, 2*time.Minute),
		m("e", true, 0, 3*time.Minute), m("f", false, 0, 4*time.Minute),
	}
	ids := func(ms []store.ClipMeta) string {
		var out []string
		for _, x := range ms {
			out = append(out, x.ID)
		}
		return fmt.Sprint(out)
	}
	if got := ids(history(metas, 2, 0, now)); got != "[a b d e]" {
		t.Fatal(got)
	}
	if got := ids(history(metas, 2, 3, now)); got != "[a b d]" {
		t.Fatal(got)
	}
	if got := ids(history(metas, 10, 0, now)); got != "[a b d e f]" {
		t.Fatal(got)
	}
	// expires_at: earlier of TTL and sensitive expiry; none while pinned.
	sens := m("s", false, 10, 0)
	if got := clipExpiresAt(sens, time.Hour); !got.Equal(sens.ReceivedAt.Add(10 * time.Second)) {
		t.Fatal(got)
	}
	if got := clipExpiresAt(m("s", false, 7200, 0), time.Hour); !got.Equal(now.Add(time.Hour)) {
		t.Fatal(got)
	}
	if got := clipExpiresAt(m("p", true, 0, 0), time.Hour); !got.IsZero() {
		t.Fatal(got)
	}
	if got := clipExpiresAt(m("p", true, 60, 0), time.Hour); !got.Equal(now.Add(time.Minute)) {
		t.Fatal(got)
	}
}
