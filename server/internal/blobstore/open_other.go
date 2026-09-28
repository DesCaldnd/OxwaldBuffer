//go:build !windows

package blobstore

import "os"

// openBlob opens a committed blob for reading (see open_windows.go).
func openBlob(name string) (*os.File, error) { return os.Open(name) }
