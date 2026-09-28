package bootstrap

import (
	"bytes"
	"crypto/ecdsa"
	"crypto/x509"
	"os"
	"path/filepath"
	"runtime"
	"testing"
	"time"
)

func TestLoadCreatesOnceAndReuses(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "data")
	m1, err := Load(dir)
	if err != nil {
		t.Fatal(err)
	}
	if len(m1.JWTKey) != 64 || len(m1.ServerSecret) != 32 {
		t.Fatalf("material sizes %d %d", len(m1.JWTKey), len(m1.ServerSecret))
	}
	if !m1.Created {
		t.Fatal("first load must report creation")
	}
	m2, err := Load(dir)
	if err != nil {
		t.Fatal(err)
	}
	if m2.Created || !bytes.Equal(m1.JWTKey, m2.JWTKey) || !bytes.Equal(m1.ServerSecret, m2.ServerSecret) {
		t.Fatal("material not reused")
	}
	if runtime.GOOS != "windows" {
		fi, _ := os.Stat(dir)
		if fi.Mode().Perm() != 0o700 {
			t.Fatalf("dir mode %v", fi.Mode())
		}
		for _, f := range []string{jwtKeyFile, serverSecretFile} {
			fi, err := os.Stat(filepath.Join(dir, f))
			if err != nil || fi.Mode().Perm() != 0o600 {
				t.Fatalf("%s: %v %v", f, fi.Mode(), err)
			}
		}
	}
}

func TestLoadCorrupt(t *testing.T) {
	dir := t.TempDir()
	os.WriteFile(filepath.Join(dir, jwtKeyFile), []byte("garbage"), 0o600)
	if _, err := Load(dir); err == nil {
		t.Fatal("corrupt JWT key must fail")
	}
	dir = t.TempDir()
	os.WriteFile(filepath.Join(dir, serverSecretFile), []byte("short"), 0o600)
	if _, err := Load(dir); err == nil {
		t.Fatal("corrupt secret must fail")
	}
	dir = t.TempDir()
	os.WriteFile(filepath.Join(dir, jwtKeyFile), pemBlock("PRIVATE KEY", []byte{1, 2, 3}), 0o600)
	if _, err := Load(dir); err == nil {
		t.Fatal("bad PKCS8 must fail")
	}
}

func TestLoadUnwritable(t *testing.T) {
	f := filepath.Join(t.TempDir(), "file")
	os.WriteFile(f, nil, 0o600)
	if _, err := Load(filepath.Join(f, "sub")); err == nil {
		t.Fatal("data dir under a file must fail")
	}
}

func TestSelfSignedCert(t *testing.T) {
	dir := t.TempDir()
	c1, err := SelfSignedCert(dir, []string{"clip.home.lan", "192.168.1.5", "[::1]"})
	if err != nil {
		t.Fatal(err)
	}
	leaf, err := x509.ParseCertificate(c1.Certificate[0])
	if err != nil {
		t.Fatal(err)
	}
	if _, ok := leaf.PublicKey.(*ecdsa.PublicKey); !ok {
		t.Fatalf("key type %T", leaf.PublicKey)
	}
	if err := leaf.VerifyHostname("clip.home.lan"); err != nil {
		t.Fatal(err)
	}
	if err := leaf.VerifyHostname("192.168.1.5"); err != nil {
		t.Fatal(err)
	}
	if err := leaf.VerifyHostname("localhost"); err != nil {
		t.Fatal(err)
	}
	// a server leaf, not a CA
	if leaf.IsCA || leaf.BasicConstraintsValid || leaf.KeyUsage != x509.KeyUsageDigitalSignature ||
		len(leaf.ExtKeyUsage) != 1 || leaf.ExtKeyUsage[0] != x509.ExtKeyUsageServerAuth {
		t.Fatalf("usage: ca %v bc %v ku %v eku %v", leaf.IsCA, leaf.BasicConstraintsValid, leaf.KeyUsage, leaf.ExtKeyUsage)
	}
	roots := x509.NewCertPool()
	roots.AddCert(leaf)
	if _, err := leaf.Verify(x509.VerifyOptions{Roots: roots, DNSName: "clip.home.lan"}); err != nil {
		t.Fatalf("trusting the cert itself: %v", err)
	}
	if leaf.NotAfter.Before(time.Now().AddDate(9, 0, 0)) {
		t.Fatalf("validity too short: %v", leaf.NotAfter)
	}
	c2, err := SelfSignedCert(dir, []string{"other.host"})
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(c1.Certificate[0], c2.Certificate[0]) {
		t.Fatal("certificate must be created once and reused")
	}
	if runtime.GOOS != "windows" {
		for _, f := range []string{certFile, keyFile} {
			fi, _ := os.Stat(filepath.Join(dir, f))
			if fi.Mode().Perm() != 0o600 {
				t.Fatalf("%s mode %v", f, fi.Mode())
			}
		}
	}
	os.WriteFile(filepath.Join(dir, keyFile), []byte("bad"), 0o600)
	if _, err := SelfSignedCert(dir, nil); err == nil {
		t.Fatal("corrupt key must fail")
	}
	os.Remove(filepath.Join(dir, keyFile))
	if _, err := SelfSignedCert(dir, nil); err == nil {
		t.Fatal("cert without key must fail")
	}
}

func TestLoadWrongKeyType(t *testing.T) {
	dir := t.TempDir()
	_, keyPEM, err := generateCert(nil)
	if err != nil {
		t.Fatal(err)
	}
	os.WriteFile(filepath.Join(dir, jwtKeyFile), keyPEM, 0o600)
	if _, err := Load(dir); err == nil {
		t.Fatal("ECDSA key must be rejected as JWT key")
	}
	if err := os.Chmod(dir, 0o500); err == nil && runtime.GOOS != "windows" && os.Geteuid() != 0 {
		defer os.Chmod(dir, 0o700)
		os.Remove(filepath.Join(dir, jwtKeyFile))
		if _, err := Load(dir); err == nil {
			t.Fatal("unwritable dir must fail")
		}
		if _, err := SelfSignedCert(dir, nil); err == nil {
			t.Fatal("unwritable dir must fail for cert")
		}
	}
}
