package service

import (
	"context"
	"encoding/json"
	"errors"
	"time"

	"google.golang.org/grpc/codes"
	"google.golang.org/protobuf/proto"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/apierr"
	"buffer/server/internal/blobstore"
	"buffer/server/internal/config"
	"buffer/server/internal/store"
	"buffer/server/internal/validate"
	"buffer/server/pkg/e2e"
)

// Resumable file uploads (contract v1.2, CONTRACT.md §13.8).
//
// Every upload holds an *upload entry in Server.uploads from the header until
// it is committed or discarded; the entry carries the quota reservation.
// With resume enabled (limits.upload_resume_hours > 0 and a blob store
// implementing blobstore.Resumable) the blob is written to the store's
// durable partial area. When the stream breaks (transport error, client
// cancel without half-close, idle timeout) the blob is truncated to the last
// complete chunk and kept, together with its header, owner and last
// activity (blob meta, see partialMeta), until last activity + resume
// window. Validation errors, STALE_EPOCH, STORAGE_FULL etc. still discard
// everything. Partials are reloaded at startup (ReconcileFiles), expired by
// the janitor, and dropped when their device is revoked or their namespace
// removed.

// upload is an in-flight upload or a kept partial upload (s.mu guards the
// mutable fields).
type upload struct {
	ns, id, device string
	header         *bufferv1.FileHeader
	cost           uint64
	// resumable: the blob lives in the partial area (CreatePartial).
	resumable bool
	// active: a stream is writing the blob.
	active bool
	// next: chunks written so far (durable once the stream ended).
	next         uint32
	lastActivity time.Time
	// dropped: removed (device revoked, namespace removed) while active; the
	// stream discards the blob when it ends.
	dropped bool
	cancel  context.CancelFunc
}

func uploadKey(ns, id string) string { return ns + "\x00" + id }

// partialMeta is the durable state of a partial upload (blob meta).
type partialMeta struct {
	V            int    `json:"v"`
	Device       string `json:"device"`
	Header       []byte `json:"header"` // deterministic proto encoding of the FileHeader
	LastActivity int64  `json:"last_activity_unix_nano"`
}

func encodePartialMeta(u *upload, last time.Time) ([]byte, error) {
	h, err := proto.MarshalOptions{Deterministic: true}.Marshal(u.header)
	if err != nil {
		return nil, err
	}
	return json.Marshal(partialMeta{V: 1, Device: u.device, Header: h, LastActivity: last.UnixNano()})
}

func decodePartialMeta(b []byte) (partialMeta, *bufferv1.FileHeader, error) {
	var m partialMeta
	if err := json.Unmarshal(b, &m); err != nil {
		return m, nil, err
	}
	if m.V != 1 {
		return m, nil, errors.New("unknown partial meta version")
	}
	h := &bufferv1.FileHeader{}
	if err := proto.Unmarshal(m.Header, h); err != nil {
		return m, nil, err
	}
	return m, h, nil
}

// uploadResumeWindow is how long a partial upload is kept after its last
// activity in ns (0 = resume disabled), from the namespace's effective
// limits (CONTRACT.md §13.7).
func uploadResumeWindow(c *config.Config, ns string) time.Duration {
	return c.EffectiveLimits(ns).UploadResume()
}

// resumeStore returns the blob store's Resumable side (nil if unsupported).
func (s *Server) resumeStore() blobstore.Resumable {
	r, _ := s.opts.Blobs.(blobstore.Resumable)
	return r
}

// resumeWindow is the effective resume window of ns (0 = disabled).
func (s *Server) resumeWindow(ns string) time.Duration {
	if s.resumeStore() == nil {
		return 0
	}
	return uploadResumeWindow(s.Config(), ns)
}

// canResume reports whether the caller's client resumes interrupted uploads
// (client_version ≥ 1.4.0). Older clients retry with a new file_id (v1.1),
// so keeping their partials would only hold their quota until expiry: their
// uploads are plain (discarded when the stream breaks).
func (s *Server) canResume(p Principal) bool {
	d, err := s.opts.Store.GetDevice(p.Namespace, p.DeviceID)
	return err == nil && clientVersionAtLeast(d.ClientVersion, resumeMinVersion)
}

// abortPartial drops the caller's own partial upload id (a client that
// cancelled the upload releases its reservation with DeleteFile). An active
// one is discarded when its stream ends. It reports whether one was found.
func (s *Server) abortPartial(ctx context.Context, p Principal, id string) bool {
	s.mu.Lock()
	u := s.uploads[uploadKey(p.Namespace, id)]
	if u == nil || u.device != p.DeviceID {
		s.mu.Unlock()
		return false
	}
	if u.active {
		u.dropped = true
		if u.cancel != nil {
			u.cancel()
		}
		s.mu.Unlock()
		return true
	}
	s.removeUploadLocked(u)
	s.mu.Unlock()
	s.deletePartial(ctx, p.Namespace, id)
	s.opts.Log.DebugContext(ctx, "partial upload aborted", "namespace", p.Namespace, "file", id)
	return true
}

// uploadResumeSeconds fills ServerLimits.upload_resume_seconds.
func (s *Server) uploadResumeSeconds(c *config.Config, ns string) uint32 {
	if s.resumeStore() == nil {
		return 0
	}
	return uint32(uploadResumeWindow(c, ns) / time.Second)
}

// chunkOffset is the blob size holding chunks 0..n-1.
func chunkOffset(h *bufferv1.FileHeader, n uint32) int64 {
	if n >= h.ChunkCount {
		return int64(ciphertextSize(h.PlaintextSize, h.ChunkCount))
	}
	return int64(n) * (int64(h.ChunkSize) + e2e.TagSize)
}

// completeChunks is the number of complete chunks in a blob of size bytes.
func completeChunks(h *bufferv1.FileHeader, size int64) uint32 {
	if size >= int64(ciphertextSize(h.PlaintextSize, h.ChunkCount)) {
		return h.ChunkCount
	}
	return min(uint32(size/(int64(h.ChunkSize)+e2e.TagSize)), h.ChunkCount-1)
}

func blobHint(h *bufferv1.FileHeader) blobstore.Hint {
	return blobstore.Hint{PlaintextSize: h.PlaintextSize, Size: ciphertextSize(h.PlaintextSize, h.ChunkCount)}
}

// addUpload registers u and its reservation (s.mu held).
func (s *Server) addUpload(u *upload) {
	s.uploads[uploadKey(u.ns, u.id)] = u
	s.reserved[u.ns] += u.cost
	s.reservedFiles[u.ns]++
}

// removeUploadLocked releases u's reservation (s.mu held). It is a no-op if
// u was already removed.
func (s *Server) removeUploadLocked(u *upload) {
	key := uploadKey(u.ns, u.id)
	if s.uploads[key] != u {
		return
	}
	delete(s.uploads, key)
	if s.reserved[u.ns] -= u.cost; s.reserved[u.ns] == 0 {
		delete(s.reserved, u.ns)
	}
	if s.reservedFiles[u.ns]--; s.reservedFiles[u.ns] == 0 {
		delete(s.reservedFiles, u.ns)
	}
}

func (s *Server) removeUpload(u *upload) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.removeUploadLocked(u)
}

func (s *Server) deletePartial(ctx context.Context, ns, id string) {
	if r := s.resumeStore(); r != nil {
		if err := r.DeletePartial(ns, id); err != nil {
			s.opts.Log.ErrorContext(ctx, "deleting partial upload", "namespace", ns, "file", id, "error", err.Error())
		}
	}
}

// noteChunk records progress of an active upload.
func (s *Server) noteChunk(u *upload, next uint32) {
	s.mu.Lock()
	defer s.mu.Unlock()
	u.next, u.lastActivity = next, s.now()
}

// discardUpload aborts the blob and releases the reservation.
func (s *Server) discardUpload(ctx context.Context, u *upload, up blobstore.Upload) {
	if err := up.Abort(); err != nil {
		s.opts.Log.ErrorContext(ctx, "discarding upload", "namespace", u.ns, "file", u.id, "error", err.Error())
	}
	s.removeUpload(u)
}

// keepPartial handles a broken stream: truncate to the last complete chunk
// and keep the partial for resume; otherwise discard it.
func (s *Server) keepPartial(ctx context.Context, u *upload, up blobstore.Upload, next uint32) {
	pu, ok := up.(blobstore.PartialUpload)
	s.mu.Lock()
	keep := ok && u.resumable && !u.dropped && s.resumeWindow(u.ns) > 0
	s.mu.Unlock()
	if !keep {
		s.discardUpload(ctx, u, up)
		return
	}
	now := s.now()
	meta, err := encodePartialMeta(u, now)
	if err == nil {
		err = pu.Suspend(chunkOffset(u.header, next), meta)
	}
	if err != nil {
		s.opts.Log.ErrorContext(ctx, "keeping partial upload", "namespace", u.ns, "file", u.id, "error", err.Error())
		_ = up.Abort()
		s.deletePartial(ctx, u.ns, u.id)
		s.removeUpload(u)
		return
	}
	s.mu.Lock()
	u.active, u.next, u.lastActivity, u.cancel = false, next, now, nil
	dropped := u.dropped
	s.mu.Unlock()
	if dropped { // revoked while suspending
		s.deletePartial(ctx, u.ns, u.id)
		s.removeUpload(u)
		return
	}
	s.opts.Log.DebugContext(ctx, "partial upload kept", "namespace", u.ns, "file", u.id, "next_chunk", next)
}

func errUploadNotFound() error {
	return apierr.New(codes.NotFound, bufferv1.ErrorReason_ERROR_REASON_UPLOAD_NOT_FOUND, "upload not found")
}

func errOffsetMismatch(next uint32) error {
	return apierr.New(codes.FailedPrecondition, bufferv1.ErrorReason_ERROR_REASON_UPLOAD_OFFSET_MISMATCH,
		"upload offset mismatch", "next_chunk", itoa(next))
}

// expiredLocked reports whether a non-active partial is past its window
// (s.mu held).
func (s *Server) expiredLocked(u *upload, window time.Duration, now time.Time) bool {
	return !u.active && (window <= 0 || !u.lastActivity.Add(window).After(now))
}

// dropExpired removes u if it is a non-active, expired partial.
func (s *Server) dropExpired(ctx context.Context, u *upload) bool {
	s.mu.Lock()
	expired := s.uploads[uploadKey(u.ns, u.id)] == u && s.expiredLocked(u, s.resumeWindow(u.ns), s.now())
	if expired {
		s.removeUploadLocked(u)
	}
	s.mu.Unlock()
	if expired {
		s.deletePartial(ctx, u.ns, u.id)
	}
	return expired
}

// committedByCaller returns the caller's live committed file id, if any.
func (s *Server) committedByCaller(ctx context.Context, p Principal, id string) (*store.FileMeta, error) {
	m, err := s.liveFile(ctx, p.Namespace, id)
	if err != nil {
		if apierr.ReasonOf(err) == bufferv1.ErrorReason_ERROR_REASON_FILE_NOT_FOUND {
			return nil, nil
		}
		return nil, err
	}
	if m.SenderID != p.DeviceID {
		return nil, nil
	}
	return &m, nil
}

// GetUploadStatus implements FileService (CONTRACT.md §13.8).
func (f *FileService) GetUploadStatus(ctx context.Context, req *bufferv1.GetUploadStatusRequest) (*bufferv1.GetUploadStatusResponse, error) {
	s := f.s
	p, err := mustPrincipal(ctx)
	if err != nil {
		return nil, err
	}
	if !validate.UUIDv7(req.FileId) {
		return nil, apierr.InvalidID("file_id")
	}
	if m, err := s.committedByCaller(ctx, p, req.FileId); err != nil {
		return nil, err
	} else if m != nil {
		return &bufferv1.GetUploadStatusResponse{State: bufferv1.UploadState_UPLOAD_STATE_COMMITTED,
			Header: fileHeaderProto(*m), NextChunk: m.ChunkCount, File: s.fileInfo(*m)}, nil
	}
	s.mu.Lock()
	u := s.uploads[uploadKey(p.Namespace, req.FileId)]
	if u == nil || !u.resumable || u.dropped || u.device != p.DeviceID {
		s.mu.Unlock()
		return nil, errUploadNotFound()
	}
	window := s.resumeWindow(p.Namespace)
	resp := &bufferv1.GetUploadStatusResponse{State: bufferv1.UploadState_UPLOAD_STATE_PARTIAL,
		Header: proto.Clone(u.header).(*bufferv1.FileHeader), NextChunk: u.next, ExpiresAt: ts(u.lastActivity.Add(window))}
	s.mu.Unlock()
	if s.dropExpired(ctx, u) {
		return nil, errUploadNotFound()
	}
	return resp, nil
}

// resumeUpload continues a kept partial upload (first message
// UploadRequest.resume).
func (s *Server) resumeUpload(ctx context.Context, cancel context.CancelFunc, stream bufferv1.FileService_UploadServer, r *streamReceiver[*bufferv1.UploadRequest], p Principal, rs *bufferv1.UploadResume) error {
	if !validate.UUIDv7(rs.FileId) {
		return apierr.InvalidID("file_id")
	}
	if _, err := s.opts.Store.GetFile(p.Namespace, rs.FileId); err == nil {
		return errFileExists()
	} else if !errors.Is(err, store.ErrNotFound) {
		return s.internal(ctx, "resume get", err)
	}
	s.mu.Lock()
	u := s.uploads[uploadKey(p.Namespace, rs.FileId)]
	switch {
	case u == nil || !u.resumable || u.dropped || u.device != p.DeviceID:
		s.mu.Unlock()
		return errUploadNotFound()
	case u.active:
		next := u.next
		s.mu.Unlock()
		return errOffsetMismatch(next)
	case s.expiredLocked(u, s.resumeWindow(p.Namespace), s.now()):
		s.mu.Unlock()
		s.dropExpired(ctx, u)
		return errUploadNotFound()
	case rs.FromChunk != u.next:
		next := u.next
		s.mu.Unlock()
		return errOffsetMismatch(next)
	}
	u.active, u.lastActivity, u.cancel = true, s.now(), cancel
	s.mu.Unlock()
	// A rotation since the partial was started: it can never be committed.
	st, err := s.opts.Store.GetNamespace(p.Namespace)
	if err != nil {
		s.suspendAgain(u)
		return s.internal(ctx, "resume state", err)
	}
	if u.header.Epoch != st.CurrentEpoch || (s.opts.Pass != nil && st.RotationRequired) {
		s.deletePartial(ctx, u.ns, u.id)
		s.removeUpload(u)
		return errStaleEpoch(st.CurrentEpoch)
	}
	up, err := s.resumeStore().ResumePartial(p.Namespace, rs.FileId, blobHint(u.header))
	switch {
	case errors.Is(err, blobstore.ErrNotFound):
		s.removeUpload(u)
		return errUploadNotFound()
	case err != nil:
		s.suspendAgain(u) // e.g. STORAGE_FULL: the partial stays resumable
		return s.blobError(ctx, "resume open", err)
	}
	if up.Written() != chunkOffset(u.header, u.next) {
		_ = up.Abort()
		s.removeUpload(u)
		return s.internal(ctx, "resume", errors.New("partial upload size does not match its chunk count"))
	}
	return s.runUpload(ctx, stream, r, p, u, up)
}

// suspendAgain marks u inactive after a failed resume attempt that did not
// touch the blob.
func (s *Server) suspendAgain(u *upload) {
	s.mu.Lock()
	defer s.mu.Unlock()
	u.active = false
	u.cancel = nil
}

// dropPartials removes the partial uploads of ns (of one device if device
// is not empty): kept ones at once, active ones when their stream ends. It
// returns the number of kept ones deleted.
func (s *Server) dropPartials(ctx context.Context, ns, device string) int {
	var kept []*upload
	s.mu.Lock()
	for _, u := range s.uploads {
		if u.ns != ns || (device != "" && u.device != device) {
			continue
		}
		if u.active {
			u.dropped = true
			if u.cancel != nil {
				u.cancel()
			}
			continue
		}
		kept = append(kept, u)
		s.removeUploadLocked(u)
	}
	s.mu.Unlock()
	for _, u := range kept {
		s.deletePartial(ctx, u.ns, u.id)
	}
	if len(kept) > 0 {
		s.opts.Log.InfoContext(ctx, "partial uploads deleted", "namespace", ns, "count", len(kept))
	}
	return len(kept)
}

// UploadReservations returns the files quota reserved in ns by uploads in
// progress and kept partial uploads, and their number.
func (s *Server) UploadReservations(ns string) (bytes uint64, uploads int) {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.reserved[ns], s.reservedFiles[ns]
}

// partialsSwept reports n partial uploads deleted by the janitor.
func (s *Server) partialsSwept(n int) {
	if n > 0 && s.opts.PartialUploadsSwept != nil {
		s.opts.PartialUploadsSwept(n)
	}
}

// sweepPartials removes expired partial uploads of ns (no event) and
// returns their number.
func (s *Server) sweepPartials(ctx context.Context, ns string, now time.Time) int {
	window := s.resumeWindow(ns)
	var expired []*upload
	s.mu.Lock()
	for _, u := range s.uploads {
		if u.ns == ns && u.resumable && s.expiredLocked(u, window, now) {
			expired = append(expired, u)
			s.removeUploadLocked(u)
		}
	}
	s.mu.Unlock()
	for _, u := range expired {
		s.deletePartial(ctx, u.ns, u.id)
	}
	if len(expired) > 0 {
		s.opts.Log.InfoContext(ctx, "expired partial uploads deleted", "namespace", ns, "count", len(expired))
	}
	return len(expired)
}

// reloadPartials registers the partial uploads kept by the blob store at
// startup (with their quota reservations) and removes those that can no
// longer be resumed.
func (s *Server) reloadPartials(ctx context.Context) error {
	rs := s.resumeStore()
	if rs == nil {
		return nil
	}
	ps, err := rs.Partials()
	if err != nil {
		return err
	}
	c, now := s.Config(), s.now()
	for _, p := range ps {
		reason, err := s.reloadPartial(ctx, c, rs, p, now)
		if err != nil {
			return err
		}
		if reason == reasonDuplicate {
			// Same id on two tiers: deleting "it" would remove the copy
			// just registered too (DeletePartial acts on every tier).
			s.opts.Log.WarnContext(ctx, "ignoring duplicate partial upload", "namespace", p.NS, "file", p.ID, "tier", p.Tier)
			continue
		}
		if reason != "" {
			s.opts.Log.InfoContext(ctx, "removing partial upload", "namespace", p.NS, "file", p.ID, "reason", reason)
			if err := rs.DeletePartial(p.NS, p.ID); err != nil {
				return err
			}
		}
	}
	return nil
}

const reasonDuplicate = "duplicate"

// reloadPartial registers one partial; a non-empty reason means "delete it".
func (s *Server) reloadPartial(ctx context.Context, c *config.Config, rs blobstore.Resumable, p blobstore.Partial, now time.Time) (string, error) {
	meta, h, err := decodePartialMeta(p.Meta)
	switch {
	case err != nil:
		return "unreadable state", nil
	case h.FileId != p.ID || h.ChunkCount == 0 || h.ChunkSize == 0:
		return "inconsistent state", nil
	case !s.configuredNamespace(p.NS):
		return "namespace removed", nil
	}
	window := uploadResumeWindow(c, p.NS)
	// meta.LastActivity is written at creation and suspension only: after a
	// kill -9 during a long upload the data's mtime (last chunk written) is
	// the real last activity.
	last := time.Unix(0, meta.LastActivity)
	if p.ModTime.After(last) {
		last = p.ModTime
	}
	if window <= 0 || !last.Add(window).After(now) {
		return "expired", nil
	}
	if _, err := s.opts.Store.GetFile(p.NS, p.ID); err == nil {
		return "already committed", nil
	} else if !errors.Is(err, store.ErrNotFound) {
		return "", err
	}
	d, err := s.opts.Store.GetDevice(p.NS, meta.Device)
	if errors.Is(err, store.ErrNotFound) || (err == nil && d.Revoked) {
		return "device revoked", nil
	} else if err != nil {
		return "", err
	}
	next := completeChunks(h, p.Size)
	if want := chunkOffset(h, next); p.Size != want {
		// Crash while writing: cut the incomplete chunk (guard-free: this
		// only frees space, even with the disk below min_free_disk_mb).
		if err := rs.TruncatePartial(p.NS, p.ID, want); err != nil {
			return "cannot truncate to the last complete chunk: " + err.Error(), nil
		}
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.uploads[uploadKey(p.NS, p.ID)] != nil {
		return reasonDuplicate, nil
	}
	s.addUpload(&upload{ns: p.NS, id: p.ID, device: meta.Device, header: h, resumable: true,
		cost: store.FileCost(h.PlaintextSize, h.ChunkCount), next: next, lastActivity: last})
	s.opts.Log.DebugContext(ctx, "partial upload reloaded", "namespace", p.NS, "file", p.ID, "next_chunk", next)
	return "", nil
}
