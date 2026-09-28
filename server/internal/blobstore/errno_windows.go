//go:build windows

package blobstore

import "syscall"

// errConnRefused is WSAECONNREFUSED: on Windows a refused dial does not
// match syscall.ECONNREFUSED (an errno Go invents for that platform).
const errConnRefused = syscall.Errno(10061)
