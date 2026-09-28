package integration

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"net"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/johannesboyne/gofakes3"
	"github.com/johannesboyne/gofakes3/backend/s3mem"
	"github.com/minio/minio-go/v7"
	"github.com/minio/minio-go/v7/pkg/credentials"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/pkg/e2e"
)

// s3Target is an S3 endpoint for the S3 tier tests.
type s3Target struct {
	Endpoint, AccessKey, SecretKey string
	Real                           bool // a real MinIO (checks signatures)
}

// newS3Target returns an S3 endpoint:
//
//   - BUFFER_IT_MINIO=1: a real MinIO, either BUFFER_IT_MINIO_ENDPOINT
//     (http://host:port; keys BUFFER_IT_MINIO_ACCESS_KEY /
//     BUFFER_IT_MINIO_SECRET_KEY, default minioadmin) or a local server
//     binary (BUFFER_IT_MINIO_BIN, else "minio" in PATH) started on a free
//     port with a temporary data directory;
//   - otherwise an in-process fake S3 (gofakes3; no signature checks).
func newS3Target(t *testing.T) s3Target {
	t.Helper()
	if os.Getenv("BUFFER_IT_MINIO") != "1" {
		srv := httptest.NewServer(gofakes3.New(s3mem.New()).Server())
		t.Cleanup(srv.Close)
		return s3Target{Endpoint: srv.URL, AccessKey: "fake-access", SecretKey: "fake-secret-key"}
	}
	env := func(k, def string) string {
		if v := os.Getenv(k); v != "" {
			return v
		}
		return def
	}
	tg := s3Target{AccessKey: env("BUFFER_IT_MINIO_ACCESS_KEY", "minioadmin"), SecretKey: env("BUFFER_IT_MINIO_SECRET_KEY", "minioadmin"), Real: true}
	if ep := os.Getenv("BUFFER_IT_MINIO_ENDPOINT"); ep != "" {
		tg.Endpoint = ep
		tg.waitReady(t)
		return tg
	}
	bin := os.Getenv("BUFFER_IT_MINIO_BIN")
	if bin == "" {
		var err error
		if bin, err = exec.LookPath("minio"); err != nil {
			t.Fatal("BUFFER_IT_MINIO=1 needs BUFFER_IT_MINIO_ENDPOINT, BUFFER_IT_MINIO_BIN or a minio binary in PATH")
		}
	}
	port, console := freePort(t), freePort(t)
	addr := net.JoinHostPort("127.0.0.1", strconv.Itoa(port))
	cmd := exec.Command(bin, "server", "--quiet", "--address", addr, "--console-address", net.JoinHostPort("127.0.0.1", strconv.Itoa(console)), t.TempDir())
	cmd.Env = append(os.Environ(), "MINIO_ROOT_USER="+tg.AccessKey, "MINIO_ROOT_PASSWORD="+tg.SecretKey)
	var logs syncBuffer
	cmd.Stdout, cmd.Stderr = &logs, &logs
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		cmd.Process.Kill()
		cmd.Wait()
		if t.Failed() {
			t.Logf("minio logs:\n%s", logs.String())
		}
	})
	tg.Endpoint = "http://" + addr
	tg.waitReady(t)
	return tg
}

// waitReady waits until the S3 API answers an authenticated request.
func (tg s3Target) waitReady(t *testing.T) {
	t.Helper()
	c := tg.client(t)
	waitFor(t, 60*time.Second, "minio ready", func() bool {
		ctx, cancel := context.WithTimeout(context.Background(), time.Second)
		defer cancel()
		_, err := c.ListBuckets(ctx)
		return err == nil
	})
}

// client is a path-style S3 client for assertions.
func (tg s3Target) client(t *testing.T) *minio.Client {
	t.Helper()
	host, secure := strings.TrimPrefix(strings.TrimPrefix(tg.Endpoint, "http://"), "https://"), strings.HasPrefix(tg.Endpoint, "https://")
	c, err := minio.New(host, &minio.Options{Creds: credentials.NewStaticV4(tg.AccessKey, tg.SecretKey, ""), Secure: secure,
		Region: "us-east-1", BucketLookup: minio.BucketLookupPath})
	if err != nil {
		t.Fatal(err)
	}
	return c
}

// objects lists the object keys (and sizes) under prefix.
func (tg s3Target) objects(t *testing.T, bucket, prefix string) map[string]int64 {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	out := map[string]int64{}
	for o := range tg.client(t).ListObjects(ctx, bucket, minio.ListObjectsOptions{Prefix: prefix, Recursive: true}) {
		if o.Err != nil {
			t.Fatal(o.Err)
		}
		out[o.Key] = o.Size
	}
	return out
}

func randomBucket() string {
	var b [6]byte
	rand.Read(b[:])
	return "buffer-it-" + hex.EncodeToString(b[:])
}

// TestFilesS3Tier: with file_storage.s3 (applies_to "all") files are stored
// as objects "<prefix><ns>/<id>" in a bucket the server creates at startup;
// uploads (also resumable partials) are staged on local disk and uploaded
// at commit; download with from_chunk, restart and delete work as with the
// local tiers. Runs against a real MinIO with BUFFER_IT_MINIO=1.
func TestFilesS3Tier(t *testing.T) {
	tg := newS3Target(t)
	bucket := randomBucket()
	secretFile := filepath.Join(t.TempDir(), "s3-secret")
	if err := os.WriteFile(secretFile, []byte(tg.SecretKey+"\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	cfg := baseConfig(nsPlain("family", pwFamily))
	cfg["file_storage"] = map[string]any{"min_free_disk_mb": 0, "s3": map[string]any{
		"endpoint": tg.Endpoint, "bucket": bucket, "access_key": tg.AccessKey, "secret_key_file": secretFile,
		"prefix": "it", "applies_to": "all",
	}}
	s := startServer(t, cfg)
	if !strings.Contains(s.Logs.String(), "S3 tier ready") {
		t.Fatalf("no S3 startup log:\n%s", s.Logs.String())
	}
	ctx := testCtx(t, 120*time.Second)
	cs, _ := group(t, s, "family", pwFamily, "Mac", "Phone")
	a, b := cs[0], cs[1]

	plain := make([]byte, 3*e2e.DefaultChunkSize+77)
	rand.Read(plain)
	info, err := a.UploadFileBytes(ctx, "s3.bin", "application/octet-stream", plain)
	if err != nil {
		t.Fatal(err)
	}
	key := "it/family/" + info.Header.FileId
	if objs := tg.objects(t, bucket, "it/"); objs[key] != int64(info.CiphertextSize) || len(objs) != 1 {
		t.Fatalf("objects %v, want %s (%d bytes)", objs, key, info.CiphertextSize)
	}
	var out bytes.Buffer
	if _, next, err := b.DownloadFileFrom(ctx, info.Header.FileId, 2, &out, nil); err != nil || next != 4 ||
		!bytes.Equal(out.Bytes(), plain[2*e2e.DefaultChunkSize:]) {
		t.Fatalf("download from chunk 2: next %d err %v", next, err)
	}

	// resumable upload: the partial stays on local disk until commit
	p, err := a.PrepareFile("partial.bin", "application/octet-stream", plain, 0)
	if err != nil {
		t.Fatal(err)
	}
	if err := a.UploadPreparedBroken(ctx, p, 2); err != nil {
		t.Fatal(err)
	}
	if objs := tg.objects(t, bucket, "it/"); len(objs) != 1 {
		t.Fatalf("partial upload visible in the bucket: %v", objs)
	}
	if code := s.Stop(); code != 0 {
		t.Fatalf("exit code %d", code)
	}
	s.Start()
	a.Rebind(s.Conn(t))
	b.Rebind(s.Conn(t))
	st, err := a.GetUploadStatus(ctx, p.ID())
	if err != nil || st.State != bufferv1.UploadState_UPLOAD_STATE_PARTIAL || st.NextChunk != 2 {
		t.Fatalf("status after restart %v %v", st, err)
	}
	if _, err := a.ResumePrepared(ctx, p, 2); err != nil {
		t.Fatal(err)
	}
	out.Reset()
	if _, err := b.DownloadFile(ctx, p.ID(), &out); err != nil || !bytes.Equal(out.Bytes(), plain) {
		t.Fatalf("download after resume: %v", err)
	}
	// the first file survived the restart too
	out.Reset()
	if _, err := b.DownloadFile(ctx, info.Header.FileId, &out); err != nil || !bytes.Equal(out.Bytes(), plain) {
		t.Fatalf("download after restart: %v", err)
	}
	if objs := tg.objects(t, bucket, "it/"); len(objs) != 2 {
		t.Fatalf("objects %v", objs)
	}
	if err := a.DeleteFile(ctx, info.Header.FileId); err != nil {
		t.Fatal(err)
	}
	if objs := tg.objects(t, bucket, "it/"); len(objs) != 1 || objs[key] != 0 {
		t.Fatalf("object not deleted: %v", objs)
	}
	if strings.Contains(s.Logs.String(), tg.SecretKey) {
		t.Fatal("S3 secret key in the server logs")
	}
	// no probe objects are left behind
	if objs := tg.objects(t, bucket, ""); len(objs) != 1 {
		t.Fatalf("bucket content %v", objs)
	}
}

// TestFilesS3StartupErrors: a misconfigured S3 tier stops the server at
// startup with an actionable message.
func TestFilesS3StartupErrors(t *testing.T) {
	tg := newS3Target(t)
	run := func(s3 map[string]any) string {
		t.Helper()
		dir := t.TempDir()
		cfg := baseConfig(nsPlain("family", pwFamily))
		cfg["listen"] = "127.0.0.1:0"
		cfg["file_storage"] = map[string]any{"s3": s3}
		data, _ := json.Marshal(cfg)
		p := filepath.Join(dir, "config.json")
		os.WriteFile(p, data, 0o600)
		ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
		defer cancel()
		out, err := exec.CommandContext(ctx, serverBin, "serve", "--config", p, "--data-dir", filepath.Join(dir, "data")).CombinedOutput()
		if err == nil {
			t.Fatalf("server started with %v:\n%s", s3, out)
		}
		return string(out)
	}
	refused := net.JoinHostPort("127.0.0.1", strconv.Itoa(freePort(t)))
	if out := run(map[string]any{"endpoint": "http://" + refused, "bucket": "b-1", "access_key": "a", "secret_key": "s"}); !strings.Contains(out, "connection refused") ||
		!strings.Contains(out, "hint:") {
		t.Fatalf("refused:\n%s", out)
	}
	if out := run(map[string]any{"endpoint": "http://no-such-host.invalid:9000", "bucket": "b-1", "access_key": "a", "secret_key": "s"}); !strings.Contains(out, "cannot resolve") {
		t.Fatalf("dns:\n%s", out)
	}
	host := strings.TrimPrefix(tg.Endpoint, "http://")
	if out := run(map[string]any{"endpoint": "https://" + host, "bucket": "b-1", "access_key": "a", "secret_key": "s"}); !strings.Contains(out, "use_ssl") {
		t.Fatalf("tls mismatch:\n%s", out)
	}
	if !tg.Real {
		return // the fake S3 does not check credentials
	}
	if out := run(map[string]any{"endpoint": tg.Endpoint, "bucket": "b-1", "access_key": tg.AccessKey, "secret_key": "wrong-secret"}); !strings.Contains(out, "signature mismatch") {
		t.Fatalf("wrong secret:\n%s", out)
	}
	if out := run(map[string]any{"endpoint": tg.Endpoint, "bucket": "b-1", "access_key": "unknown-key", "secret_key": "wrong-secret"}); !strings.Contains(out, "unknown access key") {
		t.Fatalf("wrong access key:\n%s", out)
	}
}
