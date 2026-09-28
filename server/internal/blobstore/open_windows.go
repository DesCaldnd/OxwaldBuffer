//go:build windows

package blobstore

import (
	"os"
	"syscall"
)

// openBlob opens a committed blob for reading. os.Open on Windows does not
// share delete access, so deleting a blob (or its namespace) while it is
// being downloaded would fail with a sharing violation. FILE_SHARE_DELETE
// gives the behaviour the store relies on: the delete succeeds and the open
// reader keeps its data.
func openBlob(name string) (*os.File, error) {
	p, err := syscall.UTF16PtrFromString(name)
	if err != nil {
		return nil, &os.PathError{Op: "open", Path: name, Err: err}
	}
	h, err := syscall.CreateFile(p, syscall.GENERIC_READ,
		syscall.FILE_SHARE_READ|syscall.FILE_SHARE_WRITE|syscall.FILE_SHARE_DELETE,
		nil, syscall.OPEN_EXISTING, syscall.FILE_ATTRIBUTE_NORMAL, 0)
	if err != nil {
		return nil, &os.PathError{Op: "open", Path: name, Err: err}
	}
	return os.NewFile(uintptr(h), name), nil
}
