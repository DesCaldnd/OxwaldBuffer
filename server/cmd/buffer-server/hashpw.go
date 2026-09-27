package main

import (
	"bufio"
	"crypto/rand"
	"errors"
	"fmt"
	"io"
	"os"
	"strings"

	"golang.org/x/term"

	"buffer/server/internal/passhash"
	"buffer/server/pkg/e2e"
)

// readSecret reads a password without echo from the terminal; replaceable
// in tests.
var readSecret = func(prompt string, stderr io.Writer) (string, error) {
	fd := int(os.Stdin.Fd())
	if !term.IsTerminal(fd) {
		return "", errors.New("stdin is not a terminal; use --stdin to read the password from a pipe")
	}
	fmt.Fprint(stderr, prompt)
	b, err := term.ReadPassword(fd)
	fmt.Fprintln(stderr)
	return string(b), err
}

func cmdHashPassword(args []string, stdin io.Reader, stdout, stderr io.Writer) int {
	fs := newFlags("hash-password", stderr)
	generate := fs.Bool("generate", false, "generate a strong passphrase (6 words, ≈77.5 bits) and print it once with its hash")
	fromStdin := fs.Bool("stdin", false, "read the password from the first line of stdin (scripts; no confirmation)")
	mem := fs.Uint("memory-kib", uint(e2e.DefaultArgon2.MemoryKiB), "Argon2id memory in KiB")
	iter := fs.Uint("iterations", uint(e2e.DefaultArgon2.Iterations), "Argon2id iterations")
	if fs.Parse(args) != nil {
		return 2
	}
	params := e2e.Argon2Params{MemoryKiB: uint32(*mem), Iterations: uint32(*iter), Parallelism: 1}
	if err := params.Validate(); err != nil {
		fmt.Fprintln(stderr, "error:", err)
		return 2
	}
	var pw string
	switch {
	case *generate:
		p, bits, err := passhash.GeneratePassphrase(rand.Reader, passhash.DefaultPassphraseWords)
		if err != nil {
			fmt.Fprintln(stderr, "error:", err)
			return 1
		}
		pw = p
		fmt.Fprintf(stdout, "passphrase (shown once, %.1f bits): %s\n", bits, p)
	case *fromStdin:
		line, err := bufio.NewReader(stdin).ReadString('\n')
		if err != nil && !errors.Is(err, io.EOF) {
			fmt.Fprintln(stderr, "error:", err)
			return 1
		}
		pw = strings.TrimRight(line, "\r\n")
	default:
		p1, err := readSecret("Password: ", stderr)
		if err != nil {
			fmt.Fprintln(stderr, "error:", err)
			return 1
		}
		p2, err := readSecret("Repeat password: ", stderr)
		if err != nil {
			fmt.Fprintln(stderr, "error:", err)
			return 1
		}
		if p1 != p2 {
			fmt.Fprintln(stderr, "error: passwords do not match")
			return 1
		}
		pw = p1
	}
	if pw == "" {
		fmt.Fprintln(stderr, "error: empty password")
		return 1
	}
	if r := passhash.Strength(pw); r.Weak && !*generate {
		fmt.Fprintf(stderr, "warning: weak password (%s). A leaked config can be brute-forced offline; consider --generate.\n",
			strings.Join(r.Reasons, ", "))
	}
	if params.MemoryKiB < 19456 {
		fmt.Fprintln(stderr, "warning: Argon2 memory below 19456 KiB is not recommended")
	}
	h, err := passhash.Hash(rand.Reader, pw, params)
	if err != nil {
		fmt.Fprintln(stderr, "error:", err)
		return 1
	}
	if *generate {
		fmt.Fprint(stdout, "password_hash: ")
	}
	fmt.Fprintln(stdout, h)
	return 0
}
