//go:build !windows

package blobstore

import "syscall"

// errConnRefused is the errno of a refused dial (see errno_windows.go).
const errConnRefused = syscall.ECONNREFUSED
