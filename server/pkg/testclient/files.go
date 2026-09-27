package testclient

import (
	"bytes"
	"context"
	"crypto/rand"
	"errors"
	"fmt"
	"io"
	"time"

	"google.golang.org/protobuf/types/known/timestamppb"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/pkg/e2e"
)

// FileHeader converts a wire header to the e2e form.
func FileHeader(h *bufferv1.FileHeader) e2e.FileHeader {
	return e2e.FileHeader{
		FileID: h.FileId, Epoch: h.Epoch, SenderDeviceID: h.SenderDeviceId, PlaintextSize: h.PlaintextSize,
		ChunkSize: h.ChunkSize, ChunkCount: h.ChunkCount, NoncePrefix: h.NoncePrefix,
		CreatedAtSeconds: h.CreatedAt.GetSeconds(), CreatedAtNanos: h.CreatedAt.GetNanos(),
		MetaNonce: h.MetaNonce, EncryptedMeta: h.EncryptedMeta,
	}
}

// UploadFile encrypts exactly size bytes from r with the current epoch key
// (1 MiB chunks, spec §13) and streams them to FileService.Upload without
// holding the file in memory.
func (c *Client) UploadFile(ctx context.Context, name, mime string, r io.Reader, size int64) (*bufferv1.FileInfo, error) {
	epoch := c.CurrentEpoch()
	key := c.Key(epoch)
	if key == nil {
		return nil, fmt.Errorf("testclient: no key for epoch %d", epoch)
	}
	now := time.Now()
	h, err := e2e.NewFileHeader(rand.Reader, NewUUIDv7(), epoch, c.DeviceID, uint64(size), e2e.DefaultChunkSize, now.Unix(), int32(now.Nanosecond()))
	if err != nil {
		return nil, err
	}
	if err := e2e.EncryptFileMeta(rand.Reader, key, c.Namespace, &h, e2e.FileMeta{Name: name, Mime: mime, MtimeMs: uint64(now.UnixMilli())}); err != nil {
		return nil, err
	}
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	st, err := c.Files.Upload(c.Ctx(ctx))
	if err != nil {
		return nil, err
	}
	hdr := &bufferv1.FileHeader{
		FileId: h.FileID, Epoch: h.Epoch, SenderDeviceId: h.SenderDeviceID, PlaintextSize: h.PlaintextSize,
		ChunkSize: h.ChunkSize, ChunkCount: h.ChunkCount, NoncePrefix: h.NoncePrefix,
		CreatedAt: &timestamppb.Timestamp{Seconds: h.CreatedAtSeconds, Nanos: h.CreatedAtNanos},
		MetaNonce: h.MetaNonce, EncryptedMeta: h.EncryptedMeta,
	}
	sendFailed := false
	send := func(m *bufferv1.UploadRequest) error {
		if err := st.Send(m); err != nil {
			sendFailed = true // the server's error comes from CloseAndRecv
			return err
		}
		return nil
	}
	if err := send(&bufferv1.UploadRequest{Msg: &bufferv1.UploadRequest_Header{Header: hdr}}); err == nil {
		err = e2e.EncryptFile(key, c.Namespace, h, r, func(ch e2e.Chunk) error {
			return send(&bufferv1.UploadRequest{Msg: &bufferv1.UploadRequest_Chunk{Chunk: &bufferv1.EncryptedChunk{
				Index: ch.Index, IsLast: ch.IsLast, Ciphertext: ch.Ciphertext}}})
		})
		if err != nil && !sendFailed {
			return nil, err // local failure (short source): cancel the upload
		}
	}
	resp, err := st.CloseAndRecv()
	if err != nil {
		return nil, err
	}
	return resp.File, nil
}

// UploadFileBytes uploads an in-memory file.
func (c *Client) UploadFileBytes(ctx context.Context, name, mime string, data []byte) (*bufferv1.FileInfo, error) {
	return c.UploadFile(ctx, name, mime, bytes.NewReader(data), int64(len(data)))
}

// ListFiles returns one page of the files feed.
func (c *Client) ListFiles(ctx context.Context, pageSize uint32, pageToken string) (*bufferv1.ListFilesResponse, error) {
	return c.Files.ListFiles(c.Ctx(ctx), &bufferv1.ListFilesRequest{PageSize: pageSize, PageToken: pageToken})
}

// ListAllFiles pages through the feed (newest first) and returns the files
// and the used bytes reported by the last page.
func (c *Client) ListAllFiles(ctx context.Context) ([]*bufferv1.FileInfo, uint64, error) {
	var out []*bufferv1.FileInfo
	token := ""
	for {
		r, err := c.ListFiles(ctx, 0, token)
		if err != nil {
			return nil, 0, err
		}
		out = append(out, r.Files...)
		if token = r.NextPageToken; token == "" {
			return out, r.UsedBytes, nil
		}
	}
}

// FileMeta decrypts the name/mime/mtime of a file.
func (c *Client) FileMeta(info *bufferv1.FileInfo) (e2e.FileMeta, error) {
	key := c.Key(info.Header.GetEpoch())
	if key == nil {
		return e2e.FileMeta{}, fmt.Errorf("testclient: no key for epoch %d", info.Header.GetEpoch())
	}
	return e2e.DecryptFileMeta(key, c.Namespace, FileHeader(info.Header))
}

// DeleteFile deletes a file for everybody.
func (c *Client) DeleteFile(ctx context.Context, fileID string) error {
	_, err := c.Files.DeleteFile(c.Ctx(ctx), &bufferv1.DeleteFileRequest{FileId: fileID})
	return err
}

// DownloadFile downloads, verifies and writes the whole plaintext to w.
func (c *Client) DownloadFile(ctx context.Context, fileID string, w io.Writer) (*bufferv1.FileInfo, error) {
	info, _, err := c.DownloadFileFrom(ctx, fileID, 0, w, nil)
	return info, err
}

// chunkWriter calls hook after each verified chunk (DecryptFile writes
// exactly once per chunk, also for empty chunks).
type chunkWriter struct {
	w    io.Writer
	next uint32
	hook func(uint32) error
}

func (cw *chunkWriter) Write(p []byte) (int, error) {
	n, err := cw.w.Write(p)
	if err != nil {
		return n, err
	}
	i := cw.next
	cw.next++
	if cw.hook != nil {
		if err := cw.hook(i); err != nil {
			return n, err
		}
	}
	return n, nil
}

// DownloadFileFrom downloads chunks from, from+1, ... of a file, verifying
// each (spec §13.5) and appending its plaintext to w. onChunk (optional) is
// called after every verified chunk with its index; a non-nil return aborts
// the stream (simulating a dropped connection). It returns the index of the
// next chunk still needed (== chunk_count on success), which is where a
// resumed download starts. A stream that ends early yields e2e.ErrTruncated.
func (c *Client) DownloadFileFrom(ctx context.Context, fileID string, from uint32, w io.Writer, onChunk func(index uint32) error) (*bufferv1.FileInfo, uint32, error) {
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	st, err := c.Files.Download(c.Ctx(ctx), &bufferv1.DownloadRequest{FileId: fileID, FromChunk: from})
	if err != nil {
		return nil, from, err
	}
	first, err := st.Recv()
	if err != nil {
		return nil, from, err
	}
	info := first.GetInfo()
	if info == nil {
		return nil, from, errors.New("testclient: first download message is not FileInfo")
	}
	key := c.Key(info.Header.Epoch)
	if key == nil {
		return info, from, fmt.Errorf("testclient: no key for epoch %d", info.Header.Epoch)
	}
	next := func() (e2e.Chunk, error) {
		r, err := st.Recv()
		if err != nil {
			return e2e.Chunk{}, err
		}
		ch := r.GetChunk()
		if ch == nil {
			return e2e.Chunk{}, errors.New("testclient: unexpected FileInfo in the middle of a download")
		}
		return e2e.Chunk{Index: ch.Index, IsLast: ch.IsLast, Ciphertext: ch.Ciphertext}, nil
	}
	cw := &chunkWriter{w: w, next: from, hook: onChunk}
	_, err = e2e.DecryptFile(key, c.Namespace, FileHeader(info.Header), from, next, cw)
	return info, cw.next, err
}
