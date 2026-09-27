package integration

import (
	"context"
	"encoding/hex"
	"encoding/json"
	"os"
	"strings"
	"testing"
	"time"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/pkg/testclient"
)

// TestDockerSmoke is driven by integration/docker/smoke.sh against a server
// started with docker compose (README §10.3 item 4). It is skipped unless
// BUFFER_SMOKE_ADDR is set. Environment:
//
//	BUFFER_SMOKE_ADDR   host:port of the container
//	BUFFER_SMOKE_FP     certificate SHA-256 (hex, spaces allowed)
//	BUFFER_SMOKE_PHASE  initial | added | restarted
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
