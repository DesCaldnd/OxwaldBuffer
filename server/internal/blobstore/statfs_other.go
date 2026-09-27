//go:build !unix

package blobstore

import "os"

// StatfsFree is not implemented on this platform: it only checks that dir
// exists and reports unlimited space (ENOSPC is still handled).
func StatfsFree(dir string) (uint64, error) {
	if _, err := os.Stat(dir); err != nil {
		return 0, err
	}
	return ^uint64(0), nil
}
