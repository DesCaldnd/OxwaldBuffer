//go:build unix

package config

import (
	"errors"
	"io/fs"
	"os"
	"syscall"
)

// chown is replaceable in tests.
var chown = os.Chown

// copyOwner gives path the uid/gid of fi. Lacking permission (EPERM) is not
// an error: without CAP_CHOWN the new file simply belongs to us.
func copyOwner(path string, fi fs.FileInfo) error {
	st, ok := fi.Sys().(*syscall.Stat_t)
	if !ok {
		return nil
	}
	if err := chown(path, int(st.Uid), int(st.Gid)); err != nil && !errors.Is(err, syscall.EPERM) {
		return err
	}
	return nil
}

func syncDir(dir string) {
	if d, err := os.Open(dir); err == nil {
		_ = d.Sync()
		_ = d.Close()
	}
}
