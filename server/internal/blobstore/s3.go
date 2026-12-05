package blobstore

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"os"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/minio/minio-go/v7"
	"github.com/minio/minio-go/v7/pkg/credentials"
)

// S3Options configure OpenS3 (config file_storage.s3, README §6.1).
type S3Options struct {
	// Endpoint is host[:port] or a URL "http(s)://host[:port]" (the scheme
	// then decides TLS; a path is not allowed). Inside docker compose use the
	// service name, e.g. "http://minio:9000".
	Endpoint string
	// UseSSL selects https for an Endpoint without a scheme.
	UseSSL bool
	// Bucket is created at startup if missing.
	Bucket string
	// Region is sent in the SigV4 signature; setting it avoids the
	// GetBucketLocation round trip. Default "us-east-1" (MinIO's default).
	Region               string
	AccessKey, SecretKey string
	// VirtualHost selects virtual-host-style addressing
	// (bucket.host/key). The default path style (host/bucket/key) works with
	// any DNS name, including docker service names.
	VirtualHost bool
	// Prefix is prepended to every object key ("<prefix><ns>/<id>"); use it
	// to share a bucket. Empty or ending with '/'.
	Prefix string
	// StagingDir holds uploads until they are complete (temporary and
	// resumable partial uploads); the free-space guard checks this disk.
	StagingDir string
	// Transport overrides the HTTP transport (tests).
	Transport http.RoundTripper
	// ProbeTimeout bounds the startup connectivity probe (default 20 s).
	ProbeTimeout time.Duration
	// OpTimeout bounds metadata operations (stat, list, delete; default
	// 60 s). Object transfers are not time-bounded.
	OpTimeout time.Duration
}

// S3 is a Store on an S3-compatible bucket (MinIO, AWS S3, ...). Committed
// blobs are objects "<prefix><ns>/<id>"; uploads are staged on local disk
// (StagingDir, same layout as FS: .tmp and .partial) and uploaded on Commit
// (a single PUT, or a multipart upload of 16 MiB parts for large files), so
// the resumable-upload workflow and the free-space guard work exactly as on
// the local tiers. Commit never overwrites an existing object (HEAD check
// plus If-None-Match: *).
type S3 struct {
	*stage
	client   *minio.Client
	bucket   string
	prefix   string
	endpoint string
	opTO     time.Duration

	// Ping cache (readiness probe).
	pingMu      sync.Mutex
	pingAt      time.Time
	pingErr     error
	pingTTL     time.Duration
	pingTimeout time.Duration
}

// Readiness probe bounds: a probe takes at most s3PingTimeout and its
// result is reused for s3PingTTL, so frequent /readyz polls cost at most one
// HEAD request per TTL.
const (
	s3PingTTL     = 10 * time.Second
	s3PingTimeout = 3 * time.Second
)

var (
	_ Store     = (*S3)(nil)
	_ Resumable = (*S3)(nil)
)

// s3PartSize bounds the memory of a multipart upload (2 parallel parts).
const s3PartSize = 16 << 20

// OpenS3 connects to the bucket, creates it if missing and verifies that the
// credentials can write, read and delete objects. Errors explain the usual
// misconfigurations (DNS/network inside docker, TLS mismatch, wrong keys,
// region, proxies rewriting the Host header).
func OpenS3(ctx context.Context, o S3Options) (*S3, error) {
	host, secure, err := parseS3Endpoint(o.Endpoint, o.UseSSL)
	if err != nil {
		return nil, err
	}
	switch {
	case o.Bucket == "":
		return nil, errors.New("s3: bucket is required")
	case o.AccessKey == "" || o.SecretKey == "":
		return nil, errors.New("s3: access key and secret key are required")
	case o.Prefix != "" && !strings.HasSuffix(o.Prefix, "/"):
		return nil, fmt.Errorf("s3: prefix %q must end with '/'", o.Prefix)
	case o.StagingDir == "":
		return nil, errors.New("s3: staging directory is required")
	}
	if o.Region == "" {
		o.Region = "us-east-1"
	}
	if o.ProbeTimeout <= 0 {
		o.ProbeTimeout = 20 * time.Second
	}
	if o.OpTimeout <= 0 {
		o.OpTimeout = time.Minute
	}
	lookup := minio.BucketLookupPath
	if o.VirtualHost {
		lookup = minio.BucketLookupDNS
	}
	newClient := func(retries int) (*minio.Client, error) {
		return minio.New(host, &minio.Options{
			Creds: credentials.NewStaticV4(o.AccessKey, o.SecretKey, ""), Secure: secure,
			Region: o.Region, BucketLookup: lookup, Transport: o.Transport, MaxRetries: retries,
		})
	}
	client, err := newClient(0) // default retries
	if err != nil {
		return nil, fmt.Errorf("s3: endpoint %q: %w", o.Endpoint, err)
	}
	s := &S3{client: client, bucket: o.Bucket, prefix: o.Prefix, endpoint: o.Endpoint, opTO: o.OpTimeout,
		pingTTL: s3PingTTL, pingTimeout: s3PingTimeout}
	// The probe fails fast (no retries) so that the first error is reported.
	probe, err := newClient(1)
	if err != nil {
		return nil, fmt.Errorf("s3: endpoint %q: %w", o.Endpoint, err)
	}
	pctx, cancel := context.WithTimeout(ctx, o.ProbeTimeout)
	defer cancel()
	if err := s.probe(pctx, probe, o.Region); err != nil {
		return nil, err
	}
	st, err := openStage(o.StagingDir, s.upload)
	if err != nil {
		return nil, err
	}
	s.stage = st
	return s, nil
}

// parseS3Endpoint accepts "host[:port]" or "http(s)://host[:port][/]".
func parseS3Endpoint(ep string, useSSL bool) (host string, secure bool, err error) {
	if ep == "" {
		return "", false, errors.New("s3: endpoint is required")
	}
	if !strings.Contains(ep, "://") {
		if strings.ContainsAny(ep, "/?#") {
			return "", false, fmt.Errorf("s3: endpoint %q must be host[:port] or http(s)://host[:port] without a path", ep)
		}
		return ep, useSSL, nil
	}
	u, err := url.Parse(ep)
	if err != nil || u.Host == "" || (u.Path != "" && u.Path != "/") || u.RawQuery != "" || u.User != nil {
		return "", false, fmt.Errorf("s3: endpoint %q must be host[:port] or http(s)://host[:port] without a path", ep)
	}
	switch u.Scheme {
	case "http":
		return u.Host, false, nil
	case "https":
		return u.Host, true, nil
	}
	return "", false, fmt.Errorf("s3: endpoint %q: scheme must be http or https", ep)
}

// StagingDir is the local directory holding uploads in progress.
func (s *S3) StagingDir() string { return s.root }

// Describe is a one-line description for logs (no secrets).
func (s *S3) Describe() string {
	return fmt.Sprintf("endpoint=%s bucket=%s prefix=%q", s.endpoint, s.bucket, s.prefix)
}

// Ping checks that the bucket is reachable (a HEAD bucket request bounded
// by a short timeout). Results, successes and failures alike, are cached
// briefly; concurrent callers share one request.
func (s *S3) Ping(ctx context.Context) error {
	s.pingMu.Lock()
	defer s.pingMu.Unlock()
	if !s.pingAt.IsZero() && time.Since(s.pingAt) < s.pingTTL {
		return s.pingErr
	}
	pctx, cancel := context.WithTimeout(ctx, s.pingTimeout)
	defer cancel()
	ok, err := s.client.BucketExists(pctx, s.bucket)
	switch {
	case err != nil:
		err = fmt.Errorf("s3 bucket %s unreachable: %w", s.bucket, err)
	case !ok:
		err = fmt.Errorf("s3 bucket %s does not exist", s.bucket)
	}
	if ctx.Err() == nil { // do not cache the caller's own cancellation
		s.pingAt, s.pingErr = time.Now(), err
	}
	return err
}

func (s *S3) key(ns, id string) string { return s.prefix + ns + "/" + id }

func (s *S3) opCtx() (context.Context, context.CancelFunc) {
	return context.WithTimeout(context.Background(), s.opTO)
}

// probe checks connectivity, creates the bucket if needed and round-trips a
// small object.
func (s *S3) probe(ctx context.Context, c *minio.Client, region string) error {
	// A GET (not BucketExists' HEAD) so that errors carry the S3 error code
	// (HEAD responses have no body: a signature mismatch looks like a 403).
	exists := true
	lctx, lcancel := context.WithCancel(ctx)
	// Only the first result matters (an object or the error).
	first, ok := <-c.ListObjects(lctx, s.bucket, minio.ListObjectsOptions{MaxKeys: 1, Prefix: s.prefix})
	lcancel()
	if ok && first.Err != nil {
		if minio.ToErrorResponse(first.Err).Code != "NoSuchBucket" {
			return s.explain("listing bucket "+s.bucket, first.Err)
		}
		exists = false
	}
	if !exists {
		if err := c.MakeBucket(ctx, s.bucket, minio.MakeBucketOptions{Region: region}); err != nil {
			code := minio.ToErrorResponse(err).Code
			if code != "BucketAlreadyOwnedByYou" && code != "BucketAlreadyExists" {
				return s.explain("creating bucket "+s.bucket+" (create it manually or grant s3:CreateBucket)", err)
			}
		}
	}
	var rnd [8]byte
	_, _ = rand.Read(rnd[:])
	key := s.prefix + ".buffer-probe-" + hex.EncodeToString(rnd[:])
	body := []byte("buffer connectivity probe")
	if _, err := c.PutObject(ctx, s.bucket, key, bytes.NewReader(body), int64(len(body)),
		minio.PutObjectOptions{ContentType: "application/octet-stream"}); err != nil {
		return s.explain("writing a test object to bucket "+s.bucket+" (needs s3:PutObject)", err)
	}
	obj, err := c.GetObject(ctx, s.bucket, key, minio.GetObjectOptions{})
	if err == nil {
		var got []byte
		got, err = io.ReadAll(obj)
		_ = obj.Close()
		if err == nil && !bytes.Equal(got, body) {
			err = errors.New("content differs")
		}
	}
	if err != nil {
		return s.explain("reading the test object back (needs s3:GetObject)", err)
	}
	if err := c.RemoveObject(ctx, s.bucket, key, minio.RemoveObjectOptions{}); err != nil {
		return s.explain("deleting the test object (needs s3:DeleteObject)", err)
	}
	return nil
}

// explain turns an S3 client error into an actionable message.
func (s *S3) explain(what string, err error) error {
	hint := s3Hint(err)
	if hint == "" {
		return fmt.Errorf("s3: %s at %s: %w", what, s.endpoint, err)
	}
	return fmt.Errorf("s3: %s at %s: %w\n  hint: %s", what, s.endpoint, err, hint)
}

func s3Hint(err error) string {
	var dnsErr *net.DNSError
	msg := err.Error()
	switch code := minio.ToErrorResponse(err).Code; {
	case errors.As(err, &dnsErr):
		return fmt.Sprintf("cannot resolve %q. Inside docker compose use the service name (e.g. http://minio:9000) and make sure buffer and minio share a network; outside docker use a resolvable host name or IP", dnsErr.Name)
	case errors.Is(err, errConnRefused):
		return "connection refused: check host and port (the MinIO S3 API listens on 9000, the web console on 9001) and that MinIO is running"
	case errors.Is(err, context.DeadlineExceeded) || isTimeout(err):
		return "no answer in time: check the endpoint, firewalls and that both containers are on the same docker network"
	case strings.Contains(msg, "server gave HTTP response to HTTPS client"):
		return "the server speaks plain HTTP: use an http:// endpoint or set use_ssl to false"
	case strings.Contains(msg, "first record does not look like a TLS handshake") || strings.Contains(msg, "HTTP request to an HTTPS server"):
		return "the server expects HTTPS: use an https:// endpoint or set use_ssl to true"
	case strings.Contains(msg, "x509:") || strings.Contains(msg, "tls:"):
		return "TLS certificate problem: inside a docker network prefer plain http to the internal MinIO address; otherwise use a certificate trusted by the system"
	case code == "InvalidAccessKeyId":
		return "unknown access key: check access_key (for MinIO: MINIO_ROOT_USER or a user created with mc admin user add)"
	case code == "SignatureDoesNotMatch":
		return "signature mismatch: check secret_key; behind a reverse proxy the Host header must reach MinIO unchanged (SigV4 signs it), so prefer the internal address (e.g. http://minio:9000) over a public URL"
	case code == "AuthorizationHeaderMalformed" || code == "InvalidRegion" || strings.Contains(msg, "region"):
		return "region mismatch: set file_storage.s3.region to the bucket's region (MinIO default: us-east-1)"
	case code == "AccessDenied":
		return "access denied: the credentials need s3:ListBucket, s3:GetObject, s3:PutObject and s3:DeleteObject on the bucket (and s3:CreateBucket if it does not exist)"
	case code == "NoSuchBucket":
		return "the bucket does not exist and could not be created"
	case code == "InvalidBucketName" || strings.HasPrefix(msg, "Bucket name"):
		return "invalid bucket name: 3-63 characters, lowercase letters, digits, '-' and '.'"
	}
	return ""
}

func isTimeout(err error) bool {
	var ne net.Error
	return errors.As(err, &ne) && ne.Timeout()
}

func notFound(err error) bool {
	code := minio.ToErrorResponse(err).Code
	return code == "NoSuchKey" || code == "NotFound"
}

// exists reports whether object (ns, id) exists.
func (s *S3) exists(ns, id string) (minio.ObjectInfo, bool, error) {
	ctx, cancel := s.opCtx()
	defer cancel()
	return s.existsContext(ctx, ns, id)
}

func (s *S3) existsContext(ctx context.Context, ns, id string) (minio.ObjectInfo, bool, error) {
	info, err := s.client.StatObject(ctx, s.bucket, s.key(ns, id), minio.StatObjectOptions{})
	if err == nil {
		return info, true, nil
	}
	if notFound(err) {
		return info, false, nil
	}
	return info, false, s.wrap("stat", err)
}

func (s *S3) wrap(op string, err error) error {
	return fmt.Errorf("blobstore: s3 %s: %w", op, err)
}

// upload is the stage's publish hook: PUT the staged file unless the object
// exists.
func (s *S3) upload(ctx context.Context, f *os.File, size int64, ns, id string) error {
	check, cancel := context.WithTimeout(ctx, s.opTO)
	defer cancel()
	if _, ok, err := s.existsContext(check, ns, id); err != nil {
		return err
	} else if ok {
		return ErrExists
	}
	opts := minio.PutObjectOptions{ContentType: "application/octet-stream", PartSize: s3PartSize, NumThreads: 2}
	opts.SetMatchETagExcept("*")
	_, err := s.client.PutObject(ctx, s.bucket, s.key(ns, id), io.NewSectionReader(f, 0, size), size, opts)
	if err != nil {
		if code := minio.ToErrorResponse(err).Code; code == "PreconditionFailed" {
			return ErrExists
		}
		return s.wrap("put", err)
	}
	return nil
}

// Create implements Store.
func (s *S3) Create(ns, id string, _ Hint) (Upload, error) { return s.create(ns, id) }

// CreatePartial implements Resumable.
func (s *S3) CreatePartial(ns, id string, _ Hint, meta []byte) (PartialUpload, error) {
	return s.createPartial(ns, id, meta)
}

// ResumePartial implements Resumable.
func (s *S3) ResumePartial(ns, id string, _ Hint) (PartialUpload, error) {
	return s.resumePartial(ns, id)
}

// StatPartial implements Resumable.
func (s *S3) StatPartial(ns, id string) (Partial, error) { return s.statPartial(ns, id) }

// Partials implements Resumable.
func (s *S3) Partials() ([]Partial, error) { return s.partials() }

// TruncatePartial implements Resumable.
func (s *S3) TruncatePartial(ns, id string, size int64) error {
	return s.truncatePartial(ns, id, size)
}

// DeletePartial implements Resumable.
func (s *S3) DeletePartial(ns, id string) error { return s.deletePartial(ns, id) }

// Open implements Store: a ranged GET pinned to the object's ETag.
func (s *S3) Open(ns, id string, offset int64) (io.ReadCloser, error) {
	if err := checkNames(ns, id); err != nil {
		return nil, err
	}
	info, ok, err := s.exists(ns, id)
	if err != nil {
		return nil, err
	} else if !ok {
		return nil, ErrNotFound
	}
	if offset < 0 || offset > info.Size {
		return nil, fmt.Errorf("blobstore: offset %d outside blob of %d bytes", offset, info.Size)
	}
	if offset == info.Size {
		return io.NopCloser(bytes.NewReader(nil)), nil
	}
	opts := minio.GetObjectOptions{}
	if err := opts.SetMatchETag(info.ETag); err != nil {
		return nil, s.wrap("get", err)
	}
	if offset > 0 {
		if err := opts.SetRange(offset, 0); err != nil {
			return nil, s.wrap("get", err)
		}
	}
	obj, err := s.client.GetObject(context.Background(), s.bucket, s.key(ns, id), opts)
	if err != nil {
		return nil, s.wrap("get", err)
	}
	// Stat sends the request, so a missing object is reported here.
	if _, err := obj.Stat(); err != nil {
		_ = obj.Close()
		if notFound(err) || minio.ToErrorResponse(err).Code == "PreconditionFailed" {
			return nil, ErrNotFound
		}
		return nil, s.wrap("get", err)
	}
	return obj, nil
}

// Delete implements Store.
func (s *S3) Delete(ns, id string) error {
	if err := checkNames(ns, id); err != nil {
		return err
	}
	ctx, cancel := s.opCtx()
	defer cancel()
	if err := s.client.RemoveObject(ctx, s.bucket, s.key(ns, id), minio.RemoveObjectOptions{}); err != nil && !notFound(err) {
		return s.wrap("delete", err)
	}
	return nil
}

// DeleteNamespace implements Store (objects and local partial uploads).
func (s *S3) DeleteNamespace(ns string) error {
	if !validName(ns) {
		return ErrInvalidName
	}
	ids, err := s.List(ns)
	if err != nil {
		return err
	}
	for _, id := range ids {
		if err := s.Delete(ns, id); err != nil {
			return err
		}
	}
	return s.deleteNamespacePartials(ns)
}

// list returns the names directly below prefix: objects (dirs=false) or
// "directories" (dirs=true).
func (s *S3) list(prefix string, dirs bool) ([]string, error) {
	ctx, cancel := s.opCtx()
	defer cancel()
	var out []string
	for obj := range s.client.ListObjects(ctx, s.bucket, minio.ListObjectsOptions{Prefix: prefix}) {
		if obj.Err != nil {
			return nil, s.wrap("list", obj.Err)
		}
		name, isDir := strings.CutSuffix(strings.TrimPrefix(obj.Key, prefix), "/")
		if isDir == dirs && validName(name) {
			out = append(out, name)
		}
	}
	sort.Strings(out)
	return out, nil
}

// List implements Store.
func (s *S3) List(ns string) ([]string, error) {
	if !validName(ns) {
		return nil, ErrInvalidName
	}
	return s.list(s.prefix+ns+"/", false)
}

// Namespaces implements Store.
func (s *S3) Namespaces() ([]string, error) { return s.list(s.prefix, true) }

// Usage implements Store.
func (s *S3) Usage(ns string) (int64, error) {
	if !validName(ns) {
		return 0, ErrInvalidName
	}
	ctx, cancel := s.opCtx()
	defer cancel()
	var total int64
	for obj := range s.client.ListObjects(ctx, s.bucket, minio.ListObjectsOptions{Prefix: s.prefix + ns + "/"}) {
		if obj.Err != nil {
			return 0, s.wrap("list", obj.Err)
		}
		total += obj.Size
	}
	return total, nil
}
