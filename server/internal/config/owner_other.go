//go:build !unix

package config

import "io/fs"

func copyOwner(string, fs.FileInfo) error { return nil }

func syncDir(string) {}
