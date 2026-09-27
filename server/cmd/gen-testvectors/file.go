package main

import (
	"bytes"
	"crypto/aes"
	"crypto/cipher"
	"errors"
	"fmt"
	"io"
	"strings"

	"buffer/server/pkg/e2e"
)

const (
	fileID1 = "01923f70-5555-7666-8777-888899990000"
	fileID2 = "01923f71-abcd-7ef0-8123-456789abcdef"
)

type fileHeaderJSON struct {
	FileID           string `json:"file_id"`
	Epoch            uint32 `json:"epoch"`
	SenderDeviceID   string `json:"sender_device_id"`
	PlaintextSize    uint64 `json:"plaintext_size"`
	ChunkSize        uint32 `json:"chunk_size"`
	ChunkCount       uint32 `json:"chunk_count"`
	NoncePrefixHex   string `json:"nonce_prefix_hex"`
	CreatedAtSeconds int64  `json:"created_at_seconds"`
	CreatedAtNanos   int32  `json:"created_at_nanos"`
	MetaNonceHex     string `json:"meta_nonce_hex"`
	EncryptedMetaHex string `json:"encrypted_meta_hex"`
}

func fhj(h e2e.FileHeader) fileHeaderJSON {
	return fileHeaderJSON{h.FileID, h.Epoch, h.SenderDeviceID, h.PlaintextSize, h.ChunkSize, h.ChunkCount,
		hx(h.NoncePrefix), h.CreatedAtSeconds, h.CreatedAtNanos, hx(h.MetaNonce), hx(h.EncryptedMeta)}
}

type fileMetaJSON struct {
	Name    string `json:"name"`
	Mime    string `json:"mime"`
	MtimeMs uint64 `json:"mtime_ms"`
}

type fileVector struct {
	Name               string         `json:"name"`
	Description        string         `json:"description,omitempty"`
	KeyHex             string         `json:"key_hex"`
	Namespace          string         `json:"namespace"`
	Header             fileHeaderJSON `json:"header"`
	Meta               *fileMetaJSON  `json:"meta,omitempty"`
	MetaPlaintextHex   string         `json:"meta_plaintext_hex,omitempty"`
	MetaAADHex         string         `json:"meta_aad_hex,omitempty"`
	PlaintextHex       string         `json:"plaintext_hex,omitempty"`
	CanonicalHeaderHex string         `json:"canonical_header_hex,omitempty"`
	AADBaseHex         string         `json:"aad_base_hex,omitempty"`
	FromChunk          uint32         `json:"from_chunk"`
	ResumePlaintextHex string         `json:"resume_plaintext_hex,omitempty"`
	Chunks             []chunkJSON    `json:"chunks"`
	Target             string         `json:"target,omitempty"`
	Error              string         `json:"error,omitempty"`
}

type metaDecodeInvalid struct {
	Name             string `json:"name"`
	MetaPlaintextHex string `json:"meta_plaintext_hex"`
}

type sanitizeCase struct {
	Input  string `json:"input"`
	Output string `json:"output"`
}

type collisionCase struct {
	Input  string `json:"input"`
	N      int    `json:"n"`
	Output string `json:"output"`
}

type fileFile struct {
	fileHeader
	Vectors           []fileVector        `json:"vectors"`
	Negative          []fileVector        `json:"negative"`
	MetaDecodeInvalid []metaDecodeInvalid `json:"meta_decode_invalid"`
	Sanitize          []sanitizeCase      `json:"sanitize"`
	Collision         []collisionCase     `json:"collision"`
}

func srcOf(chunks []e2e.Chunk) func() (e2e.Chunk, error) {
	i := 0
	return func() (e2e.Chunk, error) {
		if i == len(chunks) {
			return e2e.Chunk{}, io.EOF
		}
		i++
		return chunks[i-1], nil
	}
}

func chunkList(h e2e.FileHeader, aad []byte, chunks []e2e.Chunk, full bool) []chunkJSON {
	var out []chunkJSON
	for _, ch := range chunks {
		c := chunkJSON{Index: ch.Index, IsLast: ch.IsLast, CiphertextHex: hx(ch.Ciphertext)}
		if full {
			c.NonceHex = hx(e2e.ChunkNonce(h.NoncePrefix, ch.Index))
			c.AADHex = hx(e2e.ChunkAAD(aad, ch.Index, ch.IsLast))
		}
		out = append(out, c)
	}
	return out
}

func genFile() (any, error) {
	f := fileFile{fileHeader: fileHeader{
		Description: "File feed encryption: STREAM AES-256-GCM like clips but with the \"buffer/v1/file\" canonical header, " +
			"plus encrypted meta (name, mime, mtime). Vectors use tiny chunk sizes (clients use 1048576). from_chunk/resume_plaintext_hex: " +
			"decrypting chunks[from_chunk:] starting at from_chunk MUST yield resume_plaintext_hex. Negative vectors MUST fail; target " +
			"\"content\" = DecryptFile over chunks starting at from_chunk, \"meta\" = DecryptFileMeta; error class advisory " +
			"(\"auth\", \"sequence\", \"malformed\"). meta_decode_invalid: meta plaintexts that MUST be rejected by the decoder. " +
			"sanitize/collision: SanitizeFileName and FileNameWithSuffix input -> output.",
		Spec: "spec/crypto.md §13",
	}}
	key := fixed("file_key/1", 32)
	pdf := append([]byte("%PDF-1.7\n"), fixed("pdf_body", 50)...)
	type fcase struct {
		name, desc string
		ns, id     string
		epoch      uint32
		pt         []byte
		chunk      uint32
		sec        int64
		nanos      int32
		meta       e2e.FileMeta
		from       uint32
		label      string
	}
	cases := []fcase{
		{"pdf_multi_chunk", "binary file, 16-byte chunks, Cyrillic name; resume from chunk 2", nsFamily, fileID1, 3, pdf, 16, fixedSecond, 123456789,
			e2e.FileMeta{Name: "Договор аренды (финал).pdf", Mime: "application/pdf", MtimeMs: 1767225600123}, 2, "1"},
		{"text_exact_multiple", "plaintext exactly 2 chunks; resume from the last chunk", "work", fileID2, 1, []byte("0123456789abcdef0123456789ABCDEF"), 16, fixedSecond + 60, 0,
			e2e.FileMeta{Name: "notes.txt", Mime: "text/plain", MtimeMs: 0}, 1, "2"},
		{"empty_file", "empty file: one empty chunk (allowed for files)", nsFamily, fileID1, 7, []byte{}, e2e.DefaultChunkSize, fixedSecond, 1,
			e2e.FileMeta{Name: ".gitkeep", Mime: "application/octet-stream", MtimeMs: 1}, 0, "3"},
		{"single_chunk_default_size", "short file with the production chunk size, empty mime, emoji name", nsFamily, fileID2, 42, []byte("hello, file"), e2e.DefaultChunkSize, -1, 999999999,
			e2e.FileMeta{Name: "🚀 launch", Mime: "", MtimeMs: 4102444800000}, 0, "4"},
	}
	headers := map[string]e2e.FileHeader{}
	chunkMap := map[string][]e2e.Chunk{}
	for _, c := range cases {
		h, err := e2e.NewFileHeader(bytes.NewReader(fixed("file_nonce_prefix/"+c.label, 8)), c.id, c.epoch, devA, uint64(len(c.pt)), c.chunk, c.sec, c.nanos)
		if err != nil {
			return nil, err
		}
		if err := e2e.EncryptFileMeta(bytes.NewReader(fixed("file_meta_nonce/"+c.label, 12)), key, c.ns, &h, c.meta); err != nil {
			return nil, err
		}
		var chunks []e2e.Chunk
		if err := e2e.EncryptFile(key, c.ns, h, bytes.NewReader(c.pt), func(ch e2e.Chunk) error {
			chunks = append(chunks, ch)
			return nil
		}); err != nil {
			return nil, err
		}
		// Self-checks: full decrypt, resume, meta.
		var out bytes.Buffer
		if _, err := e2e.DecryptFile(key, c.ns, h, 0, srcOf(chunks), &out); err != nil || !bytes.Equal(out.Bytes(), c.pt) {
			return nil, fmt.Errorf("%s: roundtrip: %v", c.name, err)
		}
		var tail bytes.Buffer
		if _, err := e2e.DecryptFile(key, c.ns, h, c.from, srcOf(chunks[c.from:]), &tail); err != nil {
			return nil, fmt.Errorf("%s: resume: %v", c.name, err)
		}
		if m, err := e2e.DecryptFileMeta(key, c.ns, h); err != nil || m != c.meta {
			return nil, fmt.Errorf("%s: meta: %v", c.name, err)
		}
		metaPT, err := e2e.EncodeFileMeta(c.meta)
		if err != nil {
			return nil, err
		}
		headers[c.name], chunkMap[c.name] = h, chunks
		aad := e2e.FileAADBase(c.ns, h)
		f.Vectors = append(f.Vectors, fileVector{
			Name: c.name, Description: c.desc, KeyHex: hx(key), Namespace: c.ns, Header: fhj(h),
			Meta:             &fileMetaJSON{c.meta.Name, c.meta.Mime, c.meta.MtimeMs},
			MetaPlaintextHex: hx(metaPT), MetaAADHex: hx(e2e.FileMetaAAD(aad)),
			PlaintextHex: hx(c.pt), CanonicalHeaderHex: hx(e2e.CanonicalFileHeader(c.ns, h)), AADBaseHex: hx(aad),
			FromChunk: c.from, ResumePlaintextHex: hx(tail.Bytes()),
			Chunks: chunkList(h, aad, chunks, true),
		})
	}

	if err := fileNegatives(&f, key, headers["pdf_multi_chunk"], chunkMap["pdf_multi_chunk"], headers["text_exact_multiple"]); err != nil {
		return nil, err
	}

	good, _ := e2e.EncodeFileMeta(e2e.FileMeta{Name: "a.txt", Mime: "text/plain", MtimeMs: 5})
	for _, c := range []struct {
		name string
		pt   []byte
	}{
		{"empty", nil},
		{"trailing_byte", append(append([]byte(nil), good...), 0)},
		{"short_mtime", good[:len(good)-1]},
		{"name_length_overrun", []byte{0, 0, 0, 9, 'a'}},
		{"empty_name", append([]byte{0, 0, 0, 0, 0, 0, 0, 0}, make([]byte, 8)...)},
		{"invalid_utf8_name", append([]byte{0, 0, 0, 2, 0xc3, 0x28, 0, 0, 0, 0}, make([]byte, 8)...)},
		{"non_ascii_mime", append([]byte{0, 0, 0, 1, 'a', 0, 0, 0, 2, 0xd0, 0xaf}, make([]byte, 8)...)},
		{"control_char_mime", append([]byte{0, 0, 0, 1, 'a', 0, 0, 0, 1, '\n'}, make([]byte, 8)...)},
	} {
		if _, err := e2e.DecodeFileMeta(c.pt); !errors.Is(err, e2e.ErrMalformed) {
			return nil, fmt.Errorf("meta_decode_invalid %s decoded", c.name)
		}
		f.MetaDecodeInvalid = append(f.MetaDecodeInvalid, metaDecodeInvalid{c.name, hx(c.pt)})
	}

	long := strings.Repeat("я", 200)
	for _, in := range []string{
		"report.pdf", "Договор аренды (финал).pdf", "../../etc/passwd", `C:\Windows\system32\cmd.exe`,
		`a<b>c:d"e|f?g*h`, "tab\there\x00nul\x7f\u0085", "evil\u202Etxt.exe", "\u2066x\u2069\u200e\u200f.txt",
		"  spaced name .  ", "trailing dots...", "...", ".", "..", "", " ", "\ufffd.bin",
		"CON", "con.txt", "Lpt9.tar.gz", "NUL .txt", "aux", "com0", "console.txt", "COM10", "CON_", ".bashrc",
		"日本語のファイル名.docx", "e\u0301clair.png", long + ".jpeg", long, strings.Repeat("a", 300) + ".verylongextension",
		strings.Repeat("b", 254) + "🚀", strings.Repeat(".", 300) + ".txt",
	} {
		f.Sanitize = append(f.Sanitize, sanitizeCase{in, e2e.SanitizeFileName(in)})
	}
	for _, c := range []struct {
		in string
		n  int
	}{
		{"report.pdf", 1}, {"archive.tar.gz", 2}, {".bashrc", 1}, {"README", 12},
		{"photo.verylongextension12345", 3}, {strings.Repeat("я", 125) + ".jpeg", 1}, {strings.Repeat("x", 255), 100},
	} {
		f.Collision = append(f.Collision, collisionCase{c.in, c.n, e2e.FileNameWithSuffix(c.in, c.n)})
	}
	return f, nil
}

func fileNegatives(f *fileFile, key []byte, baseH e2e.FileHeader, baseC []e2e.Chunk, otherH e2e.FileHeader) error {
	cp := func() []e2e.Chunk {
		out := make([]e2e.Chunk, len(baseC))
		for i, c := range baseC {
			out[i] = e2e.Chunk{Index: c.Index, IsLast: c.IsLast, Ciphertext: append([]byte(nil), c.Ciphertext...)}
		}
		return out
	}
	var errs []error
	content := func(name, desc, errClass, ns string, h e2e.FileHeader, k []byte, from uint32, chunks []e2e.Chunk) {
		if _, err := e2e.DecryptFile(k, ns, h, from, srcOf(chunks), io.Discard); err == nil {
			errs = append(errs, fmt.Errorf("negative file %q decrypted", name))
			return
		}
		f.Negative = append(f.Negative, fileVector{Name: name, Description: desc, KeyHex: hx(k), Namespace: ns,
			Header: fhj(h), FromChunk: from, Chunks: chunkList(h, nil, chunks, false), Target: "content", Error: errClass})
	}
	meta := func(name, desc, errClass, ns string, h e2e.FileHeader, k []byte) {
		if _, err := e2e.DecryptFileMeta(k, ns, h); err == nil {
			errs = append(errs, fmt.Errorf("negative meta %q decrypted", name))
			return
		}
		f.Negative = append(f.Negative, fileVector{Name: name, Description: desc, KeyHex: hx(k), Namespace: ns,
			Header: fhj(h), Chunks: []chunkJSON{}, Target: "meta", Error: errClass})
	}

	c := cp()
	c[1].Ciphertext[0] ^= 1
	content("tampered_chunk", "one ciphertext bit flipped in chunk 1", "auth", nsFamily, baseH, key, 0, c)
	content("truncated_stream", "last chunk missing (a resumable client resumes; it MUST NOT commit)", "sequence", nsFamily, baseH, key, 0, cp()[:len(baseC)-1])
	content("extra_chunk", "last chunk duplicated at the end", "sequence", nsFamily, baseH, key, 0, append(cp(), baseC[len(baseC)-1]))
	content("resume_wrong_start", "from_chunk 2 but the stream starts with chunk 1", "sequence", nsFamily, baseH, key, 2, cp()[1:])
	content("resume_from_past_end", "from_chunk == chunk_count", "malformed", nsFamily, baseH, key, baseH.ChunkCount, nil)
	content("wrong_namespace", "decrypted under another namespace name", "auth", "work", baseH, key, 0, cp())
	h := baseH
	h.SenderDeviceID = devB
	content("header_sender_changed", "header sender_device_id altered", "auth", nsFamily, h, key, 0, cp())
	h = baseH
	h.FileID = fileID2
	content("header_file_id_changed", "header file_id altered", "auth", nsFamily, h, key, 0, cp())
	content("wrong_key", "decrypted with a different K_ns", "auth", nsFamily, baseH, fixed("file_key/2", 32), 0, cp())

	// Domain separation: the same parameters and plaintext sealed as a clip.
	ch := e2e.ClipHeader{ClipID: baseH.FileID, Epoch: baseH.Epoch, SenderDeviceID: baseH.SenderDeviceID, Kind: e2e.ClipKindImage,
		Mime: "image/png", PlaintextSize: baseH.PlaintextSize, ChunkSize: baseH.ChunkSize, ChunkCount: baseH.ChunkCount,
		NoncePrefix: baseH.NoncePrefix, CreatedAtSeconds: baseH.CreatedAtSeconds, CreatedAtNanos: baseH.CreatedAtNanos}
	pt := make([]byte, baseH.PlaintextSize)
	clipChunks, err := e2e.EncryptClip(key, nsFamily, ch, pt)
	if err != nil {
		return err
	}
	content("clip_chunks_as_file", "chunks produced by clip encryption (label buffer/v1/clip) with identical parameters", "auth", nsFamily, baseH, key, 0, clipChunks)

	h = baseH
	h.EncryptedMeta = append([]byte(nil), baseH.EncryptedMeta...)
	h.EncryptedMeta[3] ^= 1
	meta("meta_tampered", "encrypted_meta bit flipped", "auth", nsFamily, h, key)
	h = otherH
	h.MetaNonce, h.EncryptedMeta = baseH.MetaNonce, baseH.EncryptedMeta
	meta("meta_moved_to_other_file", "encrypted meta of pdf_multi_chunk attached to another header", "auth", nsFamily, h, key)
	h = baseH
	h.MetaNonce = baseH.MetaNonce[:11]
	meta("meta_nonce_short", "meta_nonce 11 bytes", "malformed", nsFamily, h, key)
	h = baseH
	h.ChunkSize++
	meta("meta_header_chunk_size_changed", "chunk_size altered (breaks aad_base of the meta)", "auth", nsFamily, h, key)

	// Authentic ciphertext whose plaintext violates the meta encoding.
	h = baseH
	h.MetaNonce = fixed("file_meta_nonce/bad", 12)
	bad := append([]byte{0, 0, 0, 2, 0xc3, 0x28, 0, 0, 0, 0}, make([]byte, 8)...)
	blk, _ := aes.NewCipher(key)
	gcm, _ := cipher.NewGCM(blk)
	h.EncryptedMeta = gcm.Seal(nil, h.MetaNonce, bad, e2e.FileMetaAAD(e2e.FileAADBase(nsFamily, h)))
	meta("meta_invalid_utf8_authentic", "authentic encrypted_meta whose name is invalid UTF-8", "malformed", nsFamily, h, key)

	return errors.Join(errs...)
}
