//go:build unix

package blobstore

import (
	"fmt"
	"syscall"
)

// StatfsFree reports the bytes available to unprivileged users on the
// filesystem containing dir (statfs f_bavail·f_bsize).
func StatfsFree(dir string) (uint64, error) {
	var st syscall.Statfs_t
	if err := syscall.Statfs(dir, &st); err != nil {
		return 0, fmt.Errorf("statfs %s: %w", dir, err)
	}
	return uint64(st.Bavail) * uint64(st.Bsize), nil
}
