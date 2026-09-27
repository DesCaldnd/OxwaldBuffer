package grpcserver

import (
	"crypto/sha256"
	"crypto/tls"
	"fmt"
	"net"
	"path/filepath"
	"strings"

	"golang.org/x/crypto/acme"
	"golang.org/x/crypto/acme/autocert"

	"buffer/server/internal/bootstrap"
	"buffer/server/internal/config"
)

// TLSSetup is the result of BuildTLS.
type TLSSetup struct {
	Config *tls.Config
	// CertSHA256 is the leaf fingerprint for pinning (nil in ACME mode).
	CertSHA256 []byte
}

// BuildTLS builds the TLS 1.3 server config for the configured mode.
//
//   - self-signed: certificate created once in dataDir (bootstrap);
//   - files: cert_file/key_file;
//   - acme: Let's Encrypt via tls-alpn-01 (autocert), cache in dataDir/acme.
//     The server must be reachable on port 443 for the challenge.
func BuildTLS(c *config.Config, dataDir string) (*TLSSetup, error) {
	base := &tls.Config{MinVersion: tls.VersionTLS13, NextProtos: []string{"h2"}}
	switch c.TLS.Mode {
	case config.TLSACME:
		m := &autocert.Manager{
			Prompt:     autocert.AcceptTOS,
			HostPolicy: autocert.HostWhitelist(c.TLS.Domain),
			Cache:      autocert.DirCache(filepath.Join(dataDir, "acme")),
			Email:      c.TLS.Email,
		}
		base.GetCertificate = m.GetCertificate
		base.NextProtos = append(base.NextProtos, acme.ALPNProto)
		return &TLSSetup{Config: base}, nil
	case config.TLSFiles:
		cert, err := tls.LoadX509KeyPair(c.TLS.CertFile, c.TLS.KeyFile)
		if err != nil {
			return nil, fmt.Errorf("tls files: %w", err)
		}
		base.Certificates = []tls.Certificate{cert}
		return &TLSSetup{Config: base, CertSHA256: leafSum(cert)}, nil
	default:
		var hosts []string
		if h, _, err := net.SplitHostPort(c.PublicAddress); err == nil {
			hosts = append(hosts, strings.Trim(h, "[]"))
		}
		cert, err := bootstrap.SelfSignedCert(dataDir, hosts)
		if err != nil {
			return nil, err
		}
		base.Certificates = []tls.Certificate{cert}
		return &TLSSetup{Config: base, CertSHA256: leafSum(cert)}, nil
	}
}

func leafSum(c tls.Certificate) []byte {
	s := sha256.Sum256(c.Certificate[0])
	return s[:]
}
