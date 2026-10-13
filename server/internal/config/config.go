// Package config loads, validates, auto-hashes and watches the server
// configuration file (README §6.1–6.2, config/config.schema.json).
package config

import (
	"encoding/hex"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"strings"
	"time"

	"buffer/server/pkg/e2e"
)

// TLS modes.
const (
	TLSSelfSigned = "self-signed"
	TLSACME       = "acme"
	TLSFiles      = "files"
)

// Config is a validated configuration with defaults applied.
type Config struct {
	// Path of the file it was loaded from (empty for Parse).
	Path string

	Listen        string
	PublicAddress string
	TLS           TLS
	Limits        Limits
	Tokens        Tokens
	Log           Log
	FileStorage   FileStorage
	Metrics       Metrics
	Telemetry     Telemetry
	Cache         Cache
	Namespaces    []Namespace

	// Warnings are non-fatal remarks with positions (never contain secrets).
	Warnings []string

	raw   []byte
	spans []nsSpan
}

// TLS settings.
type TLS struct {
	Mode     string
	Domain   string
	Email    string
	CertFile string
	KeyFile  string
}

// Limits per namespace.
type Limits struct {
	MaxClipMB              int
	MaxTextKB              int
	HistorySize            int
	ClipTTLHours           int
	LoginAttemptsPerMinute int
	MaxDevicesPerNamespace int
	// Files feed (contract v1.1).
	MaxFileMB    int
	FileTTLHours int
	FilesQuotaMB int
	// Contract v1.2.
	MaxPinned int
	// UploadResumeHours: how long interrupted uploads stay resumable
	// (CONTRACT.md §13.8); 0 disables resume.
	UploadResumeHours int
}

// FileStorage places file blobs on storage tiers (README §6.1).
type FileStorage struct {
	// LargeFilesDir is an absolute directory for large files; empty means a
	// single tier (<data>/files). Changing it requires a restart.
	LargeFilesDir string
	// LargeFileThresholdMB: files with plaintext_size above it go to
	// LargeFilesDir.
	LargeFileThresholdMB int
	// MinFreeDiskMB is kept free on every tier's filesystem.
	MinFreeDiskMB int
	// S3 is the optional S3/MinIO tier (s3.go). Changing it requires a restart.
	S3 S3Storage
}

// Tokens lifetimes.
type Tokens struct {
	AccessTTLMinutes int
	RefreshTTLDays   int
}

// Log settings.
type Log struct {
	Level  string
	Format string
}

// Namespace is one configured namespace. Exactly one of Password and
// PasswordHash is set after parsing; after HashPasswords only PasswordHash.
type Namespace struct {
	Name string
	// PasswordHash is the canonical $buffer$v1$... string (empty while the
	// namespace only has a plaintext Password).
	PasswordHash string
	// Hash is the parsed PasswordHash.
	Hash e2e.PasswordHash
	// Pwv is the lowercase hex password version (spec §3.4) of PasswordHash.
	Pwv string
	// Password is the plaintext password awaiting auto-hash. Never log it.
	Password string
	// Argon2 are the parameters used to hash Password.
	Argon2 e2e.Argon2Params
	// AllowWeakPassword accepts a weak plaintext Password (with a warning)
	// instead of refusing the config.
	AllowWeakPassword bool

	// Limits are the effective limits of the namespace: the global limits
	// with the namespace's overrides applied (contract v1.2 §13.7).
	// LoginAttemptsPerMinute is always the global value.
	Limits Limits
	// HideMetadata requires opaque clips (contract v1.2 §13.4).
	HideMetadata bool
	// KeyRotationDays is the scheduled key rotation period (0 = off).
	KeyRotationDays int

	limitOverrides map[string]int
}

// String never reveals the password.
func (n Namespace) String() string { return fmt.Sprintf("namespace %q", n.Name) }

// GoString never reveals the password.
func (n Namespace) GoString() string { return n.String() }

func defaults() Config {
	return Config{
		Listen: ":7443",
		TLS:    TLS{Mode: TLSSelfSigned},
		Limits: Limits{MaxClipMB: 20, MaxTextKB: 1024, HistorySize: 20, ClipTTLHours: 168,
			LoginAttemptsPerMinute: 5, MaxDevicesPerNamespace: 50,
			MaxFileMB: 100, FileTTLHours: 168, FilesQuotaMB: 2048,
			MaxPinned: 50, UploadResumeHours: 24},
		Tokens:      Tokens{AccessTTLMinutes: 15, RefreshTTLDays: 30},
		Log:         Log{Level: "info", Format: "text"},
		FileStorage: FileStorage{LargeFileThresholdMB: 200, MinFreeDiskMB: 2048},
		Metrics:     Metrics{NamespaceLabels: true},
		Telemetry:   Telemetry{Enabled: true},
	}
}

// Namespace returns the namespace with the given name or nil.
func (c *Config) Namespace(name string) *Namespace {
	for i := range c.Namespaces {
		if c.Namespaces[i].Name == name {
			return &c.Namespaces[i]
		}
	}
	return nil
}

// EffectiveLimits returns the limits that apply to namespace ns: its
// per-namespace overrides on top of the global limits, or the global limits
// for an unknown namespace. Every limit check goes through it.
func (c *Config) EffectiveLimits(ns string) Limits {
	if n := c.Namespace(ns); n != nil {
		return n.Limits
	}
	return c.Limits
}

// MaxClipBytes is the image (and opaque clip) size limit in bytes.
func (l Limits) MaxClipBytes() uint64 { return uint64(l.MaxClipMB) << 20 }

// MaxTextBytes is the text size limit in bytes.
func (l Limits) MaxTextBytes() uint64 { return uint64(l.MaxTextKB) << 10 }

// MaxFileBytes is the per-file size limit in bytes.
func (l Limits) MaxFileBytes() uint64 { return uint64(l.MaxFileMB) << 20 }

// FilesQuotaBytes is the per-namespace files quota in bytes.
func (l Limits) FilesQuotaBytes() uint64 { return uint64(l.FilesQuotaMB) << 20 }

// ClipTTL is the clip time to live.
func (l Limits) ClipTTL() time.Duration { return time.Duration(l.ClipTTLHours) * time.Hour }

// FileTTL is the file time to live.
func (l Limits) FileTTL() time.Duration { return time.Duration(l.FileTTLHours) * time.Hour }

// UploadResume is how long an interrupted upload stays resumable (0 = off).
func (l Limits) UploadResume() time.Duration { return time.Duration(l.UploadResumeHours) * time.Hour }

// MaxClipBytes is the global image size limit in bytes.
func (c *Config) MaxClipBytes() uint64 { return c.Limits.MaxClipBytes() }

// MaxFileBytes is the global per-file size limit in bytes.
func (c *Config) MaxFileBytes() uint64 { return c.Limits.MaxFileBytes() }

// FilesQuotaBytes is the global per-namespace files quota in bytes.
func (c *Config) FilesQuotaBytes() uint64 { return c.Limits.FilesQuotaBytes() }

// LargeFileThresholdBytes is file_storage.large_file_threshold_mb in bytes.
func (c *Config) LargeFileThresholdBytes() uint64 {
	return uint64(c.FileStorage.LargeFileThresholdMB) << 20
}

// MinFreeDiskBytes is file_storage.min_free_disk_mb in bytes.
func (c *Config) MinFreeDiskBytes() uint64 { return uint64(c.FileStorage.MinFreeDiskMB) << 20 }

// MaxTextBytes is the global text size limit in bytes.
func (c *Config) MaxTextBytes() uint64 { return c.Limits.MaxTextBytes() }

// NeedsHashing reports whether any namespace still has a plaintext password.
func (c *Config) NeedsHashing() bool {
	for _, n := range c.Namespaces {
		if n.PasswordHash == "" {
			return true
		}
	}
	return false
}

// Raw returns the file content the config was parsed from.
func (c *Config) Raw() []byte { return c.raw }

// Error is one config problem with its position.
type Error struct {
	File      string
	Line, Col int
	Msg       string
}

func (e *Error) Error() string { return fmt.Sprintf("%s:%d:%d: %s", e.File, e.Line, e.Col, e.Msg) }

// ErrorList is returned by Parse when the config is invalid.
type ErrorList []*Error

func (l ErrorList) Error() string {
	s := make([]string, len(l))
	for i, e := range l {
		s[i] = e.Error()
	}
	return strings.Join(s, "\n")
}

// Load reads and parses a config file.
func Load(path string) (*Config, error) {
	raw, err := os.ReadFile(path)
	if err != nil {
		if errors.Is(err, fs.ErrNotExist) {
			return nil, fmt.Errorf("config file %s not found: copy config/config.example.json to config/config.json and list your namespaces", path)
		}
		return nil, fmt.Errorf("reading config: %w", err)
	}
	c, err := Parse(path, raw)
	if err != nil {
		return nil, err
	}
	c.Path = path
	return c, nil
}

// Parse parses and validates config JSON. name is used in error messages.
func Parse(name string, raw []byte) (*Config, error) {
	root, err := parseJSON(raw)
	if err != nil {
		var pe *posError
		if errors.As(err, &pe) {
			l, c := lineCol(raw, pe.off)
			return nil, ErrorList{{File: name, Line: l, Col: c, Msg: pe.msg}}
		}
		return nil, err
	}
	d := &decoder{name: name, raw: raw}
	cfg := defaults()
	d.config(root, &cfg)
	resolveLimits(&cfg)
	if len(d.errs) > 0 {
		return nil, d.errs
	}
	cfg.raw = raw
	cfg.Warnings = d.warnings
	cfg.spans = d.spans
	return &cfg, nil
}

func pwvHex(hash string) string { return hex.EncodeToString(e2e.PasswordVersion(hash)) }
