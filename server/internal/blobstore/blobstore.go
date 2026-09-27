// Package blobstore stores the ciphertext of files of the files feed
// (CONTRACT.md §11). Metadata (headers, times, quota accounting) lives in
// internal/store; a blob is just the concatenated encrypted chunks of one file,
// chunk i at offset i·(chunk_size+16), so resuming a download from chunk i is
// a single ranged read.
//
// Uploads are written to a temporary object and become visible only on
// Commit, which is atomic and never overwrites an existing blob. Blobs are
// immutable after commit; readers stream them in bounded pieces (the whole
// file is never held in memory).
//
// The interface is intentionally small so that an S3/MinIO implementation can
// be added later without touching the service layer:
//
//   - Create → a multipart upload (or a temp object key), Write → UploadPart
//     with an internal part buffer, Commit → CompleteMultipartUpload with
//     If-None-Match: * (no overwrite), Abort → AbortMultipartUpload;
//   - Open(offset) → GetObject with "Range: bytes=offset-";
//   - Delete → DeleteObject (idempotent), DeleteNamespace/List/Namespaces →
//     prefix listing of "<ns>/";
//   - orphan cleanup → a bucket lifecycle rule for incomplete multipart uploads.
//
// Implementations: FS (one directory) and Tiered (a primary FS plus an
// optional large-file FS on another disk, with a free-space guard).
package blobstore

import (
	"errors"
	"io"
	"strings"
)

// Errors returned by Store implementations.
var (
	ErrNotFound    = errors.New("blobstore: not found")
	ErrExists      = errors.New("blobstore: already exists")
	ErrInvalidName = errors.New("blobstore: invalid name")
	ErrClosed      = errors.New("blobstore: upload already finished")
	// ErrNoSpace: the chosen tier lacks free space (checked at Create, or
	// ENOSPC while writing/committing). Match with errors.Is.
	ErrNoSpace = errors.New("blobstore: not enough free disk space")
)

// Hint describes an upload so that a store can choose a tier and check free
// space before accepting it.
type Hint struct {
	// PlaintextSize selects the tier (large files go to the large tier).
	PlaintextSize uint64
	// Size is the exact number of bytes that will be written.
	Size uint64
}

// Store is a namespace-partitioned store of immutable blobs.
// All methods are safe for concurrent use.
type Store interface {
	// Create starts a temporary upload for blob (ns, id). Nothing is visible
	// under (ns, id) until Upload.Commit succeeds. ErrNoSpace if the chosen
	// tier cannot hold h.Size bytes.
	Create(ns, id string, h Hint) (Upload, error)
	// Open returns a reader of the committed blob starting at offset
	// (0 <= offset <= size). ErrNotFound if the blob does not exist. An open
	// reader keeps working if the blob is deleted concurrently.
	Open(ns, id string, offset int64) (io.ReadCloser, error)
	// Delete removes a committed blob; deleting a missing blob is not an error.
	Delete(ns, id string) error
	// DeleteNamespace removes every blob of ns.
	DeleteNamespace(ns string) error
	// List returns the ids of the committed blobs of ns, sorted.
	List(ns string) ([]string, error)
	// Namespaces returns the namespaces that have a blob directory.
	Namespaces() ([]string, error)
	// Usage returns the total stored bytes of ns (committed blobs only).
	Usage(ns string) (int64, error)
}

// Upload is an in-progress, invisible blob. Exactly one of Commit or Abort
// finishes it; Abort after Commit (or twice) is a no-op, so
// `defer u.Abort()` is the idiomatic cleanup.
type Upload interface {
	io.Writer
	// Written returns the number of bytes written so far.
	Written() int64
	// Tier names the storage tier the blob is written to ("" for a
	// single-tier store).
	Tier() string
	// Commit durably publishes the blob (ErrExists if (ns, id) is taken; the
	// upload stays open so the caller can Abort it).
	Commit() error
	// Abort discards the temporary data.
	Abort() error
}

// validName accepts namespace names and file ids as single, non-hidden path
// components (callers validate the exact formats; this is defense in depth).
func validName(s string) bool {
	return s != "" && len(s) <= 255 && !strings.HasPrefix(s, ".") && !strings.ContainsAny(s, "/\\\x00")
}

func checkNames(ns, id string) error {
	if !validName(ns) || !validName(id) {
		return ErrInvalidName
	}
	return nil
}
