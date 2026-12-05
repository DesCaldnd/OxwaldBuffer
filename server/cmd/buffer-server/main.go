// Command buffer-server is the Buffer clipboard sync server (README §6.3):
//
//	buffer-server serve --config /config/config.json --data-dir /data
//	buffer-server hash-password [--generate] [--stdin]
//	buffer-server check-config --config …
//	buffer-server healthcheck [--addr host:port]
//	buffer-server fingerprint [--config …] [--data-dir …]
//	buffer-server version
package main

import (
	"context"
	"fmt"
	"io"
	"os"
	"os/signal"
	"syscall"
)

// version is set at build time: -ldflags "-X main.version=1.0.0".
var version = "dev"
var revision = ""

const (
	defaultConfig  = "/config/config.json"
	defaultDataDir = "/data"
)

func main() {
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	code := run(ctx, os.Args[1:], os.Stdin, os.Stdout, os.Stderr)
	stop()
	os.Exit(code)
}

const usage = `Usage: buffer-server <command> [flags]

Commands:
  serve          run the server (--config, --data-dir)
  hash-password  print a password_hash for config.json (--generate, --stdin)
  check-config   validate config.json without starting (--config)
  healthcheck    check the local server via gRPC health (--addr)
  fingerprint    print the SHA-256 of the served TLS certificate, to compare
                 with the one a client shows on first connect (--config, --data-dir)
  version        print the version
`

func run(ctx context.Context, args []string, stdin io.Reader, stdout, stderr io.Writer) int {
	if len(args) == 0 {
		fmt.Fprint(stderr, usage)
		return 2
	}
	cmd, rest := args[0], args[1:]
	switch cmd {
	case "serve":
		return cmdServe(ctx, rest, stderr)
	case "hash-password":
		return cmdHashPassword(rest, stdin, stdout, stderr)
	case "check-config":
		return cmdCheckConfig(rest, stdout, stderr)
	case "healthcheck":
		return cmdHealthcheck(ctx, rest, stdout, stderr)
	case "fingerprint":
		return cmdFingerprint(rest, stdout, stderr)
	case "version", "--version", "-v":
		fmt.Fprintln(stdout, "buffer-server", version)
		return 0
	case "help", "--help", "-h":
		fmt.Fprint(stdout, usage)
		return 0
	default:
		fmt.Fprintf(stderr, "unknown command %q\n\n%s", cmd, usage)
		return 2
	}
}
