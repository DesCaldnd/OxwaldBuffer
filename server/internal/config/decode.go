package config

import (
	"fmt"
	"math"
	"net"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"

	"buffer/server/internal/passhash"
	"buffer/server/internal/validate"
	"buffer/server/pkg/e2e"
)

// nsSpan remembers where the password/argon2 members of a namespace object
// are, for the auto-hash rewrite.
type nsSpan struct {
	obj      *node
	password int // member index or -1
	argon2   int // member index or -1
}

type decoder struct {
	name     string
	raw      []byte
	errs     ErrorList
	warnings []string
	spans    []nsSpan
}

func (d *decoder) pos(off int) (int, int) { return lineCol(d.raw, off) }

func (d *decoder) errAt(off int, format string, a ...any) {
	l, c := d.pos(off)
	d.errs = append(d.errs, &Error{File: d.name, Line: l, Col: c, Msg: fmt.Sprintf(format, a...)})
}

func (d *decoder) warnAt(off int, format string, a ...any) {
	l, c := d.pos(off)
	d.warnings = append(d.warnings, fmt.Sprintf("%s:%d:%d: %s", d.name, l, c, fmt.Sprintf(format, a...)))
}

func (d *decoder) expect(n *node, k kind, path string) bool {
	if n.kind != k {
		d.errAt(n.start, "%s: expected %s, got %s", path, k, n.kind)
		return false
	}
	return true
}

// fields dispatches the members of an object to handlers and reports unknown
// fields.
func (d *decoder) fields(n *node, path string, handlers map[string]func(m member)) {
	for _, m := range n.members {
		h, ok := handlers[m.key]
		if !ok {
			if path == "" {
				d.errAt(m.keyStart, "unknown field %q", m.key)
			} else {
				d.errAt(m.keyStart, "%s: unknown field %q", path, m.key)
			}
			continue
		}
		h(m)
	}
}

func (d *decoder) str(m member, path string, dst *string) {
	if d.expect(m.val, kindString, path) {
		*dst = m.val.str
	}
}

func (d *decoder) intIn(m member, path string, lo, hi int, dst *int) {
	if !d.expect(m.val, kindNumber, path) {
		return
	}
	v, err := strconv.ParseInt(m.val.num, 10, 64)
	if err != nil {
		f, ferr := strconv.ParseFloat(m.val.num, 64)
		if ferr != nil || f != math.Trunc(f) || math.IsInf(f, 0) || math.Abs(f) > 1<<53 {
			d.errAt(m.val.start, "%s: expected integer", path)
			return
		}
		v = int64(f)
	}
	if v < int64(lo) || v > int64(hi) {
		d.errAt(m.val.start, "%s: must be between %d and %d", path, lo, hi)
		return
	}
	*dst = int(v)
}

func (d *decoder) oneOf(m member, path string, allowed []string, dst *string) {
	if !d.expect(m.val, kindString, path) {
		return
	}
	for _, a := range allowed {
		if m.val.str == a {
			*dst = a
			return
		}
	}
	d.errAt(m.val.start, "%s: must be one of %s", path, strings.Join(allowed, ", "))
}

var publicAddrRe = regexp.MustCompile(`^(\[[0-9A-Fa-f:.]+\]|[A-Za-z0-9.-]+):([0-9]{1,5})$`)

func validPort(p string) bool {
	n, err := strconv.Atoi(p)
	return err == nil && n >= 0 && n <= 65535
}

func (d *decoder) config(root *node, c *Config) {
	if root.kind != kindObject {
		d.errAt(root.start, "config must be a JSON object")
		return
	}
	var sawNamespaces bool
	d.fields(root, "", map[string]func(member){
		"$schema": func(m member) { d.expect(m.val, kindString, "$schema") },
		"listen": func(m member) {
			d.str(m, "listen", &c.Listen)
			if m.val.kind == kindString {
				if _, port, err := net.SplitHostPort(c.Listen); err != nil || !validPort(port) {
					d.errAt(m.val.start, "listen: must be host:port (e.g. \":7443\")")
				}
			}
		},
		"public_address": func(m member) {
			d.str(m, "public_address", &c.PublicAddress)
			if m.val.kind == kindString {
				sm := publicAddrRe.FindStringSubmatch(c.PublicAddress)
				if sm == nil || !validPort(sm[2]) || sm[2] == "0" || sm[2][0] == '0' {
					d.errAt(m.val.start, "public_address: must be host:port, e.g. \"clip.example.com:7443\"")
				}
			}
		},
		"tls":    func(m member) { d.tls(m, &c.TLS) },
		"limits": func(m member) { d.limits(m, &c.Limits) },
		"tokens": func(m member) {
			if !d.expect(m.val, kindObject, "tokens") {
				return
			}
			d.fields(m.val, "tokens", map[string]func(member){
				"access_ttl_minutes": func(f member) { d.intIn(f, "tokens.access_ttl_minutes", 1, 1440, &c.Tokens.AccessTTLMinutes) },
				"refresh_ttl_days":   func(f member) { d.intIn(f, "tokens.refresh_ttl_days", 1, 365, &c.Tokens.RefreshTTLDays) },
			})
		},
		"log": func(m member) {
			if !d.expect(m.val, kindObject, "log") {
				return
			}
			d.fields(m.val, "log", map[string]func(member){
				"level":  func(f member) { d.oneOf(f, "log.level", []string{"debug", "info", "warn", "error"}, &c.Log.Level) },
				"format": func(f member) { d.oneOf(f, "log.format", []string{"text", "json"}, &c.Log.Format) },
			})
		},
		"file_storage": func(m member) { d.fileStorage(m, &c.FileStorage) },
		"metrics":      func(m member) { d.metrics(m, &c.Metrics) },
		"telemetry":    func(m member) { d.telemetry(m, &c.Telemetry) },
		"cache":        func(m member) { d.cache(m, &c.Cache) },
		"namespaces": func(m member) {
			sawNamespaces = true
			d.namespaces(m.val, c)
		},
	})
	if !sawNamespaces {
		d.errAt(root.start, "missing required field \"namespaces\"")
	}
}

func (d *decoder) tls(m member, t *TLS) {
	if !d.expect(m.val, kindObject, "tls") {
		return
	}
	d.fields(m.val, "tls", map[string]func(member){
		"mode":   func(f member) { d.oneOf(f, "tls.mode", []string{TLSSelfSigned, TLSACME, TLSFiles}, &t.Mode) },
		"domain": func(f member) { d.str(f, "tls.domain", &t.Domain) },
		"email": func(f member) {
			d.str(f, "tls.email", &t.Email)
			if f.val.kind == kindString {
				if at := strings.LastIndex(t.Email, "@"); at < 1 || at == len(t.Email)-1 || strings.ContainsAny(t.Email, " \t") {
					d.errAt(f.val.start, "tls.email: invalid e-mail address")
				}
			}
		},
		"cert_file": func(f member) { d.str(f, "tls.cert_file", &t.CertFile) },
		"key_file":  func(f member) { d.str(f, "tls.key_file", &t.KeyFile) },
	})
	switch t.Mode {
	case TLSACME:
		if t.Domain == "" || t.Email == "" {
			d.errAt(m.val.start, "tls: mode \"acme\" requires \"domain\" and \"email\"")
		}
	case TLSFiles:
		if t.CertFile == "" || t.KeyFile == "" {
			d.errAt(m.val.start, "tls: mode \"files\" requires \"cert_file\" and \"key_file\"")
		}
	}
}

// maxTTLHours keeps clip_ttl_hours*3600 within uint32 (ServerLimits).
const maxTTLHours = math.MaxUint32 / 3600

// limitField describes one key of a limits object.
type limitField struct {
	key    string
	lo, hi int
	field  func(*Limits) *int
	// global keys cannot be overridden per namespace.
	global bool
}

var limitFields = []limitField{
	{key: "max_clip_mb", lo: 1, hi: 1024, field: func(l *Limits) *int { return &l.MaxClipMB }},
	{key: "max_text_kb", lo: 1, hi: 16384, field: func(l *Limits) *int { return &l.MaxTextKB }},
	{key: "history_size", lo: 1, hi: 1000, field: func(l *Limits) *int { return &l.HistorySize }},
	{key: "clip_ttl_hours", lo: 1, hi: maxTTLHours, field: func(l *Limits) *int { return &l.ClipTTLHours }},
	{key: "login_attempts_per_minute", lo: 1, hi: 1000000, field: func(l *Limits) *int { return &l.LoginAttemptsPerMinute }, global: true},
	{key: "max_devices_per_namespace", lo: 1, hi: 1000000, field: func(l *Limits) *int { return &l.MaxDevicesPerNamespace }},
	{key: "max_file_mb", lo: 1, hi: 16384, field: func(l *Limits) *int { return &l.MaxFileMB }},
	{key: "file_ttl_hours", lo: 1, hi: maxTTLHours, field: func(l *Limits) *int { return &l.FileTTLHours }},
	{key: "files_quota_mb", lo: 1, hi: 1048576, field: func(l *Limits) *int { return &l.FilesQuotaMB }},
	{key: "max_pinned", lo: 0, hi: 1000, field: func(l *Limits) *int { return &l.MaxPinned }},
	{key: "upload_resume_hours", lo: 0, hi: 168, field: func(l *Limits) *int { return &l.UploadResumeHours }},
}

func (d *decoder) limits(m member, l *Limits) {
	if !d.expect(m.val, kindObject, "limits") {
		return
	}
	handlers := map[string]func(member){}
	for _, lf := range limitFields {
		handlers[lf.key] = func(f member) { d.intIn(f, "limits."+lf.key, lf.lo, lf.hi, lf.field(l)) }
	}
	d.fields(m.val, "limits", handlers)
}

// nsLimits parses namespaces[i].limits: overrides of the global limits
// (every key except the global-only ones), applied after the whole config is
// parsed (the global object may come later in the file).
func (d *decoder) nsLimits(m member, path string, ns *Namespace) {
	if !d.expect(m.val, kindObject, path) {
		return
	}
	handlers := map[string]func(member){}
	for _, lf := range limitFields {
		if lf.global {
			handlers[lf.key] = func(f member) {
				d.errAt(f.keyStart, "%s.%s: can only be set in the global \"limits\"", path, lf.key)
			}
			continue
		}
		handlers[lf.key] = func(f member) {
			v := -1
			d.intIn(f, path+"."+lf.key, lf.lo, lf.hi, &v)
			if v >= 0 {
				if ns.limitOverrides == nil {
					ns.limitOverrides = map[string]int{}
				}
				ns.limitOverrides[lf.key] = v
			}
		}
	}
	d.fields(m.val, path, handlers)
}

// resolveLimits computes every namespace's effective limits from the global
// ones and its overrides.
func resolveLimits(c *Config) {
	for i := range c.Namespaces {
		ns := &c.Namespaces[i]
		ns.Limits = c.Limits
		for _, lf := range limitFields {
			if v, ok := ns.limitOverrides[lf.key]; ok {
				*lf.field(&ns.Limits) = v
			}
		}
	}
}

func (d *decoder) fileStorage(m member, fs *FileStorage) {
	if !d.expect(m.val, kindObject, "file_storage") {
		return
	}
	d.fields(m.val, "file_storage", map[string]func(member){
		"large_files_dir": func(f member) {
			if !d.expect(f.val, kindString, "file_storage.large_files_dir") {
				return
			}
			if !filepath.IsAbs(f.val.str) {
				d.errAt(f.val.start, "file_storage.large_files_dir: must be an absolute path")
				return
			}
			fs.LargeFilesDir = filepath.Clean(f.val.str)
		},
		"large_file_threshold_mb": func(f member) {
			d.intIn(f, "file_storage.large_file_threshold_mb", 0, 1048576, &fs.LargeFileThresholdMB)
		},
		"min_free_disk_mb": func(f member) { d.intIn(f, "file_storage.min_free_disk_mb", 0, 1048576, &fs.MinFreeDiskMB) },
		"s3":               func(f member) { d.s3(f, &fs.S3) },
	})
}

// weakArgon2Memory is the memory below which the spec says servers SHOULD warn.
const weakArgon2Memory = 19456

func (d *decoder) namespaces(n *node, c *Config) {
	if !d.expect(n, kindArray, "namespaces") {
		return
	}
	if len(n.items) == 0 {
		d.warnAt(n.start, "namespaces: no namespaces configured, nobody can log in")
	}
	seen := map[string]bool{}
	for i, item := range n.items {
		path := fmt.Sprintf("namespaces[%d]", i)
		if !d.expect(item, kindObject, path) {
			continue
		}
		ns, span, ok := d.namespace(item, path, seen)
		if ok {
			c.Namespaces = append(c.Namespaces, ns)
			d.spans = append(d.spans, span)
		}
	}
}

func (d *decoder) namespace(obj *node, path string, seen map[string]bool) (Namespace, nsSpan, bool) {
	ns := Namespace{Argon2: e2e.DefaultArgon2}
	span := nsSpan{obj: obj, password: -1, argon2: -1}
	errsBefore := len(d.errs)
	// The name is resolved first so that later messages can mention it.
	named := path
	var nameMember *member
	for i := range obj.members {
		if obj.members[i].key == "name" {
			nameMember = &obj.members[i]
		}
	}
	if nameMember == nil {
		d.errAt(obj.start, "%s: missing required field \"name\"", path)
	} else if d.expect(nameMember.val, kindString, path+".name") {
		ns.Name = nameMember.val.str
		switch {
		case !validate.Namespace(ns.Name):
			d.errAt(nameMember.val.start, "%s.name: must match ^[a-z0-9][a-z0-9._-]{0,62}$", path)
		case seen[ns.Name]:
			d.errAt(nameMember.val.start, "%s.name: duplicate namespace %q", path, ns.Name)
		default:
			seen[ns.Name] = true
			named = fmt.Sprintf("%s %q", path, ns.Name)
		}
	}
	var hasPassword, hasHash, hasArgon2 bool
	var hashMember member
	for idx, m := range obj.members {
		switch m.key {
		case "name":
		case "password":
			hasPassword = true
			span.password = idx
			if d.expect(m.val, kindString, named+".password") {
				if m.val.str == "" {
					d.errAt(m.val.start, "%s.password: must not be empty", named)
				}
				ns.Password = m.val.str
			}
		case "password_hash":
			hasHash = true
			hashMember = m
		case "allow_weak_password":
			if d.expect(m.val, kindBool, named+".allow_weak_password") {
				ns.AllowWeakPassword = m.val.b
			}
		case "limits":
			d.nsLimits(m, named+".limits", &ns)
		case "hide_metadata":
			if d.expect(m.val, kindBool, named+".hide_metadata") {
				ns.HideMetadata = m.val.b
			}
		case "key_rotation_days":
			d.intIn(m, named+".key_rotation_days", 0, 3650, &ns.KeyRotationDays)
		case "argon2":
			hasArgon2 = true
			span.argon2 = idx
			d.argon2(m, named+".argon2", &ns.Argon2)
		default:
			d.errAt(m.keyStart, "%s: unknown field %q", named, m.key)
		}
	}
	if hasPassword == hasHash {
		d.errAt(obj.start, "%s: exactly one of \"password\" or \"password_hash\" is required", named)
	} else if hasHash && hasArgon2 {
		d.errAt(obj.start, "%s: \"argon2\" is only allowed together with \"password\" (the hash contains its parameters)", named)
	}
	if hasHash && !hasPassword && d.expect(hashMember.val, kindString, named+".password_hash") {
		h, err := e2e.ParsePasswordHash(hashMember.val.str)
		if err != nil {
			d.errAt(hashMember.val.start, "%s.password_hash: %v", named, err)
		} else {
			ns.PasswordHash = h.String()
			ns.Hash = h
			ns.Pwv = pwvHex(ns.PasswordHash)
			if h.Params.MemoryKiB < weakArgon2Memory {
				d.warnAt(hashMember.val.start, "%s.password_hash: argon2 memory_kib %d is below the recommended minimum %d", named, h.Params.MemoryKiB, weakArgon2Memory)
			}
		}
	}
	if hasPassword && ns.Password != "" {
		if hasArgon2 && ns.Argon2.MemoryKiB < weakArgon2Memory {
			d.warnAt(obj.start, "%s.argon2: memory_kib %d is below the recommended minimum %d", named, ns.Argon2.MemoryKiB, weakArgon2Memory)
		}
		// A weak plaintext password (including the example config's
		// placeholder) refuses to start unless explicitly allowed.
		if r := passhash.Strength(ns.Password); r.Weak && ns.AllowWeakPassword {
			d.warnAt(obj.start, "%s: weak password (%s); prefer `buffer-server hash-password --generate`", named, strings.Join(r.Reasons, ", "))
		} else if r.Weak {
			d.errAt(obj.start, "%s: weak password (%s); choose a long passphrase (`buffer-server hash-password --generate` makes one) "+
				"or set \"allow_weak_password\": true", named, strings.Join(r.Reasons, ", "))
		}
	}
	return ns, span, len(d.errs) == errsBefore
}

func (d *decoder) argon2(m member, path string, p *e2e.Argon2Params) {
	if !d.expect(m.val, kindObject, path) {
		return
	}
	var mem, it, par = int(p.MemoryKiB), int(p.Iterations), int(p.Parallelism)
	d.fields(m.val, path, map[string]func(member){
		"memory_kib": func(f member) { d.intIn(f, path+".memory_kib", e2e.MinArgon2MemoryKiB, e2e.MaxArgon2MemoryKiB, &mem) },
		"iterations": func(f member) { d.intIn(f, path+".iterations", e2e.MinArgon2Iterations, e2e.MaxArgon2Iterations, &it) },
		"parallelism": func(f member) {
			v := -1
			d.intIn(f, path+".parallelism", math.MinInt32, math.MaxInt32, &v)
			if v != -1 && v != 1 {
				d.errAt(f.val.start, "%s.parallelism: must be 1 in protocol v1", path)
			}
		},
	})
	p.MemoryKiB, p.Iterations, p.Parallelism = uint32(mem), uint32(it), uint32(par)
}
