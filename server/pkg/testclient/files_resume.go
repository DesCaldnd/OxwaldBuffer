package testclient

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"errors"
	"fmt"
	"io"
	"time"

	"google.golang.org/genproto/googleapis/rpc/errdetails"
	"google.golang.org/grpc/status"
	"google.golang.org/protobuf/types/known/timestamppb"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/pkg/e2e"
)

// Resumable uploads (CONTRACT.md §13.8) and file signatures (§13.3).

// pollInterval paces status polls and resume retries (well below the
// server's per-IP RPC flood limit).
const pollInterval = 100 * time.Millisecond

// PreparedFile is a file encrypted in memory: the wire header, its
// ciphertext chunks and an optional signature trailer. Keeping the exact
// ciphertext is what makes a resume nonce-safe (spec §13.8): resumed chunks
// are the bytes that were already hashed/sent, never a re-encryption.
type PreparedFile struct {
	Header    *bufferv1.FileHeader
	Chunks    []*bufferv1.EncryptedChunk
	Signature []byte
}

// PrepareFile encrypts data as file name with the current epoch key and
// chunkSize (0 = e2e.DefaultChunkSize).
func (c *Client) PrepareFile(name, mime string, data []byte, chunkSize uint32) (*PreparedFile, error) {
	if chunkSize == 0 {
		chunkSize = e2e.DefaultChunkSize
	}
	epoch := c.CurrentEpoch()
	key := c.Key(epoch)
	if key == nil {
		return nil, fmt.Errorf("testclient: no key for epoch %d", epoch)
	}
	now := time.Now()
	h, err := e2e.NewFileHeader(rand.Reader, NewUUIDv7(), epoch, c.DeviceID, uint64(len(data)), chunkSize, now.Unix(), int32(now.Nanosecond()))
	if err != nil {
		return nil, err
	}
	if err := e2e.EncryptFileMeta(rand.Reader, key, c.Namespace, &h, e2e.FileMeta{Name: name, Mime: mime, MtimeMs: uint64(now.UnixMilli())}); err != nil {
		return nil, err
	}
	p := &PreparedFile{Header: &bufferv1.FileHeader{
		FileId: h.FileID, Epoch: h.Epoch, SenderDeviceId: h.SenderDeviceID, PlaintextSize: h.PlaintextSize,
		ChunkSize: h.ChunkSize, ChunkCount: h.ChunkCount, NoncePrefix: h.NoncePrefix,
		CreatedAt: &timestamppb.Timestamp{Seconds: h.CreatedAtSeconds, Nanos: h.CreatedAtNanos},
		MetaNonce: h.MetaNonce, EncryptedMeta: h.EncryptedMeta,
	}}
	err = e2e.EncryptFile(key, c.Namespace, h, bytes.NewReader(data), func(ch e2e.Chunk) error {
		p.Chunks = append(p.Chunks, &bufferv1.EncryptedChunk{Index: ch.Index, IsLast: ch.IsLast, Ciphertext: ch.Ciphertext})
		return nil
	})
	if err != nil {
		return nil, err
	}
	return p, nil
}

// Sign sets the Ed25519 file signature (spec §15) made with priv.
func (p *PreparedFile) Sign(priv ed25519.PrivateKey, ns string) {
	chunks := make([]e2e.Chunk, len(p.Chunks))
	for i, ch := range p.Chunks {
		chunks[i] = e2e.Chunk{Index: ch.Index, IsLast: ch.IsLast, Ciphertext: ch.Ciphertext}
	}
	p.Signature = e2e.SignFile(priv, ns, FileHeader(p.Header), chunks)
}

// ID is the file id.
func (p *PreparedFile) ID() string { return p.Header.FileId }

func chunkMsg(ch *bufferv1.EncryptedChunk) *bufferv1.UploadRequest {
	return &bufferv1.UploadRequest{Msg: &bufferv1.UploadRequest_Chunk{Chunk: ch}}
}

// uploadStream sends first, then chunks from.., then (if complete) the
// signature and half-closes. With breakAfter >= 0 it stops after chunk
// breakAfter-1, waits until the server has received those chunks and breaks
// the stream (cancel without half-close) instead.
func (c *Client) uploadStream(ctx context.Context, p *PreparedFile, first *bufferv1.UploadRequest, from uint32, breakAfter int) (*bufferv1.FileInfo, error) {
	sctx, cancel := context.WithCancel(ctx)
	defer cancel()
	st, err := c.Files.Upload(c.Ctx(sctx))
	if err != nil {
		return nil, err
	}
	msgs := []*bufferv1.UploadRequest{first}
	end := len(p.Chunks)
	if breakAfter >= 0 {
		end = breakAfter
	}
	for _, ch := range p.Chunks[from:end] {
		msgs = append(msgs, chunkMsg(ch))
	}
	if breakAfter < 0 && p.Signature != nil {
		msgs = append(msgs, &bufferv1.UploadRequest{Msg: &bufferv1.UploadRequest_Signature{
			Signature: &bufferv1.ContentSignature{Signature: p.Signature}}})
	}
	for _, m := range msgs {
		if err := st.Send(m); err != nil {
			break // the server's error comes from CloseAndRecv
		}
	}
	if breakAfter < 0 {
		resp, err := st.CloseAndRecv()
		if err != nil {
			return nil, err
		}
		return resp.File, nil
	}
	// Wait until the server has written the chunks, then break the stream.
	// ended reports a server that finished the stream early (an error).
	ended := make(chan error, 1)
	go func() { ended <- st.RecvMsg(new(bufferv1.UploadResponse)) }()
	for {
		s, err := c.GetUploadStatus(ctx, p.ID())
		if err == nil && s.NextChunk >= uint32(breakAfter) {
			break
		}
		if err != nil && Reason(err) != bufferv1.ErrorReason_ERROR_REASON_UPLOAD_NOT_FOUND {
			return nil, err
		}
		select {
		case err := <-ended:
			if err == nil {
				err = errors.New("testclient: upload committed without half-close")
			}
			return nil, err
		case <-ctx.Done():
			return nil, ctx.Err()
		case <-time.After(pollInterval):
		}
	}
	cancel()
	<-ended
	return nil, nil
}

// UploadPrepared uploads p completely (with its signature, if any).
func (c *Client) UploadPrepared(ctx context.Context, p *PreparedFile) (*bufferv1.FileInfo, error) {
	return c.uploadStream(ctx, p, &bufferv1.UploadRequest{Msg: &bufferv1.UploadRequest_Header{Header: p.Header}}, 0, -1)
}

// UploadPreparedBroken sends the header and the first n chunks, waits until
// the server has them and then breaks the stream (as a lost connection
// would), leaving a partial upload on the server.
func (c *Client) UploadPreparedBroken(ctx context.Context, p *PreparedFile, n uint32) error {
	if n > uint32(len(p.Chunks)) {
		return errors.New("testclient: n exceeds the chunk count")
	}
	_, err := c.uploadStream(ctx, p, &bufferv1.UploadRequest{Msg: &bufferv1.UploadRequest_Header{Header: p.Header}}, 0, int(n))
	return err
}

// GetUploadStatus queries the state of an upload.
func (c *Client) GetUploadStatus(ctx context.Context, fileID string) (*bufferv1.GetUploadStatusResponse, error) {
	return c.Files.GetUploadStatus(c.Ctx(ctx), &bufferv1.GetUploadStatusRequest{FileId: fileID})
}

// ResumePrepared continues a partial upload of p at from (the server's
// next_chunk) and commits it. A broken stream is noticed by the server
// asynchronously, so an UPLOAD_OFFSET_MISMATCH whose next_chunk equals
// from (the old stream is still active) is retried until ctx ends.
func (c *Client) ResumePrepared(ctx context.Context, p *PreparedFile, from uint32) (*bufferv1.FileInfo, error) {
	return c.resume(ctx, p, from, -1)
}

// ResumePreparedBroken resumes at from, sends chunks up to n-1 and breaks
// the stream again.
func (c *Client) ResumePreparedBroken(ctx context.Context, p *PreparedFile, from, n uint32) error {
	_, err := c.resume(ctx, p, from, int(n))
	return err
}

func (c *Client) resume(ctx context.Context, p *PreparedFile, from uint32, breakAfter int) (*bufferv1.FileInfo, error) {
	if from > uint32(len(p.Chunks)) {
		return nil, errors.New("testclient: from exceeds the chunk count")
	}
	first := &bufferv1.UploadRequest{Msg: &bufferv1.UploadRequest_Resume{Resume: &bufferv1.UploadResume{FileId: p.ID(), FromChunk: from}}}
	for {
		info, err := c.uploadStream(ctx, p, first, from, breakAfter)
		if Reason(err) != bufferv1.ErrorReason_ERROR_REASON_UPLOAD_OFFSET_MISMATCH || uploadErrorMetadata(err)["next_chunk"] != fmt.Sprint(from) {
			return info, err
		}
		select {
		case <-ctx.Done():
			return nil, err
		case <-time.After(pollInterval):
		}
	}
}

// DownloadSignature downloads a file with include_signature and returns
// its ciphertext chunks and the signature trailer (nil if unsigned).
func (c *Client) DownloadSignature(ctx context.Context, fileID string) ([]e2e.Chunk, []byte, error) {
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	st, err := c.Files.Download(c.Ctx(ctx), &bufferv1.DownloadRequest{FileId: fileID, IncludeSignature: true})
	if err != nil {
		return nil, nil, err
	}
	var chunks []e2e.Chunk
	var sig []byte
	for {
		r, err := st.Recv()
		if err == io.EOF {
			return chunks, sig, nil
		} else if err != nil {
			return nil, nil, err
		}
		switch {
		case r.GetSignature() != nil:
			if sig != nil {
				return nil, nil, errors.New("testclient: second signature trailer")
			}
			sig = r.GetSignature().Signature
		case r.GetChunk() != nil:
			if sig != nil {
				return nil, nil, errors.New("testclient: chunk after the signature trailer")
			}
			ch := r.GetChunk()
			chunks = append(chunks, e2e.Chunk{Index: ch.Index, IsLast: ch.IsLast, Ciphertext: ch.Ciphertext})
		}
	}
}

// uploadErrorMetadata returns the buffer.v1 ErrorInfo metadata of err.
func uploadErrorMetadata(err error) map[string]string {
	st, ok := status.FromError(err)
	if !ok || err == nil {
		return nil
	}
	for _, d := range st.Details() {
		if info, ok := d.(*errdetails.ErrorInfo); ok && info.Domain == "buffer.v1" {
			return info.Metadata
		}
	}
	return nil
}
