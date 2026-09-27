//go:build !unix

package integration

import (
	"os"
	"testing"
)

func assertSameOwner(*testing.T, os.FileInfo, string) {}
