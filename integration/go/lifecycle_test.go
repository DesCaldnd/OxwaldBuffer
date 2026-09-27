package integration

import (
	"bytes"
	"io/fs"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/pkg/e2e"
)

// TestRestartGracefulAndNoPlaintext: SIGTERM closes streams with
// SERVER_SHUTTING_DOWN and exits 0; a restart keeps the certificate, the JWT
// key (old tokens still valid) and the data; neither the data dir nor the
// logs ever contain a clip plaintext, a password or a token.
func TestRestartGracefulAndNoPlaintext(t *testing.T) {
	s := startServer(t, baseConfig(nsPlain("family", pwFamily), nsHashed(t, "work", pwWork)))
	ctx := testCtx(t, 90*time.Second)
	if !strings.Contains(s.Logs.String(), e2e.FormatCertFingerprint(s.Fingerprint)) {
		t.Fatal("banner does not show the certificate fingerprint")
	}
	cs, subs := group(t, s, "family", pwFamily, "A", "B")
	a, b := cs[0], cs[1]
	w := s.LoggedIn(ctx, t, "work", pwWork, "W")

	const secretText = "TOP-SECRET-PLAINTEXT-canary-5f1e2d"
	clip, err := a.PushText(ctx, secretText)
	if err != nil {
		t.Fatal(err)
	}
	// A recognisable image payload too (repeated pattern, easy to spot).
	img := bytes.Repeat([]byte("IMAGE-CANARY-9c7b|"), 64<<10)
	imgClip, err := b.Push(ctx, bufferv1.ClipKind_CLIP_KIND_IMAGE, "image/png", img)
	if err != nil {
		t.Fatal(err)
	}
	if err := a.Refresh(ctx); err != nil { // puts a refresh token through the logs path
		t.Fatal(err)
	}
	fp1 := s.Fingerprint
	jwt1, _ := os.ReadFile(filepath.Join(s.DataDir, "jwt_ed25519.pem"))
	tokA := a.Tokens()

	// Graceful stop: open streams get UNAVAILABLE / SERVER_SHUTTING_DOWN.
	start := time.Now()
	if code := s.Stop(); code != 0 {
		t.Fatalf("exit code %d after SIGTERM", code)
	}
	t.Logf("graceful stop took %v", time.Since(start))
	for _, sub := range subs {
		wantReason(t, sub.Err(), bufferv1.ErrorReason_ERROR_REASON_SERVER_SHUTTING_DOWN)
	}

	scan := func(stage string) {
		t.Helper()
		secrets := map[string]string{
			"clip text": secretText, "image": "IMAGE-CANARY-9c7b", "family password": pwFamily, "work password": pwWork,
			"access token": tokA.AccessToken, "refresh token": tokA.RefreshToken,
		}
		files := 0
		filepath.WalkDir(s.DataDir, func(p string, d fs.DirEntry, err error) error {
			if err != nil || d.IsDir() {
				return err
			}
			files++
			data, err := os.ReadFile(p)
			if err != nil {
				t.Fatal(err)
			}
			for what, sec := range secrets {
				if bytes.Contains(data, []byte(sec)) {
					t.Errorf("%s: %s found in %s", stage, what, p)
				}
			}
			return nil
		})
		if files == 0 {
			t.Fatal("empty data dir")
		}
		cfg, _ := os.ReadFile(s.ConfigPath)
		logs := s.Logs.String()
		for what, sec := range secrets {
			if strings.Contains(logs, sec) {
				t.Errorf("%s: %s found in server logs", stage, what)
			}
			if bytes.Contains(cfg, []byte(sec)) {
				t.Errorf("%s: %s found in config.json", stage, what)
			}
		}
	}
	scan("after first run")

	s.Start()
	if !bytes.Equal(s.Fingerprint, fp1) {
		t.Fatal("certificate changed across restart")
	}
	if jwt2, _ := os.ReadFile(filepath.Join(s.DataDir, "jwt_ed25519.pem")); !bytes.Equal(jwt1, jwt2) {
		t.Fatal("JWT key changed across restart")
	}
	a2 := s.Device(t, "family", pwFamily, "A")
	// Old access token (signed before restart) is still accepted.
	ld, err := a2.Keys.ListDevices(bearer(ctx, tokA.AccessToken), &bufferv1.ListDevicesRequest{})
	if err != nil || len(ld.Devices) != 2 || ld.CurrentEpoch != 1 {
		t.Fatalf("old token after restart: %v %v", ld, err)
	}
	// Data survived: the original device fetches both clips over a new connection.
	a.Rebind(s.Conn(t))
	got, _, err := a.Fetch(ctx, clip.Header.ClipId)
	if err != nil || string(got) != secretText {
		t.Fatal(string(got), err)
	}
	got, _, err = a.Fetch(ctx, imgClip.Header.ClipId)
	if err != nil || !bytes.Equal(got, img) {
		t.Fatal(err)
	}
	// Refresh tokens survived too.
	if err := a.Refresh(ctx); err != nil {
		t.Fatal(err)
	}
	w.Rebind(s.Conn(t))
	if _, err := loginRetry(ctx, w); err != nil {
		t.Fatal(err)
	}
	if code := s.Stop(); code != 0 {
		t.Fatalf("exit code %d", code)
	}
	scan("after restart")
}
