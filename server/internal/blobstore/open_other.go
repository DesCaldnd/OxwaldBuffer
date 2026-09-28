//go:build !windows

package blobstore

import "os"

// openFile is os.OpenFile (see open_windows.go).
func openFile(name string, flag int, perm os.FileMode) (*os.File, error) {
	return os.OpenFile(name, flag, perm)
}
