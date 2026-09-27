package e2e

import (
	"bytes"
	"crypto/rand"
	"errors"
	"io"
	"strings"
	"testing"
)

const (
	testFileID  = "01923f70-0000-7000-8000-00000000000f"
	testFileID2 = "01923f71-0000-7000-8000-00000000000f"
	testDev     = "01923f4e-6b7a-7c3d-8e9f-0a1b2c3d4e5f"
)

func newTestFile(t *testing.T, key []byte, pt []byte, chunk uint32) (FileHeader, []Chunk) {
	t.Helper()
	h, err := NewFileHeader(rand.Reader, testFileID, 2, testDev, uint64(len(pt)), chunk, 1767225600, 42)
	if err != nil {
		t.Fatal(err)
	}
	if err := EncryptFileMeta(rand.Reader, key, "family", &h, FileMeta{Name: "отчёт.pdf", Mime: "application/pdf", MtimeMs: 1767225600123}); err != nil {
		t.Fatal(err)
	}
	var chunks []Chunk
	if err := EncryptFile(key, "family", h, bytes.NewReader(pt), func(c Chunk) error {
		chunks = append(chunks, c)
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	return h, chunks
}

func source(chunks []Chunk) func() (Chunk, error) {
	i := 0
	return func() (Chunk, error) {
		if i == len(chunks) {
			return Chunk{}, io.EOF
		}
		i++
		return chunks[i-1], nil
	}
}

func TestFileRoundTripStreaming(t *testing.T) {
	key := bytes.Repeat([]byte{1}, 32)
	pt := make([]byte, 100)
	_, _ = rand.Read(pt)
	h, chunks := newTestFile(t, key, pt, 16)
	if len(chunks) != 7 || !chunks[6].IsLast || len(chunks[6].Ciphertext) != 4+TagSize {
		t.Fatalf("chunks: %d", len(chunks))
	}
	var out bytes.Buffer
	next, err := DecryptFile(key, "family", h, 0, source(chunks), &out)
	if err != nil || next != 7 || !bytes.Equal(out.Bytes(), pt) {
		t.Fatalf("decrypt: next=%d err=%v", next, err)
	}
	m, err := DecryptFileMeta(key, "family", h)
	if err != nil || m != (FileMeta{"отчёт.pdf", "application/pdf", 1767225600123}) {
		t.Fatalf("meta %+v %v", m, err)
	}
}

func TestFileResume(t *testing.T) {
	key := bytes.Repeat([]byte{2}, 32)
	pt := []byte(strings.Repeat("0123456789", 10))
	h, chunks := newTestFile(t, key, pt, 16)

	// First attempt: the transport breaks after 3 chunks.
	var tmp bytes.Buffer
	next, err := DecryptFile(key, "family", h, 0, source(chunks[:3]), &tmp)
	if !errors.Is(err, ErrTruncated) || next != 3 || tmp.Len() != 48 {
		t.Fatalf("truncated: next=%d err=%v len=%d", next, err, tmp.Len())
	}
	from := ResumeChunk(h, uint64(tmp.Len()))
	if from != 3 {
		t.Fatalf("ResumeChunk = %d", from)
	}
	tmp.Truncate(int(from) * int(h.ChunkSize))
	next, err = DecryptFile(key, "family", h, from, source(chunks[from:]), &tmp)
	if err != nil || next != h.ChunkCount || !bytes.Equal(tmp.Bytes(), pt) {
		t.Fatalf("resume: next=%d err=%v", next, err)
	}
	// A partially written chunk is discarded by ResumeChunk.
	if ResumeChunk(h, 50) != 3 || ResumeChunk(h, 1<<40) != h.ChunkCount-1 {
		t.Fatal("ResumeChunk rounding")
	}
	// Resume must start exactly at from_chunk.
	if _, err := DecryptFile(key, "family", h, 3, source(chunks[2:]), io.Discard); !errors.Is(err, ErrChunkSequence) {
		t.Fatalf("wrong start accepted: %v", err)
	}
	if _, err := DecryptFile(key, "family", h, h.ChunkCount, source(nil), io.Discard); !errors.Is(err, ErrMalformed) {
		t.Fatalf("from_chunk == chunk_count: %v", err)
	}
}

func TestFileDecryptFailures(t *testing.T) {
	key := bytes.Repeat([]byte{3}, 32)
	pt := []byte(strings.Repeat("x", 40))
	h, chunks := newTestFile(t, key, pt, 16)
	cp := func() []Chunk {
		out := make([]Chunk, len(chunks))
		for i, c := range chunks {
			out[i] = Chunk{c.Index, c.IsLast, append([]byte(nil), c.Ciphertext...)}
		}
		return out
	}
	c := cp()
	c[1].Ciphertext[0] ^= 1
	var out bytes.Buffer
	next, err := DecryptFile(key, "family", h, 0, source(c), &out)
	if !errors.Is(err, ErrAuth) || next != 1 || out.Len() != 16 {
		t.Fatalf("tamper: next=%d err=%v written=%d", next, err, out.Len())
	}
	if _, err := DecryptFile(key, "family", h, 0, source(append(cp(), chunks[2])), io.Discard); !errors.Is(err, ErrChunkSequence) {
		t.Fatalf("extra chunk: %v", err)
	}
	if _, err := DecryptFile(key, "work", h, 0, source(cp()), io.Discard); !errors.Is(err, ErrAuth) {
		t.Fatalf("namespace: %v", err)
	}
	// Domain separation: the same parameters encrypted as a clip do not open as a file.
	ch := ClipHeader{ClipID: h.FileID, Epoch: h.Epoch, SenderDeviceID: h.SenderDeviceID, Kind: ClipKindText, Mime: MimeText,
		PlaintextSize: h.PlaintextSize, ChunkSize: h.ChunkSize, ChunkCount: h.ChunkCount, NoncePrefix: h.NoncePrefix,
		CreatedAtSeconds: h.CreatedAtSeconds, CreatedAtNanos: h.CreatedAtNanos}
	clipChunks, err := EncryptClip(key, "family", ch, pt)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := DecryptFile(key, "family", h, 0, source(clipChunks), io.Discard); !errors.Is(err, ErrAuth) {
		t.Fatalf("clip chunks accepted as file: %v", err)
	}
}

func TestFileMetaBinding(t *testing.T) {
	key := bytes.Repeat([]byte{4}, 32)
	h, _ := newTestFile(t, key, []byte("abc"), 16)
	h2, _ := newTestFile(t, key, []byte("abc"), 16)
	h2.FileID = testFileID2
	// Meta moved to another file header.
	moved := h2
	moved.MetaNonce, moved.EncryptedMeta = h.MetaNonce, h.EncryptedMeta
	if _, err := DecryptFileMeta(key, "family", moved); !errors.Is(err, ErrAuth) {
		t.Fatalf("moved meta: %v", err)
	}
	bad := h
	bad.EncryptedMeta = append([]byte(nil), h.EncryptedMeta...)
	bad.EncryptedMeta[0] ^= 1
	if _, err := DecryptFileMeta(key, "family", bad); !errors.Is(err, ErrAuth) {
		t.Fatalf("tampered meta: %v", err)
	}
	bad = h
	bad.MetaNonce = h.MetaNonce[:11]
	if _, err := DecryptFileMeta(key, "family", bad); !errors.Is(err, ErrMalformed) {
		t.Fatalf("short nonce: %v", err)
	}
	// Chunk AAD (37 bytes) and meta AAD (40 bytes) never coincide.
	aad := FileAADBase("family", h)
	if len(FileMetaAAD(aad)) != 40 || len(ChunkAAD(aad, 0, true)) != 37 {
		t.Fatal("aad lengths")
	}
	if bytes.Equal(CanonicalFileHeader("family", h)[:18], CanonicalHeader("family", ClipHeader{})[:18]) {
		t.Fatal("no domain separation")
	}
}

func TestFileMetaEncoding(t *testing.T) {
	enc, err := EncodeFileMeta(FileMeta{"a", "", 0})
	if err != nil || len(enc) != 17 {
		t.Fatalf("%x %v", enc, err)
	}
	for name, m := range map[string]FileMeta{
		"empty name":     {"", "x/y", 0},
		"long name":      {strings.Repeat("a", MaxFileNameBytes+1), "", 0},
		"invalid utf8":   {"a\xffb", "", 0},
		"long mime":      {"a", strings.Repeat("m", MaxFileMimeBytes+1), 0},
		"mime non-ascii": {"a", "text/плохо", 0},
	} {
		if _, err := EncodeFileMeta(m); !errors.Is(err, ErrMalformed) {
			t.Errorf("%s accepted", name)
		}
	}
	good, _ := EncodeFileMeta(FileMeta{"x.txt", "text/plain", 5})
	for name, b := range map[string][]byte{
		"trailing byte": append(append([]byte(nil), good...), 0),
		"short mtime":   good[:len(good)-1],
		"name overrun":  {0, 0, 0, 9, 'a'},
		"empty":         {},
	} {
		if _, err := DecodeFileMeta(b); !errors.Is(err, ErrMalformed) {
			t.Errorf("%s decoded", name)
		}
	}
	if m, err := DecodeFileMeta(good); err != nil || m != (FileMeta{"x.txt", "text/plain", 5}) {
		t.Fatalf("%+v %v", m, err)
	}
}

func TestEncryptFileShortReader(t *testing.T) {
	key := bytes.Repeat([]byte{5}, 32)
	h, _ := NewFileHeader(rand.Reader, testFileID, 1, testDev, 10, 4, 0, 0)
	err := EncryptFile(key, "family", h, strings.NewReader("short"), func(Chunk) error { return nil })
	if !errors.Is(err, ErrMalformed) {
		t.Fatalf("short reader: %v", err)
	}
}

func TestSanitizeFileName(t *testing.T) {
	long := strings.Repeat("я", 200) // 400 bytes
	for _, c := range []struct{ in, want string }{
		{"report.pdf", "report.pdf"},
		{"../../etc/passwd", ".._.._etc_passwd"},
		{`C:\Windows\system32`, "C__Windows_system32"},
		{"a<b>c:d\"e|f?g*h", "a_b_c_d_e_f_g_h"},
		{"tab\there\x00nul\x7f", "tab_here_nul_"},
		{"evil\u202Etxt.exe", "evil_txt.exe"},
		{"  spaced name .  ", "spaced name"},
		{"...", "file"},
		{"", "file"},
		{"CON", "_CON"},
		{"con.txt", "_con.txt"},
		{"Lpt9.tar.gz", "_Lpt9.tar.gz"},
		{"NUL .txt", "_NUL .txt"},
		{"console.txt", "console.txt"},
		{"COM10", "COM10"},
		{".bashrc", ".bashrc"},
		{long + ".jpeg", strings.Repeat("я", 125) + ".jpeg"},
		{long, strings.Repeat("я", 127)},
		{strings.Repeat("a", 300) + ".verylongextension", strings.Repeat("a", 255)},
	} {
		got := SanitizeFileName(c.in)
		if got != c.want {
			t.Errorf("SanitizeFileName(%q) = %q, want %q", c.in, got, c.want)
		}
		if len(got) > MaxSavedFileNameBytes {
			t.Errorf("%q too long", got)
		}
	}
}

func TestFileNameWithSuffix(t *testing.T) {
	for _, c := range []struct {
		in   string
		n    int
		want string
	}{
		{"report.pdf", 1, "report (1).pdf"},
		{"archive.tar.gz", 2, "archive.tar (2).gz"},
		{".bashrc", 1, ".bashrc (1)"},
		{"README", 12, "README (12)"},
		{strings.Repeat("я", 125) + ".jpeg", 1, strings.Repeat("я", 123) + " (1).jpeg"},
	} {
		if got := FileNameWithSuffix(c.in, c.n); got != c.want {
			t.Errorf("FileNameWithSuffix(%q, %d) = %q, want %q", c.in, c.n, got, c.want)
		}
	}
}
