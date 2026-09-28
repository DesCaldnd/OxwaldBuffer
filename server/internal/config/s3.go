package config

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"

	"buffer/server/internal/blobstore"
)

// S3 placement values of file_storage.s3.applies_to.
const (
	S3AppliesToAll   = "all"
	S3AppliesToLarge = "large"
)

// Environment variables used when file_storage.s3 has neither the key nor
// the *_file variant.
const (
	EnvS3AccessKey = "BUFFER_S3_ACCESS_KEY"
	EnvS3SecretKey = "BUFFER_S3_SECRET_KEY"
)

// S3Storage is file_storage.s3: an optional S3/MinIO tier (README §6.1).
// Changing it requires a restart. Credentials are resolved by Credentials.
type S3Storage struct {
	// Endpoint is host[:port] or http(s)://host[:port]; empty = no S3 tier.
	Endpoint string
	Bucket   string
	// Region (default us-east-1) is used for signing; no GetBucketLocation.
	Region string
	// UseSSL: explicit use_ssl, else from the endpoint scheme, else true.
	UseSSL bool
	// PathStyle addressing (default true; works with docker service names).
	PathStyle bool
	// Prefix of object keys; empty or ending with '/'.
	Prefix string
	// AppliesTo: "all" (default) or "large" (> large_file_threshold_mb).
	AppliesTo string
	// StagingDir (absolute) holds uploads until commit; empty = <data>/files/.s3.
	StagingDir string

	AccessKey, AccessKeyFile string
	SecretKey, SecretKeyFile string
}

// Enabled reports whether an S3 tier is configured.
func (s S3Storage) Enabled() bool { return s.Endpoint != "" }

// String never reveals the secret key.
func (s S3Storage) String() string {
	if !s.Enabled() {
		return "s3 disabled"
	}
	return fmt.Sprintf("s3 endpoint=%s bucket=%s region=%s prefix=%q applies_to=%s", s.Endpoint, s.Bucket, s.Region, s.Prefix, s.AppliesTo)
}

// GoString never reveals the secret key.
func (s S3Storage) GoString() string { return s.String() }

// Credentials returns the access and secret key: the literal value, else the
// content of the *_file (trimmed), else BUFFER_S3_ACCESS_KEY /
// BUFFER_S3_SECRET_KEY. getenv defaults to os.Getenv.
func (s S3Storage) Credentials(getenv func(string) string) (access, secret string, err error) {
	if getenv == nil {
		getenv = os.Getenv
	}
	resolve := func(name, val, file, env string) (string, error) {
		switch {
		case val != "":
			return val, nil
		case file != "":
			b, err := os.ReadFile(file)
			if err != nil {
				return "", fmt.Errorf("file_storage.s3.%s_file: %w", name, err)
			}
			v := strings.TrimSpace(string(b))
			if v == "" {
				return "", fmt.Errorf("file_storage.s3.%s_file: %s is empty", name, file)
			}
			return v, nil
		case getenv(env) != "":
			return getenv(env), nil
		}
		return "", fmt.Errorf("file_storage.s3: missing %s (set %s, %s_file or the environment variable %s)", name, name, name, env)
	}
	if access, err = resolve("access_key", s.AccessKey, s.AccessKeyFile, EnvS3AccessKey); err != nil {
		return "", "", err
	}
	if secret, err = resolve("secret_key", s.SecretKey, s.SecretKeyFile, EnvS3SecretKey); err != nil {
		return "", "", err
	}
	return access, secret, nil
}

func (d *decoder) s3(m member, s *S3Storage) {
	if !d.expect(m.val, kindObject, "file_storage.s3") {
		return
	}
	*s = S3Storage{Region: "us-east-1", PathStyle: true, AppliesTo: S3AppliesToAll}
	var useSSL *bool
	absPath := func(f member, path string, dst *string) {
		if !d.expect(f.val, kindString, path) {
			return
		}
		if !filepath.IsAbs(f.val.str) {
			d.errAt(f.val.start, "%s: must be an absolute path", path)
			return
		}
		*dst = filepath.Clean(f.val.str)
	}
	nonEmpty := func(f member, path string, dst *string) {
		if d.expect(f.val, kindString, path) {
			if f.val.str == "" {
				d.errAt(f.val.start, "%s: must not be empty", path)
				return
			}
			*dst = f.val.str
		}
	}
	d.fields(m.val, "file_storage.s3", map[string]func(member){
		"endpoint": func(f member) {
			nonEmpty(f, "file_storage.s3.endpoint", &s.Endpoint)
			if e := s.Endpoint; strings.Contains(e, "://") && !strings.HasPrefix(e, "http://") && !strings.HasPrefix(e, "https://") {
				d.errAt(f.val.start, "file_storage.s3.endpoint: scheme must be http:// or https://")
			}
		},
		"bucket": func(f member) {
			nonEmpty(f, "file_storage.s3.bucket", &s.Bucket)
			if n := len(s.Bucket); n != 0 && (n < 3 || n > 63 || strings.Trim(s.Bucket, "abcdefghijklmnopqrstuvwxyz0123456789.-") != "") {
				d.errAt(f.val.start, "file_storage.s3.bucket: 3-63 characters: lowercase letters, digits, '.' and '-'")
			}
		},
		"region":          func(f member) { nonEmpty(f, "file_storage.s3.region", &s.Region) },
		"access_key":      func(f member) { nonEmpty(f, "file_storage.s3.access_key", &s.AccessKey) },
		"secret_key":      func(f member) { nonEmpty(f, "file_storage.s3.secret_key", &s.SecretKey) },
		"access_key_file": func(f member) { absPath(f, "file_storage.s3.access_key_file", &s.AccessKeyFile) },
		"secret_key_file": func(f member) { absPath(f, "file_storage.s3.secret_key_file", &s.SecretKeyFile) },
		"staging_dir":     func(f member) { absPath(f, "file_storage.s3.staging_dir", &s.StagingDir) },
		"use_ssl": func(f member) {
			if d.expect(f.val, kindBool, "file_storage.s3.use_ssl") {
				v := f.val.b
				useSSL = &v
			}
		},
		"path_style": func(f member) {
			if d.expect(f.val, kindBool, "file_storage.s3.path_style") {
				s.PathStyle = f.val.b
			}
		},
		"prefix": func(f member) {
			if !d.expect(f.val, kindString, "file_storage.s3.prefix") {
				return
			}
			p := f.val.str
			if strings.HasPrefix(p, "/") || strings.Contains(p, "//") || strings.HasPrefix(p, ".") {
				d.errAt(f.val.start, "file_storage.s3.prefix: must not start with '/' or '.' or contain '//'")
				return
			}
			if p != "" && !strings.HasSuffix(p, "/") {
				p += "/"
			}
			s.Prefix = p
		},
		"applies_to": func(f member) {
			d.oneOf(f, "file_storage.s3.applies_to", []string{S3AppliesToAll, S3AppliesToLarge}, &s.AppliesTo)
		},
	})
	switch {
	case s.Endpoint == "":
		d.errAt(m.val.start, "file_storage.s3: missing required field \"endpoint\"")
	case s.Bucket == "":
		d.errAt(m.val.start, "file_storage.s3: missing required field \"bucket\"")
	}
	if s.AccessKey != "" && s.AccessKeyFile != "" {
		d.errAt(m.val.start, "file_storage.s3: set either \"access_key\" or \"access_key_file\"")
	}
	if s.SecretKey != "" && s.SecretKeyFile != "" {
		d.errAt(m.val.start, "file_storage.s3: set either \"secret_key\" or \"secret_key_file\"")
	}
	scheme, _, hasScheme := strings.Cut(s.Endpoint, "://")
	switch {
	case hasScheme && useSSL != nil && *useSSL != (scheme == "https"):
		d.errAt(m.val.start, "file_storage.s3: use_ssl contradicts the %s:// endpoint", scheme)
	case hasScheme:
		s.UseSSL = scheme == "https"
	case useSSL != nil:
		s.UseSSL = *useSSL
	default:
		s.UseSSL = true
	}
}

// errNoS3 is returned by S3 helpers when no S3 tier is configured.
var errNoS3 = errors.New("file_storage.s3 is not configured")

// S3StagingDir is the staging directory of the S3 tier: the configured one,
// else <primaryDir>/.s3.
func (c *Config) S3StagingDir(primaryDir string) (string, error) {
	s := c.FileStorage.S3
	if !s.Enabled() {
		return "", errNoS3
	}
	if s.StagingDir != "" {
		// Each local area (<dir>/.tmp, <dir>/.partial) must belong to
		// exactly one tier: a shared root would list partial uploads twice
		// and each tier would wipe the other's temporary uploads.
		for _, other := range []struct{ name, dir string }{{"the primary files directory", primaryDir}, {"file_storage.large_files_dir", c.FileStorage.LargeFilesDir}} {
			if other.dir != "" && blobstore.SameDir(s.StagingDir, other.dir) {
				return "", fmt.Errorf("file_storage.s3.staging_dir %s must differ from %s", s.StagingDir, other.name)
			}
		}
		return s.StagingDir, nil
	}
	return filepath.Join(primaryDir, ".s3"), nil
}
