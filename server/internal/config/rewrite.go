package config

import (
	"bytes"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"os"
	"path/filepath"
	"sort"

	"buffer/server/pkg/e2e"
)

// Salter returns the 16-byte Argon2 salt used to auto-hash a plaintext
// namespace password.
type Salter func(ns, password string, p e2e.Argon2Params) ([]byte, error)

// RandomSalter draws salts from rand (used by `hash-password`).
func RandomSalter(rand io.Reader) Salter {
	return func(string, string, e2e.Argon2Params) ([]byte, error) {
		s := make([]byte, e2e.SaltSize)
		if _, err := io.ReadFull(rand, s); err != nil {
			return nil, fmt.Errorf("reading random salt: %w", err)
		}
		return s, nil
	}
}

// SecretSalter derives the salt from the server secret:
//
//	HMAC(secret, lp("buffer/v1/config-salt") || lp(ns) || lp(NFC(password)) || u32(m) || u32(t) || u32(p))[0:16]
//
// It is used for auto-hashing so that a config whose plaintext password
// could not be rewritten (read-only file) hashes to the same
// password_hash — and therefore the same pwv — on every reload and restart,
// instead of logging everybody out each time. The salt is still unique per
// server, namespace, password and parameters.
func SecretSalter(secret []byte) Salter {
	return func(ns, password string, p e2e.Argon2Params) ([]byte, error) {
		m := hmac.New(sha256.New, secret)
		m.Write(e2e.LP([]byte("buffer/v1/config-salt")))
		m.Write(e2e.LP([]byte(ns)))
		m.Write(e2e.LP(e2e.NormalizePassword(password)))
		var b [12]byte
		binary.BigEndian.PutUint32(b[0:], p.MemoryKiB)
		binary.BigEndian.PutUint32(b[4:], p.Iterations)
		binary.BigEndian.PutUint32(b[8:], p.Parallelism)
		m.Write(b[:])
		return m.Sum(nil)[:e2e.SaltSize], nil
	}
}

type edit struct {
	start, end int
	repl       string
}

// HashPasswords replaces every plaintext password by its password_hash, both
// in c (in place) and in the returned file content. The rest of the file
// (formatting, field order, other fields) is kept byte-for-byte; "password"
// becomes "password_hash" at the same position and "argon2" is removed.
// It returns the names of the hashed namespaces.
func (c *Config) HashPasswords(salter Salter) ([]byte, []string, error) {
	var edits []edit
	var hashed []string
	for i := range c.Namespaces {
		ns := &c.Namespaces[i]
		if ns.PasswordHash != "" {
			continue
		}
		salt, err := salter(ns.Name, ns.Password, ns.Argon2)
		if err != nil {
			return nil, nil, fmt.Errorf("namespace %q: %w", ns.Name, err)
		}
		h, err := e2e.HashPassword(ns.Password, salt, ns.Argon2)
		if err != nil {
			return nil, nil, fmt.Errorf("namespace %q: hashing password: %w", ns.Name, err)
		}
		edits = append(edits, spanEdits(c.spans[i], h.String())...)
		ns.PasswordHash, ns.Hash, ns.Pwv, ns.Password = h.String(), h, pwvHex(h.String()), ""
		hashed = append(hashed, ns.Name)
	}
	if len(edits) == 0 {
		return c.raw, nil, nil
	}
	sort.Slice(edits, func(a, b int) bool { return edits[a].start > edits[b].start })
	out := append([]byte(nil), c.raw...)
	for _, e := range edits {
		out = append(out[:e.start], append([]byte(e.repl), out[e.end:]...)...)
	}
	// Self-check: the rewritten file must parse to the same namespaces.
	check, err := Parse("rewritten config", out)
	if err != nil {
		return nil, nil, fmt.Errorf("internal error rewriting config: %w", err)
	}
	for i, ns := range check.Namespaces {
		if ns.Name != c.Namespaces[i].Name || ns.PasswordHash != c.Namespaces[i].PasswordHash {
			return nil, nil, errors.New("internal error rewriting config: namespaces differ")
		}
	}
	c.raw, c.spans = out, check.spans
	return out, hashed, nil
}

func spanEdits(s nsSpan, hash string) []edit {
	members := s.obj.members
	pw := members[s.password]
	eds := []edit{{start: pw.keyStart, end: pw.val.end, repl: `"password_hash": ` + jsonString(hash)}}
	if s.argon2 >= 0 {
		a := members[s.argon2]
		if s.argon2 > 0 {
			// Remove ", "argon2": {...}" after the previous member.
			eds = append(eds, edit{start: members[s.argon2-1].val.end, end: a.val.end})
		} else {
			// First member: remove up to the next key (password exists, so there is one).
			eds = append(eds, edit{start: a.keyStart, end: members[1].keyStart})
		}
	}
	return eds
}

func jsonString(s string) string {
	var b bytes.Buffer
	b.WriteByte('"')
	for _, r := range s {
		switch {
		case r == '"' || r == '\\':
			b.WriteByte('\\')
			b.WriteRune(r)
		case r < 0x20:
			fmt.Fprintf(&b, `\u%04x`, r)
		default:
			b.WriteRune(r)
		}
	}
	b.WriteByte('"')
	return b.String()
}

// WriteFileAtomic replaces path with data via a temporary file in the same
// directory and a rename, keeping the file mode and (on Unix, best-effort)
// the owner. Symlinks are followed so the link itself is preserved.
func WriteFileAtomic(path string, data []byte) (err error) {
	if real, lerr := filepath.EvalSymlinks(path); lerr == nil {
		path = real
	}
	fi, err := os.Stat(path)
	if err != nil {
		return err
	}
	dir, base := filepath.Split(path)
	if dir == "" {
		dir = "."
	}
	f, err := os.CreateTemp(dir, "."+base+".tmp-*")
	if err != nil {
		return err
	}
	tmp := f.Name()
	defer func() {
		if err != nil {
			_ = os.Remove(tmp)
		}
	}()
	if _, err = f.Write(data); err != nil {
		_ = f.Close()
		return err
	}
	if err = f.Sync(); err != nil {
		_ = f.Close()
		return err
	}
	if err = f.Close(); err != nil {
		return err
	}
	if err = os.Chmod(tmp, fi.Mode().Perm()); err != nil {
		return err
	}
	if err = copyOwner(tmp, fi); err != nil {
		return err
	}
	if err = os.Rename(tmp, path); err != nil {
		return err
	}
	syncDir(dir)
	return nil
}

// LoadAndHash loads the config and, if it contains plaintext passwords,
// hashes them and rewrites the file atomically. If the file cannot be
// written, the hashes are used in memory and a WARN asks the admin to hash
// the password manually (the hash itself is never logged). If the file changed on disk while hashing, it is
// left alone (the watcher will pick up the new version).
func LoadAndHash(path string, salter Salter, log *slog.Logger) (*Config, error) {
	c, err := Load(path)
	if err != nil {
		return nil, err
	}
	if !c.NeedsHashing() {
		return c, nil
	}
	orig := c.raw
	out, hashed, err := c.HashPasswords(salter)
	if err != nil {
		return nil, err
	}
	current, rerr := os.ReadFile(path)
	if rerr != nil || !bytes.Equal(current, orig) {
		log.Warn("config changed on disk while hashing passwords; not rewriting it now", "path", path)
		return c, nil
	}
	if werr := WriteFileAtomic(path, out); werr != nil {
		// The hash is not logged: logs travel further than the config and
		// the hash allows an offline guessing attack.
		for _, name := range hashed {
			log.Warn("config is not writable; the plaintext \"password\" stays in it. Run `buffer-server hash-password` "+
				"and replace \"password\" (and \"argon2\") with the printed password_hash",
				"namespace", name, "error", werr.Error())
		}
		return c, nil
	}
	for _, name := range hashed {
		log.Info(fmt.Sprintf("namespace %q: пароль захэширован, открытый текст удалён из %s", name, filepath.Base(path)), "namespace", name)
	}
	return c, nil
}
