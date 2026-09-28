package config

import (
	"path/filepath"
	"regexp"
	"runtime"
)

// Test configs use POSIX absolute paths ("/run/secrets/x"). filepath.IsAbs
// needs a volume on Windows, so there winAbs gives every *_file / *_dir
// value starting with "/" a "C:" prefix (still JSON-safe); elsewhere it is a
// no-op. osAbs is the parsed (cleaned) form of such a path.
var posixPathField = regexp.MustCompile(`(_file|_dir)"(\s*):(\s*)"/`)

func winAbs(src string) string {
	if runtime.GOOS != "windows" {
		return src
	}
	return posixPathField.ReplaceAllString(src, `$1"$2:$3"C:/`)
}

func osAbs(p string) string {
	if runtime.GOOS == "windows" {
		p = "C:" + p
	}
	return filepath.Clean(p)
}
