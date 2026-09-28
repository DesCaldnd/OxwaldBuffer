package grpcserver

import (
	"crypto/sha256"
	"os"
	"path/filepath"
	"strconv"
	"testing"

	"buffer/server/internal/bootstrap"
	"buffer/server/internal/config"
)

func cfgWith(t *testing.T, src string) *config.Config {
	t.Helper()
	c, err := config.Parse("t.json", []byte(src))
	if err != nil {
		t.Fatal(err)
	}
	return c
}

func TestBuildTLSSelfSigned(t *testing.T) {
	dir := t.TempDir()
	s, err := BuildTLS(cfgWith(t, `{"public_address":"clip.lan:7443","namespaces":[]}`), dir)
	if err != nil {
		t.Fatal(err)
	}
	sum := sha256.Sum256(s.Config.Certificates[0].Certificate[0])
	if string(sum[:]) != string(s.CertSHA256) || s.Config.MinVersion != 0x0304 {
		t.Fatal("fingerprint / version")
	}
	s2, _ := BuildTLS(cfgWith(t, `{"namespaces":[]}`), dir)
	if string(s2.CertSHA256) != string(s.CertSHA256) {
		t.Fatal("certificate must be stable across restarts")
	}
}

func TestBuildTLSFiles(t *testing.T) {
	dir := t.TempDir()
	if _, err := bootstrap.SelfSignedCert(dir, nil); err != nil {
		t.Fatal(err)
	}
	cert, key := filepath.Join(dir, "tls_cert.pem"), filepath.Join(dir, "tls_key.pem")
	src := `{"tls":{"mode":"files","cert_file":` + strconv.Quote(cert) + `,"key_file":` + strconv.Quote(key) + `},"namespaces":[]}`
	s, err := BuildTLS(cfgWith(t, src), t.TempDir())
	if err != nil || s.CertSHA256 == nil {
		t.Fatal(err)
	}
	os.Remove(key)
	if _, err := BuildTLS(cfgWith(t, src), t.TempDir()); err == nil {
		t.Fatal("missing key must fail")
	}
}

func TestBuildTLSACME(t *testing.T) {
	s, err := BuildTLS(cfgWith(t, `{"tls":{"mode":"acme","domain":"x.example","email":"a@b.c"},"namespaces":[]}`), t.TempDir())
	if err != nil || s.CertSHA256 != nil || s.Config.GetCertificate == nil || len(s.Config.NextProtos) != 2 {
		t.Fatalf("%+v %v", s, err)
	}
}
