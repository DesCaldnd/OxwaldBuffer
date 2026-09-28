package config

import (
	"bytes"
	"crypto/rand"
	"errors"
	"io/fs"
	"log/slog"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"

	"buffer/server/pkg/e2e"
)

// fixedSalter returns a deterministic salt so expected output is stable.
func fixedSalter(ns, password string, p e2e.Argon2Params) ([]byte, error) {
	return bytes.Repeat([]byte{byte(len(ns))}, e2e.SaltSize), nil
}

func hashOf(t *testing.T, ns, pw string, p e2e.Argon2Params) string {
	t.Helper()
	salt, _ := fixedSalter(ns, pw, p)
	h, err := e2e.HashPassword(pw, salt, p)
	if err != nil {
		t.Fatal(err)
	}
	return h.String()
}

var small = e2e.Argon2Params{MemoryKiB: 64, Iterations: 1, Parallelism: 1}

func TestHashPasswordsPreservesLayout(t *testing.T) {
	src := `{
  "$schema": "./config.schema.json",
  "namespaces": [
    { "name": "work",   "password": "p1-violet-harbor-lantern", "argon2": { "memory_kib": 64, "iterations": 1, "parallelism": 1 } },
    {
      "argon2": {"memory_kib": 64, "iterations": 1},
      "name": "family",
      "password": "p2-violet-harbor-lantern"
    },
    {"name": "kept", "password_hash": "` + validHash + `"},
    {"password": "p3-violet-harbor-lantern", "name": "x", "argon2": {"memory_kib":64,"iterations":1}}
  ],
  "log": {"level": "debug"}
}
`
	c, err := Parse("c.json", []byte(src))
	if err != nil {
		t.Fatal(err)
	}
	out, hashed, err := c.HashPasswords(fixedSalter)
	if err != nil {
		t.Fatal(err)
	}
	if strings.Join(hashed, ",") != "work,family,x" {
		t.Fatalf("hashed %v", hashed)
	}
	want := `{
  "$schema": "./config.schema.json",
  "namespaces": [
    { "name": "work",   "password_hash": "` + hashOf(t, "work", "p1-violet-harbor-lantern", small) + `" },
    {
      "name": "family",
      "password_hash": "` + hashOf(t, "family", "p2-violet-harbor-lantern", small) + `"
    },
    {"name": "kept", "password_hash": "` + validHash + `"},
    {"password_hash": "` + hashOf(t, "x", "p3-violet-harbor-lantern", small) + `", "name": "x"}
  ],
  "log": {"level": "debug"}
}
`
	if string(out) != want {
		t.Fatalf("rewrite mismatch:\n%s\nwant:\n%s", out, want)
	}
	if c.NeedsHashing() {
		t.Fatal("still needs hashing")
	}
	for _, n := range c.Namespaces {
		if n.Password != "" || n.PasswordHash == "" || n.Pwv == "" {
			t.Fatalf("namespace not updated: %+v", n.Name)
		}
	}
	if !bytes.Equal(c.Raw(), out) {
		t.Fatal("raw not updated")
	}
	// Nothing left to do on the second call.
	out2, hashed2, err := c.HashPasswords(fixedSalter)
	if err != nil || hashed2 != nil || !bytes.Equal(out2, out) {
		t.Fatalf("second call: %v %v", hashed2, err)
	}
}

func TestHashPasswordsSalterError(t *testing.T) {
	c, err := Parse("c.json", []byte(`{"namespaces":[{"name":"a","password":"correct-horse-battery"}]}`))
	if err != nil {
		t.Fatal(err)
	}
	boom := errors.New("boom")
	if _, _, err := c.HashPasswords(func(string, string, e2e.Argon2Params) ([]byte, error) { return nil, boom }); !errors.Is(err, boom) {
		t.Fatalf("err %v", err)
	}
	if _, _, err := c.HashPasswords(func(string, string, e2e.Argon2Params) ([]byte, error) { return []byte{1}, nil }); err == nil {
		t.Fatal("short salt must fail")
	}
}

func TestSecretSalterDeterministic(t *testing.T) {
	s := SecretSalter([]byte("server-secret-32-bytes-long......"))
	a, _ := s("ns", "pw", small)
	b, _ := s("ns", "pw", small)
	c, _ := s("ns", "pw2", small)
	d, _ := s("ns2", "pw", small)
	e, _ := s("ns", "pw", e2e.Argon2Params{MemoryKiB: 65, Iterations: 1, Parallelism: 1})
	if len(a) != 16 || !bytes.Equal(a, b) || bytes.Equal(a, c) || bytes.Equal(a, d) || bytes.Equal(a, e) {
		t.Fatal("salter not deterministic / not input-bound")
	}
	r, _ := RandomSalter(rand.Reader)("ns", "pw", small)
	r2, _ := RandomSalter(rand.Reader)("ns", "pw", small)
	if len(r) != 16 || bytes.Equal(r, r2) {
		t.Fatal("random salter")
	}
	if _, err := RandomSalter(bytes.NewReader(nil))("ns", "pw", small); err == nil {
		t.Fatal("random salter error")
	}
}

func TestWriteFileAtomicKeepsMode(t *testing.T) {
	dir := t.TempDir()
	p := filepath.Join(dir, "config.json")
	if err := os.WriteFile(p, []byte("old"), 0o640); err != nil {
		t.Fatal(err)
	}
	if err := os.Chmod(p, 0o640); err != nil {
		t.Fatal(err)
	}
	if err := WriteFileAtomic(p, []byte("new")); err != nil {
		t.Fatal(err)
	}
	got, _ := os.ReadFile(p)
	fi, _ := os.Stat(p)
	if string(got) != "new" {
		t.Fatalf("content %q", got)
	}
	if runtime.GOOS != "windows" && fi.Mode().Perm() != 0o640 {
		t.Fatalf("mode %v", fi.Mode())
	}
	entries, _ := os.ReadDir(dir)
	if len(entries) != 1 {
		t.Fatalf("temp files left: %v", entries)
	}
	if err := WriteFileAtomic(filepath.Join(dir, "missing.json"), []byte("x")); err == nil {
		t.Fatal("missing target must fail")
	}
}

func TestWriteFileAtomicFollowsSymlink(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("symlinks")
	}
	dir := t.TempDir()
	real := filepath.Join(dir, "real.json")
	link := filepath.Join(dir, "config.json")
	os.WriteFile(real, []byte("old"), 0o600)
	if err := os.Symlink(real, link); err != nil {
		t.Skip(err)
	}
	if err := WriteFileAtomic(link, []byte("new")); err != nil {
		t.Fatal(err)
	}
	if fi, _ := os.Lstat(link); fi.Mode()&fs.ModeSymlink == 0 {
		t.Fatal("symlink replaced by a file")
	}
	if got, _ := os.ReadFile(real); string(got) != "new" {
		t.Fatalf("real %q", got)
	}
}

func TestLoadAndHashRewritesFile(t *testing.T) {
	dir := t.TempDir()
	p := filepath.Join(dir, "config.json")
	src := `{"namespaces": [{"name": "a", "password": "correct-horse-battery", "argon2": {"memory_kib": 64, "iterations": 1}}]}`
	os.WriteFile(p, []byte(src), 0o600)
	var logs bytes.Buffer
	log := slog.New(slog.NewTextHandler(&logs, nil))
	c, err := LoadAndHash(p, fixedSalter, log)
	if err != nil {
		t.Fatal(err)
	}
	if c.NeedsHashing() || c.Namespaces[0].PasswordHash != hashOf(t, "a", "correct-horse-battery", small) {
		t.Fatalf("%+v", c.Namespaces)
	}
	onDisk, _ := os.ReadFile(p)
	if strings.Contains(string(onDisk), "correct-horse") || !strings.Contains(string(onDisk), c.Namespaces[0].PasswordHash) {
		t.Fatalf("file %s", onDisk)
	}
	if strings.Contains(logs.String(), "correct-horse") || !strings.Contains(logs.String(), "namespace=a") {
		t.Fatalf("logs %s", logs.String())
	}
	if !bytes.Equal(c.Raw(), onDisk) {
		t.Fatal("raw differs from disk")
	}
}

func TestLoadAndHashReadOnlyFallback(t *testing.T) {
	if runtime.GOOS == "windows" || os.Geteuid() == 0 {
		t.Skip("needs non-root unix permissions")
	}
	dir := t.TempDir()
	p := filepath.Join(dir, "config.json")
	src := `{"namespaces": [{"name": "a", "password": "correct-horse-battery", "argon2": {"memory_kib": 64, "iterations": 1}}]}`
	os.WriteFile(p, []byte(src), 0o400)
	os.Chmod(dir, 0o500)
	defer os.Chmod(dir, 0o700)
	var logs bytes.Buffer
	c, err := LoadAndHash(p, fixedSalter, slog.New(slog.NewTextHandler(&logs, nil)))
	if err != nil {
		t.Fatal(err)
	}
	if c.Namespaces[0].PasswordHash == "" {
		t.Fatal("hash must be applied in memory")
	}
	onDisk, _ := os.ReadFile(p)
	if string(onDisk) != src {
		t.Fatal("file must be unchanged")
	}
	l := logs.String()
	// neither the password nor its hash is logged
	if !strings.Contains(l, "level=WARN") || !strings.Contains(l, "hash-password") || strings.Contains(l, c.Namespaces[0].PasswordHash) ||
		strings.Contains(l, "$buffer$") || strings.Contains(l, "correct-horse") {
		t.Fatalf("logs %s", l)
	}
}

func TestLoadAndHashConcurrentEdit(t *testing.T) {
	dir := t.TempDir()
	p := filepath.Join(dir, "config.json")
	src := `{"namespaces": [{"name": "a", "password": "correct-horse-battery", "argon2": {"memory_kib": 64, "iterations": 1}}]}`
	os.WriteFile(p, []byte(src), 0o600)
	edited := strings.Replace(src, `"a"`, `"b"`, 1)
	salter := func(ns, pw string, prm e2e.Argon2Params) ([]byte, error) {
		os.WriteFile(p, []byte(edited), 0o600) // the operator saves while we hash
		return fixedSalter(ns, pw, prm)
	}
	var logs bytes.Buffer
	if _, err := LoadAndHash(p, salter, slog.New(slog.NewTextHandler(&logs, nil))); err != nil {
		t.Fatal(err)
	}
	if got, _ := os.ReadFile(p); string(got) != edited {
		t.Fatalf("operator edit overwritten: %s", got)
	}
}

func TestLoadAndHashErrors(t *testing.T) {
	if _, err := LoadAndHash(filepath.Join(t.TempDir(), "x.json"), fixedSalter, slog.Default()); err == nil {
		t.Fatal("missing")
	}
	dir := t.TempDir()
	p := filepath.Join(dir, "config.json")
	os.WriteFile(p, []byte(`{"namespaces":[{"name":"a","password":"correct-horse-battery"}]}`), 0o600)
	if _, err := LoadAndHash(p, func(string, string, e2e.Argon2Params) ([]byte, error) { return nil, errors.New("x") }, slog.Default()); err == nil {
		t.Fatal("salter error")
	}
}
