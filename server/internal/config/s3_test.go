package config

import (
	"fmt"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
)

func parseS3(t *testing.T, s3 string) (*Config, error) {
	t.Helper()
	return Parse("c.json", []byte(`{"file_storage": {"s3": `+s3+`}, "namespaces": []}`))
}

func TestS3Defaults(t *testing.T) {
	c, err := Parse("c.json", []byte(`{"namespaces": []}`))
	if err != nil {
		t.Fatal(err)
	}
	if c.FileStorage.S3.Enabled() || c.FileStorage.S3.String() != "s3 disabled" {
		t.Fatal("s3 enabled by default")
	}
	if _, err := c.S3StagingDir("/data/files"); err == nil {
		t.Fatal("staging dir without s3")
	}
	c, err = parseS3(t, `{"endpoint": "http://minio:9000", "bucket": "buffer"}`)
	if err != nil {
		t.Fatal(err)
	}
	want := S3Storage{Endpoint: "http://minio:9000", Bucket: "buffer", Region: "us-east-1", UseSSL: false, PathStyle: true, AppliesTo: S3AppliesToAll}
	if c.FileStorage.S3 != want {
		t.Fatalf("%#v", c.FileStorage.S3)
	}
	if d, _ := c.S3StagingDir("/data/files"); d != filepath.Join("/data/files", ".s3") {
		t.Fatal(d)
	}
	// no scheme: TLS unless use_ssl is false
	c, _ = parseS3(t, `{"endpoint": "s3.example.com", "bucket": "b.u-ck"}`)
	if !c.FileStorage.S3.UseSSL {
		t.Fatal("default use_ssl")
	}
}

func TestS3Parse(t *testing.T) {
	stage := filepath.Join(t.TempDir(), "stage")
	c, err := parseS3(t, `{"endpoint": "minio:9000", "bucket": "buffer", "region": "eu-west-1", "use_ssl": false,
		"path_style": false, "prefix": "prod", "applies_to": "large", "staging_dir": `+strconv.Quote(stage+string(filepath.Separator))+`,
		"access_key": "AK", "secret_key": "SUPERSECRET"}`)
	if err != nil {
		t.Fatal(err)
	}
	s := c.FileStorage.S3
	want := S3Storage{Endpoint: "minio:9000", Bucket: "buffer", Region: "eu-west-1", PathStyle: false, Prefix: "prod/",
		AppliesTo: S3AppliesToLarge, StagingDir: stage, AccessKey: "AK", SecretKey: "SUPERSECRET"}
	if s != want {
		t.Fatalf("%+v", s)
	}
	for _, out := range []string{s.String(), fmt.Sprintf("%v %+v %#v", s, s, s), fmt.Sprintf("%+v", c.FileStorage)} {
		if strings.Contains(out, "SUPERSECRET") {
			t.Fatalf("secret printed: %s", out)
		}
	}
	if !strings.Contains(s.String(), "bucket=buffer") {
		t.Fatal(s.String())
	}
	if d, _ := c.S3StagingDir("/data/files"); d != stage {
		t.Fatal(d)
	}
	c, _ = parseS3(t, `{"endpoint": "https://s3.example.com", "bucket": "buffer", "use_ssl": true, "prefix": "a/b/"}`)
	if !c.FileStorage.S3.UseSSL || c.FileStorage.S3.Prefix != "a/b/" {
		t.Fatalf("%+v", c.FileStorage.S3)
	}
}

func TestS3ParseErrors(t *testing.T) {
	cases := []struct{ src, want string }{
		{`[]`, "file_storage.s3: expected object"},
		{`{"bucket": "buffer"}`, `file_storage.s3: missing required field "endpoint"`},
		{`{"endpoint": "minio:9000"}`, `file_storage.s3: missing required field "bucket"`},
		{`{"endpoint": "", "bucket": "b"}`, "file_storage.s3.endpoint: must not be empty"},
		{`{"endpoint": "ftp://minio", "bucket": "buffer"}`, "scheme must be http:// or https://"},
		{`{"endpoint": "minio:9000", "bucket": "Buffer"}`, "file_storage.s3.bucket: 3-63 characters"},
		{`{"endpoint": "minio:9000", "bucket": "ab"}`, "file_storage.s3.bucket: 3-63 characters"},
		{`{"endpoint": "minio:9000", "bucket": "buffer", "use_ssl": "yes"}`, "file_storage.s3.use_ssl: expected bool"},
		{`{"endpoint": "minio:9000", "bucket": "buffer", "path_style": 1}`, "file_storage.s3.path_style: expected bool"},
		{`{"endpoint": "http://minio:9000", "bucket": "buffer", "use_ssl": true}`, "use_ssl contradicts the http:// endpoint"},
		{`{"endpoint": "minio:9000", "bucket": "buffer", "applies_to": "small"}`, "file_storage.s3.applies_to: must be one of all, large"},
		{`{"endpoint": "minio:9000", "bucket": "buffer", "prefix": "/x"}`, "file_storage.s3.prefix: must not start"},
		{`{"endpoint": "minio:9000", "bucket": "buffer", "prefix": 3}`, "file_storage.s3.prefix: expected string"},
		{`{"endpoint": "minio:9000", "bucket": "buffer", "staging_dir": "rel"}`, "file_storage.s3.staging_dir: must be an absolute path"},
		{`{"endpoint": "minio:9000", "bucket": "buffer", "access_key_file": 1}`, "file_storage.s3.access_key_file: expected string"},
		{`{"endpoint": "minio:9000", "bucket": "buffer", "access_key": "a", "access_key_file": "/a"}`, `set either "access_key" or "access_key_file"`},
		{`{"endpoint": "minio:9000", "bucket": "buffer", "secret_key": "a", "secret_key_file": "/a"}`, `set either "secret_key" or "secret_key_file"`},
		{`{"endpoint": "minio:9000", "bucket": "buffer", "key": "a"}`, `file_storage.s3: unknown field "key"`},
	}
	for _, c := range cases {
		_, err := parseS3(t, winAbs(c.src))
		if err == nil || !strings.Contains(err.Error(), c.want) {
			t.Errorf("%s:\n got: %v\nwant: %s", c.src, err, c.want)
		}
	}
}

func TestS3Credentials(t *testing.T) {
	dir := t.TempDir()
	ak, sk := filepath.Join(dir, "ak"), filepath.Join(dir, "sk")
	os.WriteFile(ak, []byte("file-access\n"), 0o600)
	os.WriteFile(sk, []byte("  file-secret \n"), 0o600)
	env := map[string]string{EnvS3AccessKey: "env-access", EnvS3SecretKey: "env-secret"}
	getenv := func(k string) string { return env[k] }
	cases := []struct {
		s          S3Storage
		wantA      string
		wantS      string
		wantErrSub string
	}{
		{S3Storage{AccessKey: "a", SecretKey: "s"}, "a", "s", ""},
		{S3Storage{AccessKeyFile: ak, SecretKeyFile: sk}, "file-access", "file-secret", ""},
		{S3Storage{}, "env-access", "env-secret", ""},
		{S3Storage{AccessKeyFile: filepath.Join(dir, "missing")}, "", "", "access_key_file"},
	}
	for _, c := range cases {
		a, s, err := c.s.Credentials(getenv)
		if c.wantErrSub != "" {
			if err == nil || !strings.Contains(err.Error(), c.wantErrSub) {
				t.Errorf("%+v: %v", c.s, err)
			}
			continue
		}
		if err != nil || a != c.wantA || s != c.wantS {
			t.Errorf("%+v: %q %q %v", c.s, a, s, err)
		}
	}
	empty := filepath.Join(dir, "empty")
	os.WriteFile(empty, []byte("\n"), 0o600)
	if _, _, err := (S3Storage{AccessKey: "a", SecretKeyFile: empty}).Credentials(getenv); err == nil || !strings.Contains(err.Error(), "is empty") {
		t.Fatal(err)
	}
	if _, _, err := (S3Storage{AccessKey: "a"}).Credentials(func(string) string { return "" }); err == nil || !strings.Contains(err.Error(), EnvS3SecretKey) {
		t.Fatal(err)
	}
	t.Setenv(EnvS3AccessKey, "from-os")
	t.Setenv(EnvS3SecretKey, "from-os-secret")
	if a, s, err := (S3Storage{}).Credentials(nil); err != nil || a != "from-os" || s != "from-os-secret" {
		t.Fatal(a, s, err)
	}
}

func TestUploadResumeHours(t *testing.T) {
	c, err := Parse("c.json", []byte(`{"limits": {"upload_resume_hours": 0}, "namespaces": []}`))
	if err != nil || c.Limits.UploadResumeHours != 0 {
		t.Fatal(err)
	}
	c, _ = Parse("c.json", []byte(`{"limits": {"upload_resume_hours": 168}, "namespaces": []}`))
	if c.Limits.UploadResumeHours != 168 {
		t.Fatal(c.Limits.UploadResumeHours)
	}
	if _, err := Parse("c.json", []byte(`{"limits": {"upload_resume_hours": 169}, "namespaces": []}`)); err == nil ||
		!strings.Contains(err.Error(), "limits.upload_resume_hours: must be between 0 and 168") {
		t.Fatal(err)
	}
}

// staging_dir must not share a root with the primary or large-file tier
// (their .tmp/.partial areas would collide).
func TestS3StagingDirMustBeOwnDirectory(t *testing.T) {
	bulk := t.TempDir()
	c, err := Parse("c.json", []byte(`{"file_storage": {"large_files_dir": `+strconv.Quote(bulk)+`, "s3": {"endpoint": "minio:9000", "bucket": "buffer", "staging_dir": `+strconv.Quote(bulk)+`}}, "namespaces": []}`))
	if err != nil {
		t.Fatal(err)
	}
	if _, err := c.S3StagingDir("/data/files"); err == nil || !strings.Contains(err.Error(), "large_files_dir") {
		t.Fatalf("staging_dir == large_files_dir: %v", err)
	}
	c, err = parseS3(t, winAbs(`{"endpoint": "minio:9000", "bucket": "buffer", "staging_dir": "/data/files/"}`))
	if err != nil {
		t.Fatal(err)
	}
	if _, err := c.S3StagingDir(osAbs("/data/files")); err == nil {
		t.Fatal("staging_dir == primary accepted")
	}
	if d, err := c.S3StagingDir(osAbs("/data/other")); err != nil || d != osAbs("/data/files") {
		t.Fatalf("%q %v", d, err)
	}
}
