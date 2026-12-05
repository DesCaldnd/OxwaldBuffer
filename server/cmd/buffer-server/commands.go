package main

import (
	"context"
	"crypto/tls"
	"encoding/hex"
	"flag"
	"fmt"
	"io"
	"net"
	"time"

	"google.golang.org/grpc"
	"google.golang.org/grpc/credentials"
	healthpb "google.golang.org/grpc/health/grpc_health_v1"

	"buffer/server/internal/config"
	"buffer/server/internal/grpcserver"
	"buffer/server/pkg/e2e"
)

func newFlags(name string, stderr io.Writer) *flag.FlagSet {
	fs := flag.NewFlagSet(name, flag.ContinueOnError)
	fs.SetOutput(stderr)
	return fs
}

func cmdServe(ctx context.Context, args []string, stderr io.Writer) int {
	fs := newFlags("serve", stderr)
	cfg := fs.String("config", defaultConfig, "path to config.json")
	data := fs.String("data-dir", defaultDataDir, "directory for keys, certificate and database")
	if fs.Parse(args) != nil {
		return 2
	}
	app, err := grpcserver.New(grpcserver.Options{ConfigPath: *cfg, DataDir: *data, Version: version, Revision: revision, LogOutput: stderr})
	if err != nil {
		fmt.Fprintln(stderr, "error:", err)
		return 1
	}
	if err := app.Run(ctx); err != nil {
		fmt.Fprintln(stderr, "error:", err)
		return 1
	}
	return 0
}

func cmdCheckConfig(args []string, stdout, stderr io.Writer) int {
	fs := newFlags("check-config", stderr)
	path := fs.String("config", defaultConfig, "path to config.json")
	if fs.Parse(args) != nil {
		return 2
	}
	c, err := config.Load(*path)
	if err != nil {
		fmt.Fprintln(stderr, err)
		return 1
	}
	for _, w := range c.Warnings {
		fmt.Fprintln(stderr, "warning:", w)
	}
	fmt.Fprintf(stdout, "OK: %s is valid, %d namespace(s)\n", *path, len(c.Namespaces))
	for _, ns := range c.Namespaces {
		if ns.PasswordHash == "" {
			fmt.Fprintf(stdout, "  namespace %q: plaintext password will be hashed on server start\n", ns.Name)
		}
	}
	return 0
}

// cmdFingerprint prints the pinned certificate fingerprint (lowercase hex,
// then grouped as in the startup banner). It reads files only.
func cmdFingerprint(args []string, stdout, stderr io.Writer) int {
	fs := newFlags("fingerprint", stderr)
	cfg := fs.String("config", defaultConfig, "path to config.json")
	data := fs.String("data-dir", defaultDataDir, "directory with the self-signed certificate")
	if fs.Parse(args) != nil {
		return 2
	}
	c, err := config.Load(*cfg)
	if err != nil {
		fmt.Fprintln(stderr, err)
		return 1
	}
	sum, err := grpcserver.ServedCertSHA256(c, *data)
	if err != nil {
		fmt.Fprintln(stderr, "error:", err)
		return 1
	}
	fmt.Fprintf(stdout, "SHA-256: %s\n         %s\n", hex.EncodeToString(sum), e2e.FormatCertFingerprint(sum))
	return 0
}

// healthTarget derives the local address from the config's listen port and,
// in ACME mode, the SNI name (autocert rejects unknown names).
func healthTarget(configPath string) (addr, serverName string) {
	port := "7443"
	if c, err := config.Load(configPath); err == nil {
		if _, p, err := net.SplitHostPort(c.Listen); err == nil && p != "" {
			port = p
		}
		if c.TLS.Mode == config.TLSACME {
			serverName = c.TLS.Domain
		}
	}
	return net.JoinHostPort("127.0.0.1", port), serverName
}

func cmdHealthcheck(ctx context.Context, args []string, stdout, stderr io.Writer) int {
	fs := newFlags("healthcheck", stderr)
	addr := fs.String("addr", "", "server address (default localhost:<listen port from --config>)")
	path := fs.String("config", defaultConfig, "path to config.json (for the listen port)")
	timeout := fs.Duration("timeout", 3*time.Second, "timeout")
	if fs.Parse(args) != nil {
		return 2
	}
	target, sni := healthTarget(*path)
	if *addr == "" {
		*addr = target
	}
	// Local check only: the certificate is not verified.
	creds := credentials.NewTLS(&tls.Config{InsecureSkipVerify: true, MinVersion: tls.VersionTLS13, ServerName: sni}) //nolint:gosec
	conn, err := grpc.NewClient(*addr, grpc.WithTransportCredentials(creds))
	if err != nil {
		fmt.Fprintln(stderr, "unhealthy:", err)
		return 1
	}
	defer func() { _ = conn.Close() }()
	ctx, cancel := context.WithTimeout(ctx, *timeout)
	defer cancel()
	resp, err := healthpb.NewHealthClient(conn).Check(ctx, &healthpb.HealthCheckRequest{})
	if err != nil {
		fmt.Fprintln(stderr, "unhealthy:", err)
		return 1
	}
	if resp.Status != healthpb.HealthCheckResponse_SERVING {
		fmt.Fprintln(stderr, "unhealthy:", resp.Status)
		return 1
	}
	fmt.Fprintln(stdout, "SERVING")
	return 0
}
