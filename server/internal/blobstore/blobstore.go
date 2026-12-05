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
// Implementations: FS (one directory), S3 (an S3/MinIO bucket with a local
// staging directory, s3.go) and Tiered (a primary FS plus an optional
// large-file FS on another disk and/or an S3 tier, with a free-space guard).
//
// Resumable uploads (contract v1.2, CONTRACT.md §13.8): FS and S3 implement
// Resumable. A partial upload lives in a local partial area
// (<root>/.partial/<ns>/<id> plus <id>.meta) and survives restarts; the S3
// store keeps partials (and ordinary temporary uploads) on its local staging
// disk and uploads the object only on Commit.
package blobstore

import (
	"context"
	"errors"
	"io"
	"strings"
	"time"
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

// CommitUpload propagates cancellation to stores that publish over the network.
func CommitUpload(ctx context.Context, upload Upload) error {
	if err := ctx.Err(); err != nil {
		return err
	}
	if cancellable, ok := upload.(interface{ CommitContext(context.Context) error }); ok {
		return cancellable.CommitContext(ctx)
	}
	return upload.Commit()
}

// Partial describes a kept, resumable upload (CONTRACT.md §13.8).
type Partial struct {
	NS, ID string
	// Tier holding the partial ("" for a single-tier store).
	Tier string
	// Size is the number of bytes stored.
	Size int64
	// Meta is the opaque state stored by the caller (CreatePartial/Suspend).
	Meta []byte
	// ModTime is the last modification of the data (the last chunk written,
	// even by an upload killed before it could Suspend).
	ModTime time.Time
}

// Resumable is implemented by stores that can keep partial uploads across
// broken streams and restarts.
type Resumable interface {
	// CreatePartial is Create for a resumable upload: data and meta are
	// written to the durable partial area so that PartialUpload.Suspend can
	// keep them. meta is durable when CreatePartial returns.
	CreatePartial(ns, id string, h Hint, meta []byte) (PartialUpload, error)
	// ResumePartial reopens a kept partial upload for appending at its end.
	// h is the hint given at creation (the free-space guard checks the bytes
	// still to be written). ErrNotFound if there is no such partial. Callers
	// ensure that at most one upload per partial is open.
	ResumePartial(ns, id string, h Hint) (PartialUpload, error)
	// StatPartial returns a kept partial (ErrNotFound if missing).
	StatPartial(ns, id string) (Partial, error)
	// Partials lists every kept partial upload, sorted by (NS, ID).
	Partials() ([]Partial, error)
	// TruncatePartial durably shrinks the data of a kept partial to size
	// bytes (0 <= size <= Size) without opening an upload: it only frees
	// space, so no free-space guard applies. ErrNotFound if missing. It must
	// not be called while an upload of the partial is open.
	TruncatePartial(ns, id string, size int64) error
	// DeletePartial removes a kept partial; a missing one is not an error.
	// It must not be called while an upload of the partial is open.
	DeletePartial(ns, id string) error
}

// PartialUpload is an Upload in the partial area. Abort deletes data and
// meta; Commit publishes the blob and deletes the partial.
type PartialUpload interface {
	Upload
	// Suspend truncates the data to size bytes (0 <= size <= Written), makes
	// data and meta durable (nil meta keeps the stored meta) and finishes the
	// upload without deleting it (a later Abort or Commit is a no-op /
	// ErrClosed).
	Suspend(size int64, meta []byte) error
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
