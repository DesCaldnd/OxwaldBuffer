package blobstore

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/johannesboyne/gofakes3"
	"github.com/johannesboyne/gofakes3/backend/s3mem"
	"github.com/minio/minio-go/v7"
)

// fakeS3 is an in-process S3 server that records the Host header and path
// of every request (path-style addressing check).
type fakeS3 struct {
	srv   *httptest.Server
	mu    sync.Mutex
	hosts map[string]bool
	paths []string
}

func newFakeS3(t *testing.T) *fakeS3 {
	t.Helper()
	f := &fakeS3{hosts: map[string]bool{}}
	h := gofakes3.New(s3mem.New()).Server()
	f.srv = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		f.mu.Lock()
		f.hosts[r.Host] = true
		f.paths = append(f.paths, r.URL.Path)
		f.mu.Unlock()
		h.ServeHTTP(w, r)
	}))
	t.Cleanup(f.srv.Close)
	return f
}

func (f *fakeS3) opts(t *testing.T) S3Options {
	return S3Options{
		Endpoint: f.srv.URL, Bucket: "buffer-test", AccessKey: "ak", SecretKey: "sk",
		StagingDir: filepath.Join(t.TempDir(), "staging"), ProbeTimeout: 5 * time.Second,
	}
}

func openS3(t *testing.T, o S3Options) *S3 {
	t.Helper()
	s, err := OpenS3(context.Background(), o)
	if err != nil {
		t.Fatal(err)
	}
	return s
}

func TestS3CommitCanBeCanceled(t *testing.T) {
	backend := gofakes3.New(s3mem.New()).Server()
	started := make(chan struct{}, 1)
	stopped := make(chan struct{})
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodPut && strings.HasSuffix(r.URL.Path, "/"+id1) {
			select {
			case started <- struct{}{}:
			default:
			}
			select {
			case <-r.Context().Done():
			case <-stopped:
			}
			return
		}
		backend.ServeHTTP(w, r)
	}))
	defer server.Close()
	defer close(stopped)
	s := openS3(t, (&fakeS3{srv: server}).opts(t))
	upload, err := s.Create(ns, id1, Hint{})
	if err != nil {
		t.Fatal(err)
	}
	defer upload.Abort()
	if _, err := upload.Write([]byte("ciphertext")); err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	result := make(chan error, 1)
	go func() { result <- CommitUpload(ctx, upload) }()
	select {
	case <-started:
	case <-time.After(5 * time.Second):
		t.Fatal("S3 PUT did not start")
	}
	cancel()
	select {
	case err := <-result:
		if !errors.Is(err, context.Canceled) {
			t.Fatalf("canceling S3 PUT returned %v", err)
		}
	case <-time.After(5 * time.Second):
		t.Fatal("S3 PUT did not stop after cancellation")
	}
}

func TestS3RoundTrip(t *testing.T) {
	f := newFakeS3(t)
	o := f.opts(t)
	o.Prefix = "buf/"
	s := openS3(t, o)
	if !strings.Contains(s.Describe(), "buffer-test") || strings.Contains(s.Describe(), "sk") {
		t.Fatalf("describe %q", s.Describe())
	}
	data := bytes.Repeat([]byte("0123456789"), 1000)
	put(t, s, ns, id1, data)
	put(t, s, "work", id2, []byte("w"))
	if got := read(t, s, ns, id1, 0); !bytes.Equal(got, data) {
		t.Fatal("content")
	}
	if got := read(t, s, ns, id1, 9995); string(got) != "56789" {
		t.Fatalf("range %q", got)
	}
	if got := read(t, s, ns, id1, int64(len(data))); len(got) != 0 {
		t.Fatal("offset == size")
	}
	if _, err := s.Open(ns, id1, int64(len(data))+1); err == nil {
		t.Fatal("offset beyond size")
	}
	if _, err := s.Open(ns, id2, 0); !errors.Is(err, ErrNotFound) {
		t.Fatalf("missing: %v", err)
	}
	if ids, err := s.List(ns); err != nil || len(ids) != 1 || ids[0] != id1 {
		t.Fatalf("list %v %v", ids, err)
	}
	if nss, err := s.Namespaces(); err != nil || strings.Join(nss, ",") != "family,work" {
		t.Fatalf("namespaces %v %v", nss, err)
	}
	if n, err := s.Usage(ns); err != nil || n != int64(len(data)) {
		t.Fatalf("usage %d %v", n, err)
	}
	// no overwrite
	u, _ := s.Create(ns, id1, Hint{})
	u.Write([]byte("other"))
	if err := u.Commit(); !errors.Is(err, ErrExists) {
		t.Fatalf("overwrite: %v", err)
	}
	u.Abort()
	if tmp := tmpEntries(t, s.StagingDir()); len(tmp) != 0 {
		t.Fatalf("staging left %v", tmp)
	}
	if err := s.Delete(ns, id1); err != nil {
		t.Fatal(err)
	}
	if err := s.Delete(ns, id1); err != nil {
		t.Fatalf("delete twice: %v", err)
	}
	if err := s.DeleteNamespace("work"); err != nil {
		t.Fatal(err)
	}
	if nss, _ := s.Namespaces(); len(nss) != 0 {
		t.Fatalf("namespaces left %v", nss)
	}
	// path-style: every request goes to the endpoint host, never bucket.host
	f.mu.Lock()
	defer f.mu.Unlock()
	host := strings.TrimPrefix(f.srv.URL, "http://")
	if len(f.hosts) != 1 || !f.hosts[host] {
		t.Fatalf("hosts %v", f.hosts)
	}
	for _, p := range f.paths {
		if p != "/" && !strings.HasPrefix(p, "/buffer-test") {
			t.Fatalf("not path-style: %s", p)
		}
	}
}

func TestS3PartialsStayLocal(t *testing.T) {
	f := newFakeS3(t)
	o := f.opts(t)
	s := openS3(t, o)
	u, err := s.CreatePartial(ns, id1, Hint{}, []byte("meta"))
	if err != nil {
		t.Fatal(err)
	}
	u.Write([]byte("hello "))
	if err := u.Suspend(6, nil); err != nil {
		t.Fatal(err)
	}
	if ids, _ := s.List(ns); len(ids) != 0 {
		t.Fatal("partial uploaded before commit")
	}
	// survives a restart of the store
	s = openS3(t, o)
	if p, err := s.StatPartial(ns, id1); err != nil || p.Size != 6 {
		t.Fatalf("stat %+v %v", p, err)
	}
	if ps, _ := s.Partials(); len(ps) != 1 {
		t.Fatalf("partials %v", ps)
	}
	u, err = s.ResumePartial(ns, id1, Hint{})
	if err != nil {
		t.Fatal(err)
	}
	u.Write([]byte("world"))
	if err := u.Commit(); err != nil {
		t.Fatal(err)
	}
	if got := read(t, s, ns, id1, 0); string(got) != "hello world" {
		t.Fatalf("got %q", got)
	}
	if ps, _ := s.Partials(); len(ps) != 0 {
		t.Fatal("partial kept after commit")
	}
	u, _ = s.CreatePartial(ns, id2, Hint{}, []byte("m"))
	u.Suspend(0, nil)
	if err := s.DeletePartial(ns, id2); err != nil {
		t.Fatal(err)
	}
	if _, err := s.StatPartial(ns, id2); !errors.Is(err, ErrNotFound) {
		t.Fatal(err)
	}
}

func TestS3BucketCreatedAndProbeObjectRemoved(t *testing.T) {
	f := newFakeS3(t)
	o := f.opts(t)
	o.Bucket = "fresh-bucket"
	openS3(t, o)
	s := openS3(t, o) // existing bucket
	if nss, err := s.Namespaces(); err != nil || len(nss) != 0 {
		t.Fatalf("probe object visible: %v %v", nss, err)
	}
	ctx := context.Background()
	n := 0
	for obj := range s.client.ListObjects(ctx, "fresh-bucket", minio.ListObjectsOptions{Recursive: true}) {
		n++
		t.Logf("left: %s", obj.Key)
	}
	if n != 0 {
		t.Fatal("probe object left")
	}
}

func TestTieredWithS3(t *testing.T) {
	for _, applies := range []string{S3AppliesToAll, S3AppliesToLarge} {
		t.Run(applies, func(t *testing.T) {
			f := newFakeS3(t)
			o := f.opts(t)
			s3 := openS3(t, o)
			base := t.TempDir()
			ff := &fakeFree{free: map[string]uint64{}}
			tr, err := OpenTiered(TieredOptions{PrimaryDir: filepath.Join(base, "files"), S3: s3, S3AppliesTo: applies, FreeSpace: ff.fn})
			if err != nil {
				t.Fatal(err)
			}
			tr.SetLimits(Limits{LargeThreshold: 100, MinFree: 10})
			if tr.Tiers()[TierS3] != o.StagingDir {
				t.Fatalf("tiers %v", tr.Tiers())
			}
			small := putSized(t, tr, ns, id1, make([]byte, 50))
			big := putSized(t, tr, ns, id2, make([]byte, 150))
			wantSmall := TierPrimary
			if applies == S3AppliesToAll {
				wantSmall = TierS3
			}
			if small.Tier() != wantSmall || big.Tier() != TierS3 {
				t.Fatalf("tiers %s %s", small.Tier(), big.Tier())
			}
			if ids, _ := s3.List(ns); (applies == S3AppliesToAll) != (len(ids) == 2) {
				t.Fatalf("s3 objects %v", ids)
			}
			if got := read(t, tr, ns, id2, 100); len(got) != 50 {
				t.Fatal("read from s3 tier")
			}
			// the free-space guard checks the staging disk
			ff.set(o.StagingDir, 100)
			if _, err := tr.Create(ns, "01890000-0000-7000-8000-000000000003", Hint{PlaintextSize: 150, Size: 150}); !errors.Is(err, ErrNoSpace) {
				t.Fatalf("staging guard: %v", err)
			}
			// partials on the S3 tier
			p, err := tr.CreatePartial(ns, "01890000-0000-7000-8000-000000000004", Hint{PlaintextSize: 50, Size: 50}, []byte("m"))
			if err != nil {
				t.Fatal(err)
			}
			if p.Tier() != wantSmall {
				t.Fatalf("partial tier %s", p.Tier())
			}
			p.Write(make([]byte, 50))
			if err := p.Commit(); err != nil {
				t.Fatal(err)
			}
			if err := tr.DeleteNamespace(ns); err != nil {
				t.Fatal(err)
			}
			if ids, _ := tr.List(ns); len(ids) != 0 {
				t.Fatalf("left %v", ids)
			}
		})
	}
	if _, err := OpenTiered(TieredOptions{PrimaryDir: filepath.Join(t.TempDir(), "f"), S3: &S3{stage: &stage{}}, S3AppliesTo: "some"}); err == nil {
		t.Fatal("bad applies_to accepted")
	}
}

func TestParseS3Endpoint(t *testing.T) {
	cases := []struct {
		in       string
		ssl      bool
		host     string
		secure   bool
		wantFail bool
	}{
		{"minio:9000", false, "minio:9000", false, false},
		{"minio:9000", true, "minio:9000", true, false},
		{"http://minio:9000", true, "minio:9000", false, false},
		{"https://s3.example.com/", false, "s3.example.com", true, false},
		{"", false, "", false, true},
		{"minio:9000/bucket", false, "", false, true},
		{"http://minio:9000/bucket", false, "", false, true},
		{"ftp://minio", false, "", false, true},
		{"http://user:pw@minio:9000", false, "", false, true},
		{"http://", false, "", false, true},
	}
	for _, c := range cases {
		host, secure, err := parseS3Endpoint(c.in, c.ssl)
		if (err != nil) != c.wantFail || host != c.host || secure != c.secure {
			t.Errorf("%q: %q %v %v", c.in, host, secure, err)
		}
	}
}

func TestOpenS3Validation(t *testing.T) {
	base := S3Options{Endpoint: "minio:9000", Bucket: "b", AccessKey: "a", SecretKey: "s", StagingDir: t.TempDir()}
	for name, mut := range map[string]func(*S3Options){
		"endpoint": func(o *S3Options) { o.Endpoint = "" },
		"bucket":   func(o *S3Options) { o.Bucket = "" },
		"key ":     func(o *S3Options) { o.SecretKey = "" },
		"prefix":   func(o *S3Options) { o.Prefix = "noslash" },
		"staging":  func(o *S3Options) { o.StagingDir = "" },
	} {
		o := base
		mut(&o)
		if _, err := OpenS3(context.Background(), o); err == nil || !strings.Contains(err.Error(), name[:4]) {
			t.Errorf("%s: %v", name, err)
		}
	}
}

// s3ErrorServer answers every request with an S3 error.
func s3ErrorServer(t *testing.T, status int, code string) string {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/xml")
		w.WriteHeader(status)
		if r.Method != http.MethodHead {
			fmt.Fprintf(w, `<?xml version="1.0" encoding="UTF-8"?><Error><Code>%s</Code><Message>m</Message><Region>eu-west-1</Region></Error>`, code)
		}
	}))
	t.Cleanup(srv.Close)
	return srv.URL
}

func TestOpenS3ProbeHints(t *testing.T) {
	closed := httptest.NewServer(http.NotFoundHandler())
	closedURL := closed.URL
	closed.Close()
	tlsSrv := httptest.NewTLSServer(http.NotFoundHandler())
	t.Cleanup(tlsSrv.Close)
	plain := newFakeS3(t)
	// a listener that never answers
	silent, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { silent.Close() })
	cases := []struct {
		name     string
		endpoint string
		useSSL   bool
		want     string
	}{
		{"dns", "http://buffer-no-such-host.invalid:9000", false, "cannot resolve"},
		{"refused", closedURL, false, "connection refused"},
		{"https to http", strings.TrimPrefix(plain.srv.URL, "http://"), true, "plain HTTP"},
		{"http to https", "http://" + strings.TrimPrefix(tlsSrv.URL, "https://"), false, "expects HTTPS"},
		{"self-signed", tlsSrv.URL, false, "TLS certificate"},
		{"timeout", "http://" + silent.Addr().String(), false, "no answer in time"},
		{"access key", s3ErrorServer(t, 403, "InvalidAccessKeyId"), false, "unknown access key"},
		{"signature", s3ErrorServer(t, 403, "SignatureDoesNotMatch"), false, "Host header"},
		{"region", s3ErrorServer(t, 400, "AuthorizationHeaderMalformed"), false, "region mismatch"},
		{"denied", s3ErrorServer(t, 403, "AccessDenied"), false, "access denied"},
		{"bucket name", s3ErrorServer(t, 400, "InvalidBucketName"), false, "invalid bucket name"},
		{"short bucket", plain.srv.URL, false, "invalid bucket name"},
		{"other", s3ErrorServer(t, 500, "InternalError"), false, "s3: listing bucket"},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			bucket := "bkt"
			if c.name == "short bucket" {
				bucket = "b"
			}
			o := S3Options{Endpoint: c.endpoint, UseSSL: c.useSSL, Bucket: bucket, AccessKey: "a", SecretKey: "s",
				StagingDir: t.TempDir(), ProbeTimeout: 2 * time.Second}
			_, err := OpenS3(context.Background(), o)
			if err == nil || !strings.Contains(err.Error(), c.want) {
				t.Fatalf("got %v, want %q", err, c.want)
			}
			if strings.Contains(err.Error(), "\"s\"") {
				t.Fatal("secret in error")
			}
		})
	}
}

// TestS3OperationErrors: the server goes away after the probe.
func TestS3OperationErrors(t *testing.T) {
	f := newFakeS3(t)
	o := f.opts(t)
	s := openS3(t, o)
	put(t, s, ns, id1, []byte("x"))
	f.srv.Close() // the server goes away
	s.opTO = time.Second
	if _, err := s.Open(ns, id1, 0); err == nil || errors.Is(err, ErrNotFound) {
		t.Fatalf("open: %v", err)
	}
	if _, err := s.List(ns); err == nil {
		t.Fatal("list")
	}
	if _, err := s.Usage(ns); err == nil {
		t.Fatal("usage")
	}
	if err := s.Delete(ns, id1); err == nil {
		t.Fatal("delete")
	}
	if err := s.DeleteNamespace(ns); err == nil {
		t.Fatal("delete namespace")
	}
	u, _ := s.Create(ns, id2, Hint{})
	u.Write([]byte("y"))
	if err := u.Commit(); err == nil {
		t.Fatal("commit")
	}
	u.Abort()
	for _, f := range []func() error{
		func() error { _, err := s.Open("..", id1, 0); return err },
		func() error { return s.Delete(ns, "") },
		func() error { return s.DeleteNamespace(".x") },
		func() error { _, err := s.List("a/b"); return err },
		func() error { _, err := s.Usage(""); return err },
	} {
		if err := f(); !errors.Is(err, ErrInvalidName) {
			t.Fatalf("invalid name: %v", err)
		}
	}
}

// Ping probes the bucket with a bounded request and caches the result.
func TestS3Ping(t *testing.T) {
	f := newFakeS3(t)
	s := openS3(t, f.opts(t))
	if err := s.Ping(context.Background()); err != nil {
		t.Fatal(err)
	}
	f.mu.Lock()
	before := len(f.paths)
	f.mu.Unlock()
	f.srv.Close() // S3 goes away
	if err := s.Ping(context.Background()); err != nil {
		t.Fatalf("cached result: %v", err)
	}
	f.mu.Lock()
	if len(f.paths) != before {
		t.Fatal("cached ping sent a request")
	}
	f.mu.Unlock()
	s.pingMu.Lock()
	s.pingAt, s.pingTimeout = time.Time{}, 500*time.Millisecond
	s.pingMu.Unlock()
	start := time.Now()
	if err := s.Ping(context.Background()); err == nil || !strings.Contains(err.Error(), "unreachable") {
		t.Fatalf("ping of an unreachable S3: %v", err)
	}
	if d := time.Since(start); d > 3*time.Second {
		t.Fatalf("ping not bounded: %v", d)
	}
	// the failure is cached too
	if err := s.Ping(context.Background()); err == nil {
		t.Fatal("failure not cached")
	}
}
