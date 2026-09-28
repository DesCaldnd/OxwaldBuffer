package integration

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"os"
	"strings"
	"testing"
	"time"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/pkg/e2e"
	"buffer/server/pkg/testclient"
)

// TestDockerSmoke is driven by integration/docker/smoke.sh against a server
// started with docker compose (README §10.3 item 4). It is skipped unless
// BUFFER_SMOKE_ADDR is set. Environment:
//
//	BUFFER_SMOKE_ADDR   host:port of the container
//	BUFFER_SMOKE_FP     certificate SHA-256 (hex, spaces allowed)
//	BUFFER_SMOKE_PHASE  initial | added | restarted | files | files-restarted
//	BUFFER_SMOKE_STATE  JSON file passed between phases
//	BUFFER_SMOKE_NS     comma-separated name=password pairs to check
func TestDockerSmoke(t *testing.T) {
	addr := os.Getenv("BUFFER_SMOKE_ADDR")
	if addr == "" {
		t.Skip("BUFFER_SMOKE_ADDR not set (run integration/docker/smoke.sh)")
	}
	fp, err := hex.DecodeString(strings.ReplaceAll(os.Getenv("BUFFER_SMOKE_FP"), " ", ""))
	if err != nil || len(fp) != 32 {
		t.Fatalf("BUFFER_SMOKE_FP: %v", err)
	}
	conn, err := testclient.Dial(addr, fp)
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	ctx, cancel := context.WithTimeout(context.Background(), 120*time.Second)
	defer cancel()

	statePath := os.Getenv("BUFFER_SMOKE_STATE")
	state := map[string]string{} // namespace -> clip id pushed in phase initial/added
	if data, err := os.ReadFile(statePath); err == nil {
		json.Unmarshal(data, &state)
	}
	phase := os.Getenv("BUFFER_SMOKE_PHASE")
	for _, pair := range strings.Split(os.Getenv("BUFFER_SMOKE_NS"), ",") {
		ns, pw, ok := strings.Cut(pair, "=")
		if !ok {
			t.Fatalf("BUFFER_SMOKE_NS: bad pair %q", pair)
		}
		c, err := testclient.New(conn, ns, pw, "smoke-"+phase)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := loginRetry(ctx, c); err != nil {
			t.Fatalf("%s: login: %v", ns, err)
		}
		switch phase {
		case "initial", "added":
			text := "docker smoke " + ns
			clip, err := c.PushText(ctx, text)
			if err != nil {
				t.Fatalf("%s: push: %v", ns, err)
			}
			got, _, err := c.Fetch(ctx, "")
			if err != nil || string(got) != text {
				t.Fatalf("%s: fetch: %q %v", ns, got, err)
			}
			state[ns] = clip.Header.ClipId
		case "restarted":
			// A fresh device has no key yet, but the data must have survived.
			h, err := c.Clips.ListHistory(c.Ctx(ctx), &bufferv1.ListHistoryRequest{})
			if err != nil || len(h.Clips) == 0 || h.Clips[0].Header.ClipId != state[ns] {
				t.Fatalf("%s: history after down/up: %v %v (want %s)", ns, h, err, state[ns])
			}
		case "files":
			// compose profile "minio": the blob goes through the S3 tier.
			id, sum := smokeFiles(ctx, t, c)
			state["file:"+ns], state["filesha:"+ns] = id, sum
		case "files-restarted":
			// A fresh device has no key: compare the stored ciphertext.
			chunks, _, err := c.DownloadSignature(ctx, state["file:"+ns])
			if err != nil {
				t.Fatalf("%s: download after restart: %v", ns, err)
			}
			if got := ciphertextSHA(chunks); got != state["filesha:"+ns] {
				t.Fatalf("%s: ciphertext changed across restart", ns)
			}
		default:
			t.Fatalf("unknown BUFFER_SMOKE_PHASE %q", phase)
		}
		t.Logf("%s: phase %s ok", ns, phase)
	}
	data, _ := json.Marshal(state)
	if err := os.WriteFile(statePath, data, 0o600); err != nil {
		t.Fatal(err)
	}
}

// smokeFiles uploads a file (plain and resumed after a broken stream),
// downloads and verifies both and returns the id and ciphertext SHA-256 of
// the first one.
func smokeFiles(ctx context.Context, t *testing.T, c *testclient.Client) (string, string) {
	t.Helper()
	plain := bytes.Repeat([]byte("buffer-minio-smoke "), 200_000) // ~3.8 MB, 4 chunks
	info, err := c.UploadFileBytes(ctx, "smoke.bin", "application/octet-stream", plain)
	if err != nil {
		t.Fatalf("upload: %v", err)
	}
	var out bytes.Buffer
	if _, err := c.DownloadFile(ctx, info.Header.FileId, &out); err != nil || !bytes.Equal(out.Bytes(), plain) {
		t.Fatalf("download: %v", err)
	}
	p, err := c.PrepareFile("resumed.bin", "application/octet-stream", plain, 0)
	if err != nil {
		t.Fatal(err)
	}
	if err := c.UploadPreparedBroken(ctx, p, 2); err != nil {
		t.Fatalf("broken upload: %v", err)
	}
	if _, err := c.ResumePrepared(ctx, p, 2); err != nil {
		t.Fatalf("resume: %v", err)
	}
	out.Reset()
	if _, err := c.DownloadFile(ctx, p.ID(), &out); err != nil || !bytes.Equal(out.Bytes(), plain) {
		t.Fatalf("download resumed: %v", err)
	}
	chunks, _, err := c.DownloadSignature(ctx, info.Header.FileId)
	if err != nil {
		t.Fatal(err)
	}
	return info.Header.FileId, ciphertextSHA(chunks)
}

func ciphertextSHA(chunks []e2e.Chunk) string {
	h := sha256.New()
	for _, ch := range chunks {
		h.Write(ch.Ciphertext)
	}
	return hex.EncodeToString(h.Sum(nil))
}
