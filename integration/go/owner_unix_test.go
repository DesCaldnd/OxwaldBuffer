//go:build unix

package integration

import (
	"os"
	"syscall"
	"testing"
)

// assertSameOwner checks path still has the owner recorded in orig.
func assertSameOwner(t *testing.T, orig os.FileInfo, path string) {
	t.Helper()
	fi, err := os.Stat(path)
	if err != nil {
		t.Fatal(err)
	}
	a, b := orig.Sys().(*syscall.Stat_t), fi.Sys().(*syscall.Stat_t)
	if a.Uid != b.Uid || a.Gid != b.Gid {
		t.Fatalf("owner changed from %d:%d to %d:%d", a.Uid, a.Gid, b.Uid, b.Gid)
	}
}
