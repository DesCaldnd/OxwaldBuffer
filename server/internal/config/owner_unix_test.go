//go:build unix

package config

import (
	"errors"
	"os"
	"path/filepath"
	"syscall"
	"testing"
)

func TestWriteFileAtomicCopiesOwner(t *testing.T) {
	dir := t.TempDir()
	p := filepath.Join(dir, "config.json")
	os.WriteFile(p, []byte("old"), 0o600)
	var gotUID, gotGID int
	chown = func(_ string, uid, gid int) error {
		gotUID, gotGID = uid, gid
		return syscall.EPERM // ignored
	}
	defer func() { chown = os.Chown }()
	if err := WriteFileAtomic(p, []byte("new")); err != nil {
		t.Fatal(err)
	}
	if gotUID != os.Getuid() || gotGID != os.Getgid() {
		t.Fatalf("chown(%d,%d)", gotUID, gotGID)
	}
	chown = func(string, int, int) error { return errors.New("disk on fire") }
	if err := WriteFileAtomic(p, []byte("newer")); err == nil {
		t.Fatal("non-EPERM chown error must fail")
	}
	if got, _ := os.ReadFile(p); string(got) != "new" {
		t.Fatalf("file replaced despite error: %q", got)
	}
	entries, _ := os.ReadDir(dir)
	if len(entries) != 1 {
		t.Fatalf("temp left: %v", entries)
	}
}
