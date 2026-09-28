package main

import (
	"bytes"
	"context"
	"encoding/hex"
	"errors"
	"io"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"

	"buffer/server/internal/config"
	"buffer/server/internal/grpcserver"
	"buffer/server/pkg/e2e"
)

func runCmd(args []string, stdin string) (int, string, string) {
	var out, errb bytes.Buffer
	code := run(context.Background(), args, strings.NewReader(stdin), &out, &errb)
	return code, out.String(), errb.String()
}

func TestVersionAndUsage(t *testing.T) {
	if c, out, _ := runCmd([]string{"version"}, ""); c != 0 || !strings.Contains(out, "buffer-server dev") {
		t.Fatal(out)
	}
	if c, _, _ := runCmd(nil, ""); c != 2 {
		t.Fatal("no args")
	}
	if c, _, e := runCmd([]string{"bogus"}, ""); c != 2 || !strings.Contains(e, "unknown command") {
		t.Fatal(e)
	}
	if c, out, _ := runCmd([]string{"help"}, ""); c != 0 || !strings.Contains(out, "hash-password") {
		t.Fatal(out)
	}
}

func TestHashPasswordStdin(t *testing.T) {
	c, out, errOut := runCmd([]string{"hash-password", "--stdin", "--memory-kib", "64", "--iterations", "1"}, "short\n")
	if c != 0 {
		t.Fatal(errOut)
	}
	h, err := e2e.ParsePasswordHash(strings.TrimSpace(out))
	if err != nil {
		t.Fatal(err)
	}
	m, _ := e2e.DeriveMaster("short", h.Salt, h.Params)
	if !h.VerifyAuthSecret(e2e.AuthSecret(m)) {
		t.Fatal("hash does not verify")
	}
	if !strings.Contains(errOut, "weak password") || strings.Contains(errOut, "short\n") {
		t.Fatalf("stderr %q", errOut)
	}
	if c, _, _ := runCmd([]string{"hash-password", "--stdin"}, "\n"); c != 1 {
		t.Fatal("empty password must fail")
	}
	if c, _, _ := runCmd([]string{"hash-password", "--memory-kib", "1"}, ""); c != 2 {
		t.Fatal("bad params")
	}
	if c, _, _ := runCmd([]string{"hash-password", "--nope"}, ""); c != 2 {
		t.Fatal("bad flag")
	}
}

func TestHashPasswordGenerate(t *testing.T) {
	c, out, errOut := runCmd([]string{"hash-password", "--generate", "--memory-kib", "64", "--iterations", "1"}, "")
	if c != 0 || !strings.Contains(out, "passphrase (shown once, 77.5 bits): ") || !strings.Contains(out, "password_hash: $buffer$v1$") {
		t.Fatal(out, errOut)
	}
	if strings.Contains(errOut, "weak") {
		t.Fatal(errOut)
	}
}

func TestHashPasswordPrompt(t *testing.T) {
	answers := []string{"correct-horse-battery-staple", "correct-horse-battery-staple"}
	orig := readSecret
	defer func() { readSecret = orig }()
	readSecret = func(string, io.Writer) (string, error) {
		a := answers[0]
		answers = answers[1:]
		return a, nil
	}
	c, out, _ := runCmd([]string{"hash-password", "--memory-kib", "64", "--iterations", "1"}, "")
	if c != 0 || !strings.HasPrefix(out, "$buffer$v1$") {
		t.Fatal(out)
	}
	answers = []string{"a-long-password-one", "a-long-password-two"}
	if c, _, e := runCmd([]string{"hash-password"}, ""); c != 1 || !strings.Contains(e, "do not match") {
		t.Fatal(e)
	}
	readSecret = func(string, io.Writer) (string, error) { return "", errors.New("no tty") }
	if c, _, _ := runCmd([]string{"hash-password"}, ""); c != 1 {
		t.Fatal("tty error")
	}
}

func TestCheckConfig(t *testing.T) {
	dir := t.TempDir()
	p := filepath.Join(dir, "config.json")
	os.WriteFile(p, []byte(`{"namespaces":[{"name":"a","password":"x","allow_weak_password":true}]}`), 0o600)
	c, out, errOut := runCmd([]string{"check-config", "--config", p}, "")
	if c != 0 || !strings.Contains(out, "1 namespace") || !strings.Contains(out, "will be hashed") || !strings.Contains(errOut, "weak") {
		t.Fatal(out, errOut)
	}
	// weak passwords are refused without the opt-out
	os.WriteFile(p, []byte(`{"namespaces":[{"name":"a","password":"change-me-to-a-long-passphrase"}]}`), 0o600)
	if c, _, e := runCmd([]string{"check-config", "--config", p}, ""); c != 1 || !strings.Contains(e, "weak password") {
		t.Fatal(e)
	}
	os.WriteFile(p, []byte("{\n \"namespaces\": [{}]}"), 0o600)
	if c, _, e := runCmd([]string{"check-config", "--config", p}, ""); c != 1 || !strings.Contains(e, "config.json:2:17") {
		t.Fatal(e)
	}
	if c, _, _ := runCmd([]string{"check-config", "--x"}, ""); c != 2 {
		t.Fatal("flag")
	}
}

func TestServeAndHealthcheck(t *testing.T) {
	dir := t.TempDir()
	p := filepath.Join(dir, "config.json")
	os.WriteFile(p, []byte(`{"listen":"127.0.0.1:0","namespaces":[]}`), 0o600)
	// Unhealthy when nothing listens.
	if c, _, _ := runCmd([]string{"healthcheck", "--addr", "127.0.0.1:1", "--timeout", "500ms"}, ""); c != 1 {
		t.Fatal("expected unhealthy")
	}
	app, err := grpcserver.New(grpcserver.Options{ConfigPath: p, DataDir: filepath.Join(dir, "data"), LogOutput: io.Discard})
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() { app.Run(ctx); close(done) }()
	defer func() { cancel(); <-done }()
	var code int
	var out string
	for i := 0; i < 50; i++ {
		code, out, _ = runCmd([]string{"healthcheck", "--addr", app.Addr().String()}, "")
		if code == 0 {
			break
		}
		time.Sleep(50 * time.Millisecond)
	}
	if code != 0 || !strings.Contains(out, "SERVING") {
		t.Fatal(out)
	}
	if a, sni := healthTarget(p); a != "127.0.0.1:0" || sni != "" {
		t.Fatal(a, sni)
	}
	if a, _ := healthTarget(filepath.Join(dir, "none")); a != "127.0.0.1:7443" {
		t.Fatal(a)
	}
	acme := filepath.Join(dir, "acme.json")
	os.WriteFile(acme, []byte(`{"tls":{"mode":"acme","domain":"clip.example","email":"a@b.c"},"namespaces":[]}`), 0o600)
	if _, sni := healthTarget(acme); sni != "clip.example" {
		t.Fatal(sni)
	}
	// serve fails fast with a bad config.
	if c, _, e := runCmd([]string{"serve", "--config", filepath.Join(dir, "none"), "--data-dir", filepath.Join(dir, "d2")}, ""); c != 1 || !strings.Contains(e, "config.example.json") {
		t.Fatal(e)
	}
	if c, _, _ := runCmd([]string{"serve", "--bad"}, ""); c != 2 {
		t.Fatal("flag")
	}
}

func TestServeRunsUntilCancelled(t *testing.T) {
	dir := t.TempDir()
	p := filepath.Join(dir, "config.json")
	os.WriteFile(p, []byte(`{"listen":"127.0.0.1:0","namespaces":[]}`), 0o600)
	ctx, cancel := context.WithTimeout(context.Background(), 300*time.Millisecond)
	defer cancel()
	var errb bytes.Buffer
	if c := run(ctx, []string{"serve", "--config", p, "--data-dir", filepath.Join(dir, "data")}, nil, io.Discard, &errb); c != 0 {
		t.Fatal(errb.String())
	}
	if !strings.Contains(errb.String(), "Buffer server dev") {
		t.Fatal(errb.String())
	}
}

func TestFingerprint(t *testing.T) {
	dir := t.TempDir()
	p := filepath.Join(dir, "config.json")
	os.WriteFile(p, []byte(`{"listen":"127.0.0.1:0","namespaces":[]}`), 0o600)
	data := filepath.Join(dir, "data")
	// nothing is created when the server has not run yet
	if c, _, e := runCmd([]string{"fingerprint", "--config", p, "--data-dir", data}, ""); c != 1 || !strings.Contains(e, "error:") {
		t.Fatal(c, e)
	}
	if _, err := os.Stat(data); !os.IsNotExist(err) {
		t.Fatal("data dir created")
	}
	cfg, _ := config.Load(p)
	served, err := grpcserver.BuildTLS(cfg, data) // what serve does
	if err != nil {
		t.Fatal(err)
	}
	c, out, e := runCmd([]string{"fingerprint", "--config", p, "--data-dir", data}, "")
	sum := served.CertSHA256
	if c != 0 || !strings.Contains(out, hex.EncodeToString(sum)) || !strings.Contains(out, e2e.FormatCertFingerprint(sum)) {
		t.Fatal(out, e)
	}
	// files mode reads cert_file; acme is not pinned
	files := filepath.Join(dir, "files.json")
	os.WriteFile(files, []byte(`{"tls":{"mode":"files","cert_file":`+strconv.Quote(filepath.Join(data, "tls_cert.pem"))+`,"key_file":"/k.pem"},"namespaces":[]}`), 0o600)
	if c, out, e := runCmd([]string{"fingerprint", "--config", files, "--data-dir", filepath.Join(dir, "none")}, ""); c != 0 ||
		!strings.Contains(out, hex.EncodeToString(sum)) {
		t.Fatal(out, e)
	}
	acme := filepath.Join(dir, "acme.json")
	os.WriteFile(acme, []byte(`{"tls":{"mode":"acme","domain":"clip.example","email":"a@b.c"},"namespaces":[]}`), 0o600)
	if c, _, e := runCmd([]string{"fingerprint", "--config", acme, "--data-dir", data}, ""); c != 1 || !strings.Contains(e, "acme") {
		t.Fatal(e)
	}
	if c, _, _ := runCmd([]string{"fingerprint", "--config", filepath.Join(dir, "missing.json")}, ""); c != 1 {
		t.Fatal("missing config")
	}
	if c, _, _ := runCmd([]string{"fingerprint", "--x"}, ""); c != 2 {
		t.Fatal("flag")
	}
	if _, out, _ := runCmd([]string{"help"}, ""); !strings.Contains(out, "fingerprint") {
		t.Fatal(out)
	}
}
