package service

import (
	"bytes"
	"context"
	"crypto/rand"
	"errors"
	"io"
	"sync"
	"testing"
	"time"

	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"
	"google.golang.org/protobuf/proto"
	"google.golang.org/protobuf/types/known/timestamppb"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/apierr"
	"buffer/server/internal/store"
	"buffer/server/pkg/e2e"
)

const mib = 1 << 20

// fakeClock is a race-safe adjustable clock.
type fakeClock struct {
	mu sync.Mutex
	t  time.Time
}

func newFakeClock() *fakeClock { return &fakeClock{t: time.Now()} }

func (c *fakeClock) Now() time.Time { c.mu.Lock(); defer c.mu.Unlock(); return c.t }

func (c *fakeClock) Add(d time.Duration) { c.mu.Lock(); c.t = c.t.Add(d); c.mu.Unlock() }

func fileHdrProto(h e2e.FileHeader) *bufferv1.FileHeader {
	return &bufferv1.FileHeader{
		FileId: h.FileID, Epoch: h.Epoch, SenderDeviceId: h.SenderDeviceID, PlaintextSize: h.PlaintextSize,
		ChunkSize: h.ChunkSize, ChunkCount: h.ChunkCount, NoncePrefix: h.NoncePrefix,
		CreatedAt: &timestamppb.Timestamp{Seconds: h.CreatedAtSeconds, Nanos: h.CreatedAtNanos},
		MetaNonce: h.MetaNonce, EncryptedMeta: h.EncryptedMeta,
	}
}

func fileHdr(h *bufferv1.FileHeader) e2e.FileHeader {
	return e2e.FileHeader{
		FileID: h.FileId, Epoch: h.Epoch, SenderDeviceID: h.SenderDeviceId, PlaintextSize: h.PlaintextSize,
		ChunkSize: h.ChunkSize, ChunkCount: h.ChunkCount, NoncePrefix: h.NoncePrefix,
		CreatedAtSeconds: h.CreatedAt.GetSeconds(), CreatedAtNanos: h.CreatedAt.GetNanos(),
		MetaNonce: h.MetaNonce, EncryptedMeta: h.EncryptedMeta,
	}
}

// fileMsgs encrypts plain as file `name` into Upload messages.
func (m *member) fileMsgs(epoch uint32, name string, plain []byte, chunkSize uint32) (*bufferv1.FileHeader, []*bufferv1.UploadRequest) {
	m.t.Helper()
	now := time.Now()
	h, err := e2e.NewFileHeader(rand.Reader, newUUIDv7(), epoch, m.id, uint64(len(plain)), chunkSize, now.Unix(), int32(now.Nanosecond()))
	if err != nil {
		m.t.Fatal(err)
	}
	key := m.keys[epoch]
	if key == nil {
		key = make([]byte, 32)
	}
	if err := e2e.EncryptFileMeta(rand.Reader, key, m.ns, &h, e2e.FileMeta{Name: name, Mime: "application/pdf", MtimeMs: 1}); err != nil {
		m.t.Fatal(err)
	}
	ph := fileHdrProto(h)
	msgs := []*bufferv1.UploadRequest{{Msg: &bufferv1.UploadRequest_Header{Header: ph}}}
	err = e2e.EncryptFile(key, m.ns, h, bytes.NewReader(plain), func(c e2e.Chunk) error {
		msgs = append(msgs, &bufferv1.UploadRequest{Msg: &bufferv1.UploadRequest_Chunk{
			Chunk: &bufferv1.EncryptedChunk{Index: c.Index, IsLast: c.IsLast, Ciphertext: c.Ciphertext}}})
		return nil
	})
	if err != nil {
		m.t.Fatal(err)
	}
	return ph, msgs
}

func (m *member) uploadMsgs(msgs []*bufferv1.UploadRequest) (*bufferv1.UploadResponse, error) {
	st, err := m.e.files.Upload(m.ctx())
	if err != nil {
		return nil, err
	}
	for _, msg := range msgs {
		if err := st.Send(msg); err != nil {
			break // server already failed; CloseAndRecv reports it
		}
	}
	return st.CloseAndRecv()
}

// upload uploads plain (1 MiB chunks) with the current epoch.
func (m *member) upload(name string, plain []byte) *bufferv1.FileInfo {
	m.t.Helper()
	ns, _ := m.e.store.GetNamespace(m.ns)
	_, msgs := m.fileMsgs(ns.CurrentEpoch, name, plain, e2e.DefaultChunkSize)
	resp, err := m.uploadMsgs(msgs)
	if err != nil {
		m.t.Fatalf("upload %s: %v", name, err)
	}
	return resp.File
}

func (m *member) download(id string, from uint32) (*bufferv1.FileInfo, []e2e.Chunk, error) {
	st, err := m.e.files.Download(m.ctx(), &bufferv1.DownloadRequest{FileId: id, FromChunk: from})
	if err != nil {
		return nil, nil, err
	}
	var info *bufferv1.FileInfo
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
			if info != nil || len(chunks) > 0 {
				return nil, nil, errors.New("info not first / repeated")
			}
			info = r.GetInfo()
		} else {
			c := r.GetChunk()
			chunks = append(chunks, e2e.Chunk{Index: c.Index, IsLast: c.IsLast, Ciphertext: c.Ciphertext})
		}
	}
}

// decrypt downloads from `from` and decrypts with m's keys.
func (m *member) decryptDownload(id string, from uint32) ([]byte, *bufferv1.FileInfo) {
	m.t.Helper()
	info, chunks, err := m.download(id, from)
	if err != nil {
		m.t.Fatal(err)
	}
	var out bytes.Buffer
	i := 0
	next := func() (e2e.Chunk, error) {
		if i == len(chunks) {
			return e2e.Chunk{}, io.EOF
		}
		i++
		return chunks[i-1], nil
	}
	if _, err := e2e.DecryptFile(m.keys[info.Header.Epoch], m.ns, fileHdr(info.Header), from, next, &out); err != nil {
		m.t.Fatalf("decrypt: %v", err)
	}
	return out.Bytes(), info
}

func (m *member) listFiles(pageSize uint32, token string) (*bufferv1.ListFilesResponse, error) {
	return m.e.files.ListFiles(m.ctx(), &bufferv1.ListFilesRequest{PageSize: pageSize, PageToken: token})
}

func (m *member) mustList() *bufferv1.ListFilesResponse {
	m.t.Helper()
	r, err := m.listFiles(0, "")
	if err != nil {
		m.t.Fatal(err)
	}
	return r
}

func randBytes(n int) []byte {
	b := make([]byte, n)
	rand.Read(b)
	return b
}

// waitUsed polls ListFiles until used_bytes == want (reservations are
// released asynchronously after a client aborts).
func (m *member) waitUsed(want uint64) {
	m.t.Helper()
	deadline := time.Now().Add(5 * time.Second)
	for {
		r := m.mustList()
		if r.UsedBytes == want {
			return
		}
		if time.Now().After(deadline) {
			m.t.Fatalf("used_bytes %d, want %d", r.UsedBytes, want)
		}
		time.Sleep(10 * time.Millisecond)
	}
}

func TestFileRoundTripMultiChunk(t *testing.T) {
	e := newEnv(t, "")
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	b := e.member("family", familyPW, "B")
	b.login()
	b.keys = a.keys
	sa := a.subscribe(&bufferv1.SubscribeRequest{})
	sa.next(t)
	sb := b.subscribe(&bufferv1.SubscribeRequest{})
	sb.next(t)
	plain := randBytes(3*mib + mib/2)
	h, msgs := a.fileMsgs(1, "report.pdf", plain, e2e.DefaultChunkSize)
	if h.ChunkCount != 4 {
		t.Fatalf("chunk count %d", h.ChunkCount)
	}
	resp, err := a.uploadMsgs(msgs)
	if err != nil {
		t.Fatal(err)
	}
	f := resp.File
	if !proto.Equal(f.Header, h) || f.SenderDisplayName != "A" || f.SenderPlatform != bufferv1.Platform_PLATFORM_LINUX ||
		f.CiphertextSize != uint64(len(plain))+4*16 || f.ReceivedAt == nil ||
		f.ExpiresAt.AsTime().Sub(f.ReceivedAt.AsTime()) != 168*time.Hour {
		t.Fatalf("upload resp %v", f)
	}
	for _, s := range []*stream{sa, sb} {
		ev := s.waitFor(t, "FileAdded", func(ev *bufferv1.Event) bool { return ev.GetFileAdded() != nil })
		if !proto.Equal(ev.GetFileAdded().File, f) {
			t.Fatalf("FileAdded %v", ev)
		}
	}
	got, info := b.decryptDownload(h.FileId, 0)
	if !bytes.Equal(got, plain) || !proto.Equal(info, f) {
		t.Fatal("download mismatch")
	}
	meta, err := e2e.DecryptFileMeta(b.keys[1], "family", fileHdr(info.Header))
	if err != nil || meta.Name != "report.pdf" {
		t.Fatalf("meta %v %v", meta, err)
	}
	l := b.mustList()
	if len(l.Files) != 1 || !proto.Equal(l.Files[0], f) || l.UsedBytes != uint64(len(plain))+4*16 ||
		l.QuotaBytes != 2048*mib || l.NextPageToken != "" {
		t.Fatalf("list %v", l)
	}
}

func TestFileDownloadResume(t *testing.T) {
	e := newEnv(t, "")
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	plain := randBytes(3*mib + 1000)
	f := a.upload("x.bin", plain)
	got, info := a.decryptDownload(f.Header.FileId, 2)
	if !bytes.Equal(got, plain[2*mib:]) || !proto.Equal(info.Header, f.Header) {
		t.Fatal("resume mismatch")
	}
	_, chunks, _ := a.download(f.Header.FileId, 3)
	if len(chunks) != 1 || chunks[0].Index != 3 || !chunks[0].IsLast || len(chunks[0].Ciphertext) != 1016 {
		t.Fatalf("last chunk %+v", chunks)
	}
	_, _, err := a.download(f.Header.FileId, 4)
	expectErr(t, err, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_MALFORMED_REQUEST)
	if apierr.MetadataOf(err)["field"] != "from_chunk" {
		t.Fatalf("field %v", apierr.MetadataOf(err))
	}
	_, _, err = a.download(newUUIDv7(), 0)
	expectErr(t, err, codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_FILE_NOT_FOUND)
	_, _, err = a.download("nope", 0)
	expectErr(t, err, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_ID)
}

func TestFileEmptyAndSmallChunks(t *testing.T) {
	e := newEnv(t, "")
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	f := a.upload("empty.txt", nil)
	if f.Header.ChunkCount != 1 || f.CiphertextSize != 16 {
		t.Fatalf("empty %v", f)
	}
	if got, _ := a.decryptDownload(f.Header.FileId, 0); len(got) != 0 {
		t.Fatal("empty file not empty")
	}
	// chunks down to MinChunkSize are allowed (clients use 1 MiB)
	plain := randBytes(3*MinChunkSize + 100)
	h, msgs := a.fileMsgs(1, "small.bin", plain, MinChunkSize)
	if _, err := a.uploadMsgs(msgs); err != nil {
		t.Fatal(err)
	}
	if got, _ := a.decryptDownload(h.FileId, 2); !bytes.Equal(got, plain[2*MinChunkSize:]) {
		t.Fatal("small chunk resume mismatch")
	}
	// smaller chunks only for single-chunk files
	_, msgs = a.fileMsgs(1, "tiny.bin", plain, 64)
	_, err := a.uploadMsgs(msgs)
	expectErr(t, err, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_FILE_HEADER)
	_, msgs = a.fileMsgs(1, "one.bin", plain[:64], 64)
	if _, err := a.uploadMsgs(msgs); err != nil {
		t.Fatal(err)
	}
}

func TestFileListPagination(t *testing.T) {
	clock := newFakeClock()
	e := newEnv(t, "", func(o *Options) { o.Now = clock.Now })
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	var ids []string
	for range 5 {
		ids = append(ids, a.upload("f", []byte("x")).Header.FileId)
		clock.Add(time.Second)
	}
	var got []string
	token := ""
	pages := 0
	for {
		r, err := a.listFiles(2, token)
		if err != nil {
			t.Fatal(err)
		}
		pages++
		for _, f := range r.Files {
			got = append(got, f.Header.FileId)
		}
		if r.UsedBytes != 5*store.MinFileCost {
			t.Fatalf("used %d", r.UsedBytes)
		}
		if token = r.NextPageToken; token == "" {
			break
		}
	}
	if pages != 3 || len(got) != 5 {
		t.Fatalf("pages %d got %v", pages, got)
	}
	for i := range got {
		if got[i] != ids[4-i] {
			t.Fatalf("order %v vs %v", got, ids)
		}
	}
	// exactly one full page: no next token
	if r, _ := a.listFiles(5, ""); len(r.Files) != 5 || r.NextPageToken != "" {
		t.Fatalf("full page %d %q", len(r.Files), r.NextPageToken)
	}
	for _, bad := range []string{"!!!", "AAAA", "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"} {
		_, err := a.listFiles(2, bad)
		expectErr(t, err, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_MALFORMED_REQUEST)
		if apierr.MetadataOf(err)["field"] != "page_token" {
			t.Fatal(apierr.MetadataOf(err))
		}
	}
}

func TestFileDelete(t *testing.T) {
	e := newEnv(t, "")
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	b := e.member("family", familyPW, "B")
	b.login()
	sa := a.subscribe(&bufferv1.SubscribeRequest{})
	sa.next(t)
	f := a.upload("doc", []byte("hello"))
	sa.waitFor(t, "added", func(ev *bufferv1.Event) bool { return ev.GetFileAdded() != nil })
	if _, err := e.files.DeleteFile(b.ctx(), &bufferv1.DeleteFileRequest{FileId: f.Header.FileId}); err != nil {
		t.Fatal(err)
	}
	ev := sa.waitFor(t, "deleted", func(ev *bufferv1.Event) bool { return ev.GetFileDeleted() != nil }).GetFileDeleted()
	if ev.FileId != f.Header.FileId || ev.Reason != bufferv1.FileDeletedReason_FILE_DELETED_REASON_USER || ev.DeletedByDeviceId != b.id {
		t.Fatalf("FileDeleted %v", ev)
	}
	_, _, err := a.download(f.Header.FileId, 0)
	expectErr(t, err, codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_FILE_NOT_FOUND)
	if ids, _ := e.blobs.List("family"); len(ids) != 0 {
		t.Fatalf("blob kept: %v", ids)
	}
	_, err = e.files.DeleteFile(a.ctx(), &bufferv1.DeleteFileRequest{FileId: f.Header.FileId})
	expectErr(t, err, codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_FILE_NOT_FOUND)
	_, err = e.files.DeleteFile(a.ctx(), &bufferv1.DeleteFileRequest{FileId: "x"})
	expectErr(t, err, codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_ID)
	if r := a.mustList(); len(r.Files) != 0 || r.UsedBytes != 0 {
		t.Fatalf("list after delete %v", r)
	}
}

func TestFileDeleteDuringDownload(t *testing.T) {
	e := newEnv(t, "")
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	plain := randBytes(3 * mib)
	f := a.upload("big", plain)
	st, err := e.files.Download(a.ctx(), &bufferv1.DownloadRequest{FileId: f.Header.FileId})
	if err != nil {
		t.Fatal(err)
	}
	if r, err := st.Recv(); err != nil || r.GetInfo() == nil {
		t.Fatal("no info", err)
	}
	if _, err := e.files.DeleteFile(a.ctx(), &bufferv1.DeleteFileRequest{FileId: f.Header.FileId}); err != nil {
		t.Fatal(err)
	}
	// the running stream MAY finish or fail with FILE_NOT_FOUND
	n := 0
	for {
		r, err := st.Recv()
		if err == io.EOF {
			break
		}
		if err != nil {
			expectErr(t, err, codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_FILE_NOT_FOUND)
			break
		}
		if r.GetChunk() == nil {
			t.Fatal("unexpected message")
		}
		n++
	}
	if n != 0 && n != 3 {
		t.Fatalf("partial stream without error: %d chunks", n)
	}
}

func TestFileNamespaceIsolation(t *testing.T) {
	e := newEnv(t, "")
	a := e.member("family", familyPW, "A")
	a.bootstrap()
	w := e.member("work", workPW, "W")
	w.bootstrap()
	sw := w.subscribe(&bufferv1.SubscribeRequest{})
	sw.next(t)
	f := a.upload("family-only", []byte("secret"))
	if r := w.mustList(); len(r.Files) != 0 || r.UsedBytes != 0 {
		t.Fatalf("work sees family files: %v", r)
	}
	_, _, err := w.download(f.Header.FileId, 0)
	expectErr(t, err, codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_FILE_NOT_FOUND)
	_, err = e.files.DeleteFile(w.ctx(), &bufferv1.DeleteFileRequest{FileId: f.Header.FileId})
	expectErr(t, err, codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_FILE_NOT_FOUND)
	// the same file id is independent per namespace
	_, msgs := w.fileMsgs(1, "w", []byte("work"), e2e.DefaultChunkSize)
	msgs[0].GetHeader().FileId = f.Header.FileId
	if _, err := w.uploadMsgs(msgs); err != nil {
		t.Fatalf("same id in other namespace: %v", err)
	}
	select {
	case ev := <-sw.events:
		if ev.GetFileAdded() != nil && ev.GetFileAdded().File.SenderDisplayName == "A" {
			t.Fatal("work got a family event")
		}
	case <-time.After(100 * time.Millisecond):
	}
	if got, _ := a.decryptDownload(f.Header.FileId, 0); string(got) != "secret" {
		t.Fatal("family file changed")
	}
}

func TestFileAuthRequired(t *testing.T) {
	e := newEnv(t, "")
	_, err := e.files.ListFiles(context.Background(), &bufferv1.ListFilesRequest{})
	expectErr(t, err, codes.Unauthenticated, bufferv1.ErrorReason_ERROR_REASON_TOKEN_MISSING)
	st, err := e.files.Upload(context.Background())
	if err == nil {
		_, err = st.CloseAndRecv()
	}
	expectErr(t, err, codes.Unauthenticated, bufferv1.ErrorReason_ERROR_REASON_TOKEN_MISSING)
	_, _, err = (&member{e: e, t: t, tokens: &bufferv1.TokenPair{AccessToken: "bogus"}}).download(newUUIDv7(), 0)
	expectErr(t, err, codes.Unauthenticated, bufferv1.ErrorReason_ERROR_REASON_TOKEN_INVALID)
}

func TestFileLimitsServed(t *testing.T) {
	e := newEnv(t, configJSON(`"limits":{"max_file_mb":5,"file_ttl_hours":2,"files_quota_mb":7}`, "family", familyPW))
	a := e.member("family", familyPW, "A")
	l := a.login().Limits
	if l.MaxFileBytes != 5*mib || l.FileTtlSeconds != 7200 || l.FilesQuotaBytes != 7*mib || l.MaxChunkSize != mib {
		t.Fatalf("limits %v", l)
	}
}

func TestFilesUnsupportedWithoutBlobStore(t *testing.T) {
	e := newEnv(t, "", func(o *Options) { o.Blobs = nil })
	a := e.member("family", familyPW, "A")
	l := a.login().Limits
	if l.MaxFileBytes != 0 || l.FileTtlSeconds != 0 || l.FilesQuotaBytes != 0 {
		t.Fatalf("limits %v", l)
	}
	_, err := a.listFiles(0, "")
	if status.Code(err) != codes.Unimplemented {
		t.Fatalf("expected UNIMPLEMENTED, got %v", err)
	}
	e.srv.Sweep(context.Background()) // must not touch files
}
