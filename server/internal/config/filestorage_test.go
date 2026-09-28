package config

import (
	"strings"
	"testing"
)

func TestFileStorageDefaults(t *testing.T) {
	c, err := Parse("c.json", []byte(`{"namespaces":[]}`))
	if err != nil {
		t.Fatal(err)
	}
	want := FileStorage{LargeFileThresholdMB: 200, MinFreeDiskMB: 2048}
	if c.FileStorage != want {
		t.Fatalf("defaults %+v", c.FileStorage)
	}
	if c.LargeFileThresholdBytes() != 200<<20 || c.MinFreeDiskBytes() != 2048<<20 {
		t.Fatal("byte helpers")
	}
}

func TestFileStorageParse(t *testing.T) {
	src := `{"file_storage": {"large_files_dir": "/bulk", "large_file_threshold_mb": 0, "min_free_disk_mb": 0}, "namespaces": []}`
	c, err := Parse("c.json", []byte(winAbs(src)))
	if err != nil {
		t.Fatal(err)
	}
	want := FileStorage{LargeFilesDir: osAbs("/bulk"), LargeFileThresholdMB: 0, MinFreeDiskMB: 0}
	if c.FileStorage != want {
		t.Fatalf("%+v", c.FileStorage)
	}
	// Big values do not overflow.
	c, err = Parse("c.json", []byte(`{"file_storage": {"large_file_threshold_mb": 1048576, "min_free_disk_mb": 1048576}, "namespaces": []}`))
	if err != nil {
		t.Fatal(err)
	}
	if c.LargeFileThresholdBytes() != 1<<40 || c.MinFreeDiskBytes() != 1<<40 {
		t.Fatal("big values")
	}
}

func TestFileStorageErrors(t *testing.T) {
	cases := []struct{ name, src, want string }{
		{"type", `{"file_storage": [], "namespaces": []}`, `c.json:1:18: file_storage: expected object, got array`},
		{"unknown", `{"file_storage": {"dir": "/x"}, "namespaces": []}`, `c.json:1:19: file_storage: unknown field "dir"`},
		{"relative", `{"file_storage": {"large_files_dir": "bulk"}, "namespaces": []}`, `c.json:1:38: file_storage.large_files_dir: must be an absolute path`},
		{"empty", `{"file_storage": {"large_files_dir": ""}, "namespaces": []}`, `file_storage.large_files_dir: must be an absolute path`},
		{"dir type", `{"file_storage": {"large_files_dir": 1}, "namespaces": []}`, `file_storage.large_files_dir: expected string, got number`},
		{"threshold", `{"file_storage": {"large_file_threshold_mb": -1}, "namespaces": []}`, `file_storage.large_file_threshold_mb: must be between 0 and 1048576`},
		{"min free", `{"file_storage": {"min_free_disk_mb": 1.5}, "namespaces": []}`, `file_storage.min_free_disk_mb: expected integer`},
	}
	for _, c := range cases {
		_, err := Parse("c.json", []byte(c.src))
		if err == nil || !strings.Contains(err.Error(), c.want) {
			t.Errorf("%s:\n got: %v\nwant: %s", c.name, err, c.want)
		}
	}
}
