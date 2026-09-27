// Command gen-testvectors writes testvectors/*.json from the reference
// implementation in pkg/e2e. Output is fully deterministic: every "random"
// input is derived from a fixed label and recorded in the JSON.
//
//	go run ./cmd/gen-testvectors -out ../testvectors
//
// main_test.go fails if the committed files differ from the generator output.
package main

import (
	"flag"
	"fmt"
	"os"
	"path/filepath"
	"sort"
)

func main() {
	out := flag.String("out", "../testvectors", "output directory")
	flag.Parse()
	files, err := Generate()
	if err != nil {
		fmt.Fprintln(os.Stderr, "gen-testvectors:", err)
		os.Exit(1)
	}
	if err := os.MkdirAll(*out, 0o755); err != nil {
		fmt.Fprintln(os.Stderr, "gen-testvectors:", err)
		os.Exit(1)
	}
	names := make([]string, 0, len(files))
	for n := range files {
		names = append(names, n)
	}
	sort.Strings(names)
	for _, n := range names {
		p := filepath.Join(*out, n)
		if err := os.WriteFile(p, files[n], 0o644); err != nil {
			fmt.Fprintln(os.Stderr, "gen-testvectors:", err)
			os.Exit(1)
		}
		fmt.Println("wrote", p)
	}
}
