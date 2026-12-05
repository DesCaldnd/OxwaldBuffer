package service

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/binary"
	"errors"
	"io"
	"syscall"
	"time"

	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"
	"google.golang.org/protobuf/types/known/timestamppb"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/apierr"
	"buffer/server/internal/blobstore"
	"buffer/server/internal/config"
	"buffer/server/internal/hub"
	"buffer/server/internal/store"
	"buffer/server/internal/validate"
	"buffer/server/pkg/e2e"
)

// ListFiles page sizes (CONTRACT.md §11).
const (
	DefaultFilesPageSize = 100
	MaxFilesPageSize     = 500
)

// FileService implements bufferv1.FileServiceServer (CONTRACT.md §11).
type FileService struct {
	bufferv1.UnimplementedFileServiceServer
	s *Server
}

func (s *Server) filesEnabled() bool { return s.opts.Blobs != nil }

func errFileHeader(field string) error {
	return apierr.New(codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_FILE_HEADER, "invalid file header", "field", field)
}

func errFileMeta(field string) error {
	return apierr.New(codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_FILE_META, "invalid file meta", "field", field)
}

func errFileExists() error {
	return apierr.New(codes.AlreadyExists, bufferv1.ErrorReason_ERROR_REASON_FILE_ALREADY_EXISTS, "file already exists")
}

func errFileNotFound() error {
	return apierr.New(codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_FILE_NOT_FOUND, "file not found")
}

func errStorageFull() error {
	return apierr.New(codes.ResourceExhausted, bufferv1.ErrorReason_ERROR_REASON_STORAGE_FULL, "server storage full")
}

// blobError maps a blob store failure: out of disk space → STORAGE_FULL
// (the caller's deferred Abort removes the temporary blob), else INTERNAL.
func (s *Server) blobError(ctx context.Context, what string, err error) error {
	if errors.Is(err, blobstore.ErrNoSpace) || errors.Is(err, syscall.ENOSPC) {
		s.opts.Log.WarnContext(ctx, "file upload rejected: storage full", "stage", what, "error", err.Error())
		return errStorageFull()
	}
	return s.internal(ctx, what, err)
}

// blobLimiter is implemented by blob stores with live placement settings
// (blobstore.Tiered).
type blobLimiter interface{ SetLimits(blobstore.Limits) }

func (s *Server) applyBlobLimits(c *config.Config) {
	if l, ok := s.opts.Blobs.(blobLimiter); ok {
		l.SetLimits(blobstore.Limits{LargeThreshold: c.LargeFileThresholdBytes(), MinFree: c.MinFreeDiskBytes()})
	}
}

func fileTTL(c *config.Config, ns string) time.Duration { return c.EffectiveLimits(ns).FileTTL() }

// fileCutoff: files received at or before it are expired (expires_at <= now).
func (s *Server) fileCutoff(ns string) time.Time { return s.now().Add(-fileTTL(s.Config(), ns)) }

// validateFileHeader checks a FileHeader (CONTRACT.md §11 "Upload") except
// the epoch, existence and quota, which need the namespace lock.
func (s *Server) validateFileHeader(p Principal, h *bufferv1.FileHeader) error {
	switch {
	case !validate.UUIDv7(h.FileId):
		return apierr.InvalidID("file_id")
	case h.SenderDeviceId != p.DeviceID:
		return apierr.New(codes.PermissionDenied, bufferv1.ErrorReason_ERROR_REASON_SENDER_MISMATCH, "sender is not the caller")
	}
	if limit := s.Config().EffectiveLimits(p.Namespace).MaxFileBytes(); h.PlaintextSize > limit {
		return apierr.New(codes.ResourceExhausted, bufferv1.ErrorReason_ERROR_REASON_FILE_TOO_LARGE, "file too large",
			"max_bytes", itoa(limit))
	}
	switch {
	case h.ChunkSize == 0 || h.ChunkSize > MaxChunkSize:
		return errFileHeader("chunk_size")
	case uint64(h.ChunkCount) != e2e.ChunkCount(h.PlaintextSize, h.ChunkSize):
		return errFileHeader("chunk_count")
	case h.ChunkCount > 1 && h.ChunkSize < MinChunkSize:
		return errFileHeader("chunk_size")
	case len(h.NoncePrefix) != e2e.NoncePrefixSize:
		return errFileHeader("nonce_prefix")
	case h.CreatedAt == nil || h.CreatedAt.Nanos < 0 || h.CreatedAt.Nanos > 999_999_999:
		return errFileHeader("created_at")
	case len(h.MetaNonce) != e2e.NonceSize:
		return errFileMeta("meta_nonce")
	case len(h.EncryptedMeta) < e2e.MinEncryptedMetaBytes || len(h.EncryptedMeta) > e2e.MaxEncryptedMetaBytes:
		return errFileMeta("encrypted_meta")
	}
	return nil
}

// fileChunkLen is the exact ciphertext length of chunk i.
func fileChunkLen(size uint64, chunkSize, count, i uint32) int {
	if i+1 < count {
		return int(chunkSize) + e2e.TagSize
	}
	return int(size-uint64(count-1)*uint64(chunkSize)) + e2e.TagSize
}

func ciphertextSize(size uint64, count uint32) uint64 { return size + uint64(count)*e2e.TagSize }

// reserveFile checks epoch, id uniqueness (committed files, in-flight and
// kept partial uploads), file count and quota, and registers an active
// upload holding the file's quota cost (store.FileCost: ciphertext size, at
// least store.MinFileCost). The reservation ends with removeUpload (after the
// metadata of a successful upload is stored) or when a kept partial is
// discarded.
func (s *Server) reserveFile(ctx context.Context, p Principal, h *bufferv1.FileHeader) (*upload, error) {
	ns := p.Namespace
	defer s.lock(ns)()
	st, err := s.opts.Store.GetNamespace(ns)
	if err != nil {
		return nil, s.internal(ctx, "upload state", err)
	}
	if st.CurrentEpoch == 0 || h.Epoch != st.CurrentEpoch || (s.opts.Pass != nil && st.RotationRequired) {
		return nil, errStaleEpoch(st.CurrentEpoch)
	}
	if _, err := s.opts.Store.GetFile(ns, h.FileId); err == nil {
		return nil, errFileExists()
	} else if !errors.Is(err, store.ErrNotFound) {
		return nil, s.internal(ctx, "upload get", err)
	}
	count, stored, err := s.opts.Store.FilesUsage(ns, s.fileCutoff(ns))
	if err != nil {
		return nil, s.internal(ctx, "upload usage", err)
	}
	quota := s.Config().EffectiveLimits(ns).FilesQuotaBytes()
	cost := store.FileCost(h.PlaintextSize, h.ChunkCount)
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.uploads[uploadKey(ns, h.FileId)] != nil {
		return nil, errFileExists()
	}
	used := stored + s.reserved[ns]
	if used+cost > quota || count+s.reservedFiles[ns] >= MaxFilesPerNamespace {
		return nil, apierr.New(codes.ResourceExhausted, bufferv1.ErrorReason_ERROR_REASON_FILES_QUOTA_EXCEEDED, "files quota exceeded",
			"quota_bytes", itoa(quota), "used_bytes", itoa(used), "max_files", itoa(MaxFilesPerNamespace))
	}
	u := &upload{ns: ns, id: h.FileId, device: p.DeviceID, header: h, cost: cost, active: true, lastActivity: s.now()}
	s.addUpload(u)
	return u, nil
}

// Upload implements FileService: a new upload (header first) or the resume
// of a kept partial upload (resume first, CONTRACT.md §13.8).
func (f *FileService) Upload(stream bufferv1.FileService_UploadServer) error {
	s := f.s
	p, err := mustPrincipal(stream.Context())
	if err != nil {
		return err
	}
	ctx, cancel := context.WithCancel(stream.Context())
	defer cancel()
	r := newStreamReceiver(ctx, stream.Recv, s.opts.PushIdleTimeout, "upload")
	first, err := r.recv()
	if err == io.EOF || (err == nil && first.GetHeader() == nil && first.GetResume() == nil) {
		return errFileHeader("header")
	} else if err != nil {
		return err
	}
	if rs := first.GetResume(); rs != nil {
		return s.resumeUpload(ctx, cancel, stream, r, p, rs)
	}
	h := first.GetHeader()
	if err := s.validateFileHeader(p, h); err != nil {
		return err
	}
	u, err := s.reserveFile(ctx, p, h)
	if err != nil {
		return err
	}
	s.mu.Lock()
	u.cancel = cancel
	if u.dropped {
		cancel()
	}
	s.mu.Unlock()
	// Tier choice and free-space check happen here, after the quota check.
	var up blobstore.Upload
	if rs := s.resumeStore(); rs != nil && s.resumeWindow(p.Namespace) > 0 && s.canResume(p) {
		var meta []byte
		if meta, err = encodePartialMeta(u, u.lastActivity); err == nil {
			up, err = rs.CreatePartial(p.Namespace, h.FileId, blobHint(h), meta)
		}
		s.mu.Lock()
		u.resumable = err == nil
		s.mu.Unlock()
	} else {
		up, err = s.opts.Blobs.Create(p.Namespace, h.FileId, blobHint(h))
	}
	if err != nil {
		s.removeUpload(u)
		return s.blobError(ctx, "upload create", err)
	}
	return s.runUpload(ctx, stream, r, p, u, up)
}

// brokenStream marks a transport-level end of an upload stream (client
// cancel, connection loss, idle timeout): a resumable upload is kept.
type brokenStream struct{ err error }

func (b brokenStream) Error() string { return b.err.Error() }
func (b brokenStream) Unwrap() error { return b.err }

// runUpload receives the chunks (from u.next on) and the optional signature,
// then commits. Every error discards the upload, except a broken stream of
// a resumable upload, which keeps it as a partial.
func (s *Server) runUpload(ctx context.Context, stream bufferv1.FileService_UploadServer, r *streamReceiver[*bufferv1.UploadRequest], p Principal, u *upload, up blobstore.Upload) error {
	// A small upload received in one stream is also written to the hot
	// cache (a resumed one is cached by its first download).
	var collected [][]byte
	var collect *[][]byte
	s.mu.Lock()
	fromStart := u.next == 0
	s.mu.Unlock()
	if fromStart && s.cacheableFile(ciphertextSize(u.header.PlaintextSize, u.header.ChunkCount)) {
		collect = &collected
	}
	sig, next, err := s.receiveFileChunks(ctx, r, u, up, collect)
	var broken brokenStream
	if errors.As(err, &broken) {
		s.keepPartial(ctx, u, up, next)
		if errors.Is(broken.err, context.Canceled) || errors.Is(broken.err, context.DeadlineExceeded) {
			if stream.Context().Err() == nil {
				if err := s.recheck(stream.Context(), p); err != nil {
					return err
				}
			}
			return status.FromContextError(broken.err).Err()
		}
		return broken.err
	} else if err != nil {
		s.discardUpload(ctx, u, up)
		return err
	}
	info, meta, err := s.commitFile(ctx, p, u, up, sig)
	var failed blobCommitFailed
	if errors.As(err, &failed) {
		// Transient (S3 unreachable, …): a resumable upload stays complete
		// on disk; resuming at next_chunk == chunk_count retries the commit.
		s.keepPartial(ctx, u, up, u.header.ChunkCount)
		if ctx.Err() != nil {
			if stream.Context().Err() == nil {
				if err := s.recheck(stream.Context(), p); err != nil {
					return err
				}
			}
			return status.FromContextError(ctx.Err()).Err()
		}
		return failed.err
	} else if err != nil {
		s.discardUpload(ctx, u, up) // Abort is a no-op after a blob commit
		return err
	}
	s.removeUpload(u)
	if collect != nil {
		s.cachePutFile(meta, collected)
	}
	return stream.SendAndClose(&bufferv1.UploadResponse{File: info})
}

// receiveFileChunks streams the chunks u.next … chunk_count-1 into up, then
// accepts one optional signature trailer, then expects the client's
// half-close. next is the number of chunks fully written. A non-nil collect
// receives the chunks too.
func (s *Server) receiveFileChunks(ctx context.Context, r *streamReceiver[*bufferv1.UploadRequest], u *upload, up blobstore.Upload, collect *[][]byte) (sig []byte, next uint32, err error) {
	h := u.header
	s.mu.Lock()
	i := u.next
	s.mu.Unlock()
	for ; ; i++ {
		m, err := r.recv()
		if err == io.EOF {
			if i != h.ChunkCount {
				return nil, i, errSequence("missing chunks")
			}
			return sig, i, nil
		}
		if err != nil { // transport error, client cancel or idle timeout
			return nil, i, brokenStream{err}
		}
		if ts := m.GetSignature(); ts != nil {
			switch {
			case i != h.ChunkCount || sig != nil:
				return nil, i, errSequence("unexpected signature")
			case len(ts.Signature) != e2e.SignatureSize:
				return nil, i, apierr.New(codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_SIGNATURE, "invalid signature", "field", "signature")
			}
			sig = bytes.Clone(ts.Signature)
			i-- // not a chunk
			continue
		}
		ch := m.GetChunk()
		switch {
		case ch == nil:
			return nil, i, errSequence("unexpected message after header")
		case i >= h.ChunkCount:
			return nil, i, errSequence("too many chunks")
		case ch.Index != i:
			return nil, i, errSequence("chunk out of order")
		case ch.IsLast != (i+1 == h.ChunkCount):
			return nil, i, errSequence("wrong is_last")
		case len(ch.Ciphertext) != fileChunkLen(h.PlaintextSize, h.ChunkSize, h.ChunkCount, i):
			return nil, i, errSequence("wrong chunk length")
		}
		if _, err := up.Write(ch.Ciphertext); err != nil {
			return nil, i, s.blobError(ctx, "upload write", err)
		}
		if collect != nil {
			*collect = append(*collect, ch.Ciphertext)
		}
		s.noteChunk(u, i+1)
	}
}

// blobCommitFailed: the blob commit failed for a reason other than an
// existing blob; the uploaded data is intact (runUpload keeps a resumable
// upload).
type blobCommitFailed struct{ err error }

func (b blobCommitFailed) Error() string { return b.err.Error() }
func (b blobCommitFailed) Unwrap() error { return b.err }

// commitFile publishes a fully received upload: blob commit (fsync +
// atomic link, or the S3 upload), metadata record, FileAdded.
func (s *Server) commitFile(ctx context.Context, p Principal, u *upload, up blobstore.Upload, sig []byte) (*bufferv1.FileInfo, store.FileMeta, error) {
	h := u.header
	if err := blobstore.CommitUpload(ctx, up); errors.Is(err, blobstore.ErrExists) {
		return nil, store.FileMeta{}, errFileExists()
	} else if err != nil {
		return nil, store.FileMeta{}, blobCommitFailed{s.blobError(ctx, "upload commit", err)}
	}
	defer s.lock(p.Namespace)()
	s.mu.Lock()
	dropped := u.dropped
	s.mu.Unlock()
	if dropped {
		s.deleteBlob(ctx, p.Namespace, h.FileId, up.Tier())
		return nil, store.FileMeta{}, status.Error(codes.Canceled, "upload canceled")
	}
	// The sender may have been revoked (or logged out) and the key rotated
	// during the upload.
	if err := s.commitFileCheck(ctx, p, h); err != nil {
		s.deleteBlob(ctx, p.Namespace, h.FileId, up.Tier())
		return nil, store.FileMeta{}, err
	}
	now := s.now()
	s.mu.Lock()
	if last := s.lastFile[p.Namespace]; !now.After(last) {
		now = last.Add(time.Nanosecond)
	}
	s.lastFile[p.Namespace] = now
	s.mu.Unlock()
	meta := store.FileMeta{
		Namespace: p.Namespace, ID: h.FileId, Epoch: h.Epoch, SenderID: h.SenderDeviceId, PlaintextSize: h.PlaintextSize,
		ChunkSize: h.ChunkSize, ChunkCount: h.ChunkCount, NoncePrefix: h.NoncePrefix,
		CreatedAtSeconds: h.CreatedAt.Seconds, CreatedAtNanos: h.CreatedAt.Nanos,
		MetaNonce: h.MetaNonce, EncryptedMeta: h.EncryptedMeta,
		ReceivedAt: now, CiphertextSize: ciphertextSize(h.PlaintextSize, h.ChunkCount), Tier: up.Tier(),
		Signature: sig,
	}
	if err := s.opts.Store.PutFile(meta); err != nil {
		s.deleteBlob(ctx, p.Namespace, h.FileId, up.Tier())
		if errors.Is(err, store.ErrExists) {
			return nil, store.FileMeta{}, errFileExists()
		}
		return nil, store.FileMeta{}, s.internal(ctx, "upload put", err)
	}
	info := s.fileInfo(meta)
	ev := event(now)
	ev.Payload = &bufferv1.Event_FileAdded{FileAdded: &bufferv1.FileAdded{File: info}}
	s.publish(p.Namespace, ev, hub.Target{})
	s.recordMetric(ctx, p, "buffer.files_transferred_bytes", float64(meta.PlaintextSize), "")
	s.opts.Log.DebugContext(ctx, "file stored", "namespace", p.Namespace, "file", h.FileId, "bytes", meta.CiphertextSize, "tier", meta.Tier)
	return info, meta, nil
}

func (s *Server) commitFileCheck(ctx context.Context, p Principal, h *bufferv1.FileHeader) error {
	if err := s.recheckLocked(ctx, p); err != nil {
		return err
	}
	st, err := s.opts.Store.GetNamespace(p.Namespace)
	if err != nil {
		return s.internal(ctx, "commit state", err)
	}
	if h.Epoch != st.CurrentEpoch || (s.opts.Pass != nil && st.RotationRequired) {
		return errStaleEpoch(st.CurrentEpoch)
	}
	return nil
}

func fileHeaderProto(m store.FileMeta) *bufferv1.FileHeader {
	return &bufferv1.FileHeader{
		FileId: m.ID, Epoch: m.Epoch, SenderDeviceId: m.SenderID, PlaintextSize: m.PlaintextSize,
		ChunkSize: m.ChunkSize, ChunkCount: m.ChunkCount, NoncePrefix: m.NoncePrefix,
		CreatedAt: &timestamppb.Timestamp{Seconds: m.CreatedAtSeconds, Nanos: m.CreatedAtNanos},
		MetaNonce: m.MetaNonce, EncryptedMeta: m.EncryptedMeta,
	}
}

// fileInfo converts file metadata; expires_at uses the current TTL.
func (s *Server) fileInfo(m store.FileMeta) *bufferv1.FileInfo {
	return s.fileInfoWith(m, s.lookupSender)
}

func (s *Server) fileInfoWith(m store.FileMeta, senders senderLookup) *bufferv1.FileInfo {
	snd := senders(m.Namespace, m.SenderID)
	return &bufferv1.FileInfo{
		Header: fileHeaderProto(m), ReceivedAt: ts(m.ReceivedAt), ExpiresAt: ts(m.ReceivedAt.Add(fileTTL(s.Config(), m.Namespace))),
		CiphertextSize: m.CiphertextSize, Signed: len(m.Signature) > 0,
		SenderDisplayName: snd.name, SenderPlatform: snd.platform,
	}
}

// liveFile returns a non-expired file or FILE_NOT_FOUND.
func (s *Server) liveFile(ctx context.Context, ns, id string) (store.FileMeta, error) {
	if !validate.UUIDv7(id) {
		return store.FileMeta{}, apierr.InvalidID("file_id")
	}
	m, err := s.opts.Store.GetFile(ns, id)
	if errors.Is(err, store.ErrNotFound) {
		return m, errFileNotFound()
	} else if err != nil {
		return m, s.internal(ctx, "get file", err)
	}
	if !m.ReceivedAt.After(s.fileCutoff(ns)) {
		return m, errFileNotFound()
	}
	return m, nil
}

// Download implements FileService: FileInfo, then chunks from from_chunk,
// read from the blob one chunk at a time (gRPC flow control bounds memory).
func (f *FileService) Download(req *bufferv1.DownloadRequest, stream bufferv1.FileService_DownloadServer) (result error) {
	s := f.s
	ctx := stream.Context()
	p, err := mustPrincipal(ctx)
	if err != nil {
		return err
	}
	m, err := s.liveFile(ctx, p.Namespace, req.FileId)
	if err != nil {
		return err
	}
	if req.FromChunk >= m.ChunkCount {
		return apierr.Malformed("from_chunk")
	}
	defer func() {
		if result == nil {
			s.recordDirection(ctx, p, m.SenderID)
		}
	}()
	if chunks, ok, err := s.fileChunks(ctx, m); ok {
		// Small file (hot cache on): served from memory.
		if errors.Is(err, blobstore.ErrNotFound) {
			return errFileNotFound()
		} else if err != nil {
			return s.internal(ctx, "download read", err)
		}
		return s.sendFile(stream, req, m, chunks)
	}
	off := int64(req.FromChunk) * (int64(m.ChunkSize) + e2e.TagSize)
	rd, err := s.opts.Blobs.Open(p.Namespace, m.ID, off)
	if errors.Is(err, blobstore.ErrNotFound) {
		return errFileNotFound()
	} else if err != nil {
		return s.internal(ctx, "download open", err)
	}
	defer func() { _ = rd.Close() }()
	if err := stream.Send(&bufferv1.DownloadResponse{Msg: &bufferv1.DownloadResponse_Info{Info: s.fileInfo(m)}}); err != nil {
		return err
	}
	for i := req.FromChunk; i < m.ChunkCount; i++ {
		// A fresh buffer per message: gRPC may use a sent message lazily.
		buf := make([]byte, fileChunkLen(m.PlaintextSize, m.ChunkSize, m.ChunkCount, i))
		if _, err := io.ReadFull(rd, buf); err != nil {
			return s.internal(ctx, "download read", err)
		}
		msg := &bufferv1.EncryptedChunk{Index: i, IsLast: i+1 == m.ChunkCount, Ciphertext: buf}
		if err := stream.Send(&bufferv1.DownloadResponse{Msg: &bufferv1.DownloadResponse_Chunk{Chunk: msg}}); err != nil {
			return err
		}
	}
	if req.IncludeSignature && len(m.Signature) > 0 {
		sig := &bufferv1.ContentSignature{Signature: m.Signature}
		return stream.Send(&bufferv1.DownloadResponse{Msg: &bufferv1.DownloadResponse_Signature{Signature: sig}})
	}
	return nil
}

// sendFile sends FileInfo, chunks[from_chunk:] and the optional signature.
func (s *Server) sendFile(stream bufferv1.FileService_DownloadServer, req *bufferv1.DownloadRequest, m store.FileMeta, chunks [][]byte) error {
	if err := stream.Send(&bufferv1.DownloadResponse{Msg: &bufferv1.DownloadResponse_Info{Info: s.fileInfo(m)}}); err != nil {
		return err
	}
	for i := req.FromChunk; i < m.ChunkCount; i++ {
		msg := &bufferv1.EncryptedChunk{Index: i, IsLast: i+1 == m.ChunkCount, Ciphertext: chunks[i]}
		if err := stream.Send(&bufferv1.DownloadResponse{Msg: &bufferv1.DownloadResponse_Chunk{Chunk: msg}}); err != nil {
			return err
		}
	}
	if req.IncludeSignature && len(m.Signature) > 0 {
		sig := &bufferv1.ContentSignature{Signature: m.Signature}
		return stream.Send(&bufferv1.DownloadResponse{Msg: &bufferv1.DownloadResponse_Signature{Signature: sig}})
	}
	return nil
}

// Page tokens are base64url(u64 received_at unix nanos || file_id).
func encodeFileToken(pos store.FilePos) string {
	b := binary.BigEndian.AppendUint64(nil, uint64(pos.ReceivedAt.UnixNano()))
	return base64.RawURLEncoding.EncodeToString(append(b, pos.ID...))
}

func decodeFileToken(tok string) (store.FilePos, bool) {
	b, err := base64.RawURLEncoding.DecodeString(tok)
	if err != nil || len(b) <= 8 || !validate.UUIDv7(string(b[8:])) {
		return store.FilePos{}, false
	}
	return store.FilePos{ReceivedAt: time.Unix(0, int64(binary.BigEndian.Uint64(b[:8]))).UTC(), ID: string(b[8:])}, true
}

// ListFiles implements FileService.
func (f *FileService) ListFiles(ctx context.Context, req *bufferv1.ListFilesRequest) (*bufferv1.ListFilesResponse, error) {
	s := f.s
	p, err := mustPrincipal(ctx)
	if err != nil {
		return nil, err
	}
	size := int(req.PageSize)
	if size == 0 {
		size = DefaultFilesPageSize
	}
	size = min(size, MaxFilesPageSize)
	var after store.FilePos
	if req.PageToken != "" {
		var ok bool
		if after, ok = decodeFileToken(req.PageToken); !ok {
			return nil, apierr.Malformed("page_token")
		}
	}
	cutoff := s.fileCutoff(p.Namespace)
	metas, err := s.opts.Store.ListFiles(p.Namespace, after, cutoff, size+1)
	if err != nil {
		return nil, s.internal(ctx, "list files", err)
	}
	resp := &bufferv1.ListFilesResponse{QuotaBytes: s.Config().EffectiveLimits(p.Namespace).FilesQuotaBytes()}
	if len(metas) > size {
		metas = metas[:size]
		resp.NextPageToken = encodeFileToken(metas[size-1].Pos())
	}
	senders := s.cachedSenders()
	for _, m := range metas {
		resp.Files = append(resp.Files, s.fileInfoWith(m, senders))
	}
	_, stored, err := s.opts.Store.FilesUsage(p.Namespace, cutoff)
	if err != nil {
		return nil, s.internal(ctx, "files usage", err)
	}
	s.mu.Lock()
	resp.UsedBytes = stored + s.reserved[p.Namespace]
	s.mu.Unlock()
	return resp, nil
}

// DeleteFile implements FileService.
func (f *FileService) DeleteFile(ctx context.Context, req *bufferv1.DeleteFileRequest) (*bufferv1.DeleteFileResponse, error) {
	s := f.s
	p, err := mustPrincipal(ctx)
	if err != nil {
		return nil, err
	}
	if req.GetPartialUploadOnly() {
		if !validate.UUIDv7(req.GetFileId()) {
			return nil, apierr.InvalidID("file_id")
		}
		defer s.lock(p.Namespace)()
		s.abortPartial(ctx, p, req.GetFileId())
		return &bufferv1.DeleteFileResponse{}, nil
	}
	if _, err := s.liveFile(ctx, p.Namespace, req.FileId); err != nil {
		if apierr.ReasonOf(err) == bufferv1.ErrorReason_ERROR_REASON_FILE_NOT_FOUND {
			// Not a file (yet): a cancelled upload of the caller releases
			// its kept partial and reservation (still FILE_NOT_FOUND).
			s.abortPartial(ctx, p, req.FileId)
		}
		return nil, err
	}
	unlock := s.lock(p.Namespace)
	m, err := s.opts.Store.DeleteFile(p.Namespace, req.FileId)
	unlock()
	if errors.Is(err, store.ErrNotFound) {
		return nil, errFileNotFound()
	} else if err != nil {
		return nil, s.internal(ctx, "delete file", err)
	}
	s.cacheDropFiles(p.Namespace, req.FileId)
	s.deleteBlob(ctx, p.Namespace, req.FileId, m.Tier)
	s.publishFileDeleted(p.Namespace, req.FileId, bufferv1.FileDeletedReason_FILE_DELETED_REASON_USER, p.DeviceID)
	s.fileDeleted(ctx, p.Namespace)
	return &bufferv1.DeleteFileResponse{}, nil
}

// tierDeleter is implemented by blob stores with several tiers
// (blobstore.Tiered).
type tierDeleter interface {
	DeleteOnTier(tier, ns, id string) error
}

// deleteBlob removes a blob from its recorded tier ("" = every tier).
func (s *Server) deleteBlob(ctx context.Context, ns, id, tier string) {
	var err error
	if td, ok := s.opts.Blobs.(tierDeleter); ok && tier != "" {
		err = td.DeleteOnTier(tier, ns, id)
	} else {
		err = s.opts.Blobs.Delete(ns, id)
	}
	if err != nil {
		s.opts.Log.ErrorContext(ctx, "deleting file blob", "namespace", ns, "file", id, "error", err.Error())
	}
}

func (s *Server) publishFileDeleted(ns, id string, reason bufferv1.FileDeletedReason, by string) {
	ev := event(s.now())
	ev.Payload = &bufferv1.Event_FileDeleted{FileDeleted: &bufferv1.FileDeleted{FileId: id, Reason: reason, DeletedByDeviceId: by}}
	s.publish(ns, ev, hub.Target{})
}

// sweepFiles deletes the expired files of ns (FileDeleted TTL, published only
// for configured namespaces) and its expired partial uploads (all partial
// uploads of a namespace removed from the config). It runs under the
// namespace lock and returns the expired files, whose blobs the caller
// deletes (deleteSweptBlobs) after releasing the lock: a slow tier (S3)
// must not block the namespace.
func (s *Server) sweepFiles(ctx context.Context, ns string, configured bool, now time.Time) []store.FileMeta {
	if !s.filesEnabled() {
		return nil
	}
	if configured {
		s.partialsSwept(s.sweepPartials(ctx, ns, now))
	} else {
		s.partialsSwept(s.dropPartials(ctx, ns, ""))
	}
	expired, err := s.opts.Store.ExpireFiles(ns, now.Add(-fileTTL(s.Config(), ns)))
	if err != nil {
		s.opts.Log.ErrorContext(ctx, "expiring files", "namespace", ns, "error", err.Error())
	}
	for _, m := range expired {
		s.cacheDropFiles(ns, m.ID)
		if configured {
			s.publishFileDeleted(ns, m.ID, bufferv1.FileDeletedReason_FILE_DELETED_REASON_TTL, "")
		}
	}
	if len(expired) > 0 {
		s.opts.Log.InfoContext(ctx, "expired files deleted", "namespace", ns, "count", len(expired))
	}
	return expired
}

// deleteSweptBlobs removes the blobs of files expired by sweepFiles.
func (s *Server) deleteSweptBlobs(ctx context.Context, ns string, files []store.FileMeta) {
	for _, m := range files {
		s.deleteBlob(ctx, ns, m.ID, m.Tier)
	}
}

// purgeNamespaceFiles removes every blob of a namespace whose data was
// deleted; files are reported as FileDeleted NAMESPACE_REMOVED (logged; the
// namespace's streams are already closed).
func (s *Server) purgeNamespaceFiles(ctx context.Context, ns string, files []store.FileMeta) {
	if !s.filesEnabled() {
		return
	}
	s.dropPartials(ctx, ns, "")
	if err := s.opts.Blobs.DeleteNamespace(ns); err != nil {
		s.opts.Log.ErrorContext(ctx, "deleting file blobs of removed namespace", "namespace", ns, "error", err.Error())
	}
	reason := bufferv1.FileDeletedReason_FILE_DELETED_REASON_NAMESPACE_REMOVED
	for _, m := range files {
		s.publishFileDeleted(ns, m.ID, reason, "")
		s.opts.Log.InfoContext(ctx, "file deleted", "namespace", ns, "file", m.ID, "reason", reason.String())
	}
}

// ReconcileFiles runs at startup (before serving): it removes committed blobs
// without metadata (crash between blob commit and metadata write, or after
// a metadata delete) and metadata whose blob is missing, then reloads the
// kept partial uploads (reloadPartials). Orphaned temporary uploads are
// already removed by the blob store itself.
func (s *Server) ReconcileFiles(ctx context.Context) error {
	if !s.filesEnabled() {
		return nil
	}
	names, err := s.opts.Store.ListNamespaces()
	if err != nil {
		return err
	}
	// Only names the server could have written are reconciled: a shared
	// bucket (S3 prefix "") may hold other objects, which must never be
	// deleted.
	known := map[string]bool{}
	for _, ns := range names {
		known[ns] = true
	}
	for _, ns := range s.Config().Namespaces {
		known[ns.Name] = true
	}
	nss, err := s.opts.Blobs.Namespaces()
	if err != nil {
		return err
	}
	for _, ns := range nss {
		if !known[ns] {
			continue
		}
		ids, err := s.opts.Blobs.List(ns)
		if err != nil {
			return err
		}
		for _, id := range ids {
			if !validate.UUIDv7(id) {
				continue
			}
			if _, err := s.opts.Store.GetFile(ns, id); errors.Is(err, store.ErrNotFound) {
				s.opts.Log.WarnContext(ctx, "removing orphaned file blob", "namespace", ns, "file", id)
				s.deleteBlob(ctx, ns, id, "")
			} else if err != nil {
				return err
			}
		}
	}
	for _, ns := range names {
		files, err := s.opts.Store.ListFiles(ns, store.FilePos{}, time.Time{}, 0)
		if err != nil {
			return err
		}
		for _, m := range files {
			rd, err := s.opts.Blobs.Open(ns, m.ID, 0)
			if err == nil {
				_ = rd.Close()
				continue
			}
			if !errors.Is(err, blobstore.ErrNotFound) {
				return err
			}
			s.opts.Log.WarnContext(ctx, "removing file whose blob is missing", "namespace", ns, "file", m.ID)
			if _, err := s.opts.Store.DeleteFile(ns, m.ID); err != nil && !errors.Is(err, store.ErrNotFound) {
				return err
			}
			s.cacheDropFiles(ns, m.ID)
		}
	}
	return s.reloadPartials(ctx)
}
