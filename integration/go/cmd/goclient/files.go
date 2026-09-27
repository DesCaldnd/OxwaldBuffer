package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"fmt"
	"hash"
	"io"
	"os"

	bufferv1 "buffer/server/gen/buffer/v1"
)

var errStopped = errors.New("goclient: download stopped on request")

func (d *device) fileResult(info *bufferv1.FileInfo) map[string]any {
	h := info.GetHeader()
	r := map[string]any{
		"file_id": h.GetFileId(), "epoch": h.GetEpoch(), "sender_device_id": h.GetSenderDeviceId(),
		"sender_display_name": info.GetSenderDisplayName(), "plaintext_size": h.GetPlaintextSize(),
		"chunk_size": h.GetChunkSize(), "chunk_count": h.GetChunkCount(), "ciphertext_size": info.GetCiphertextSize(),
		"received_at_ms": info.GetReceivedAt().AsTime().UnixMilli(), "expires_at_ms": info.GetExpiresAt().AsTime().UnixMilli(),
	}
	if m, err := d.c.FileMeta(info); err == nil {
		r["name"], r["mime"], r["mtime_ms"], r["meta_ok"] = m.Name, m.Mime, m.MtimeMs, true
	} else {
		r["meta_ok"], r["meta_error"] = false, err.Error()
	}
	return r
}

func (d *device) runFiles(ctx context.Context, req request) (map[string]any, error) {
	c := d.c
	switch req.Cmd {
	case "upload_file":
		var src io.Reader
		var size int64
		if req.Path != "" {
			f, err := os.Open(req.Path)
			if err != nil {
				return nil, err
			}
			defer f.Close()
			fi, err := f.Stat()
			if err != nil {
				return nil, err
			}
			src, size = f, fi.Size()
		} else {
			data, err := base64.StdEncoding.DecodeString(req.Data)
			if err != nil {
				return nil, err
			}
			src, size = bytes.NewReader(data), int64(len(data))
		}
		info, err := c.UploadFile(ctx, req.Name, req.Mime, src, size)
		if err != nil {
			return nil, err
		}
		return d.fileResult(info), nil
	case "list_files":
		files, _, err := c.ListAllFiles(ctx)
		if err != nil {
			return nil, err
		}
		page, err := c.ListFiles(ctx, 1, "")
		if err != nil {
			return nil, err
		}
		list := make([]map[string]any, 0, len(files))
		for _, f := range files {
			list = append(list, d.fileResult(f))
		}
		return map[string]any{"files": list, "used_bytes": page.GetUsedBytes(), "quota_bytes": page.GetQuotaBytes()}, nil
	case "wait_file":
		select {
		case info := <-d.files:
			if err := c.WaitForKey(ctx, info.GetHeader().GetEpoch()); err != nil {
				return nil, err
			}
			return d.fileResult(info), nil
		case <-ctx.Done():
			return nil, fmt.Errorf("no file from another device within %v", timeout(req))
		}
	case "download_file":
		return d.download(ctx, req)
	case "delete_file":
		return nil, c.DeleteFile(ctx, req.FileID)
	}
	return nil, fmt.Errorf("unknown command %q", req.Cmd)
}

// download streams a file into req.Path (or memory), optionally resuming
// from req.FromChunk or stopping after req.StopAfterChunks chunks.
func (d *device) download(ctx context.Context, req request) (map[string]any, error) {
	var w io.Writer
	var buf bytes.Buffer
	var f *os.File
	if req.Path != "" {
		flags := os.O_RDWR | os.O_CREATE
		if req.FromChunk == 0 {
			flags |= os.O_TRUNC
		}
		var err error
		if f, err = os.OpenFile(req.Path, flags, 0o600); err != nil {
			return nil, err
		}
		defer f.Close()
		w = f
	} else {
		w = &buf
	}
	var onChunk func(uint32) error
	if req.StopAfterChunks > 0 {
		n := uint32(0)
		onChunk = func(uint32) error {
			if n++; n >= req.StopAfterChunks {
				return errStopped
			}
			return nil
		}
	}
	if f != nil && req.FromChunk > 0 {
		// Resume (spec §13.5): drop a partially written chunk first.
		chunkSize, err := d.chunkSize(ctx, req.FileID)
		if err != nil {
			return nil, err
		}
		off := int64(req.FromChunk) * int64(chunkSize)
		if err := f.Truncate(off); err != nil {
			return nil, err
		}
		if _, err := f.Seek(off, io.SeekStart); err != nil {
			return nil, err
		}
	}
	info, next, err := d.c.DownloadFileFrom(ctx, req.FileID, req.FromChunk, w, onChunk)
	if err != nil && !errors.Is(err, errStopped) {
		return nil, err
	}
	res := d.fileResult(info)
	res["next_chunk"], res["complete"] = next, next == info.GetHeader().GetChunkCount()
	var h hash.Hash = sha256.New()
	var size int64
	if f != nil {
		if _, err := f.Seek(0, io.SeekStart); err != nil {
			return nil, err
		}
		size, _ = io.Copy(h, f)
	} else {
		size, _ = io.Copy(h, bytes.NewReader(buf.Bytes()))
		res["data"] = base64.StdEncoding.EncodeToString(buf.Bytes())
	}
	res["size"], res["sha256"] = size, hex.EncodeToString(h.Sum(nil))
	return res, nil
}

// chunkSize looks a file up in the feed.
func (d *device) chunkSize(ctx context.Context, id string) (uint32, error) {
	files, _, err := d.c.ListAllFiles(ctx)
	if err != nil {
		return 0, err
	}
	for _, f := range files {
		if f.GetHeader().GetFileId() == id {
			return f.GetHeader().GetChunkSize(), nil
		}
	}
	return 0, fmt.Errorf("goclient: file %s not listed", id)
}
