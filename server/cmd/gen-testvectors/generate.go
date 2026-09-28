package main

import (
	"bytes"
	"crypto/ecdh"
	"crypto/sha256"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"

	"buffer/server/pkg/e2e"
)

// ---- deterministic "randomness" -------------------------------------------

// fixed returns n deterministic bytes: SHA-256("buffer/testvectors/" || label
// || u32(counter)) blocks concatenated. Recorded in the vectors as plain hex.
func fixed(label string, n int) []byte {
	var out []byte
	for i := uint32(0); len(out) < n; i++ {
		h := sha256.New()
		h.Write([]byte("buffer/testvectors/" + label))
		_ = binary.Write(h, binary.BigEndian, i)
		out = h.Sum(out)
	}
	return out[:n]
}

func hx(b []byte) string { return hex.EncodeToString(b) }

// Fixed identifiers (canonical lowercase UUIDv7 strings).
const (
	nsFamily    = "family"
	devA        = "01923f4e-6b7a-7c3d-8e9f-0a1b2c3d4e5f"
	devB        = "01923f4f-1111-7222-8333-444455556666"
	devC        = "01923f50-0000-7000-8000-000000000001"
	clipID1     = "01923f60-aaaa-7bbb-8ccc-dddddddddddd"
	clipID2     = "01923f61-1234-7567-89ab-cdef01234567"
	fixedSecond = int64(1767225600) // 2026-01-01T00:00:00Z
)

// ---- JSON shapes ----------------------------------------------------------

type fileHeader struct {
	Description string `json:"description"`
	Spec        string `json:"spec"`
}

type argonJSON struct {
	MemoryKiB   uint32 `json:"memory_kib"`
	Iterations  uint32 `json:"iterations"`
	Parallelism uint32 `json:"parallelism"`
}

func aj(p e2e.Argon2Params) argonJSON { return argonJSON(p) }

type passwordVector struct {
	Name           string    `json:"name"`
	Password       string    `json:"password"`
	PasswordNFCHex string    `json:"password_nfc_utf8_hex"`
	SaltHex        string    `json:"salt_hex"`
	Argon2         argonJSON `json:"argon2"`
	Slow           bool      `json:"slow"`
	MasterHex      string    `json:"master_hex"`
	AuthSecretHex  string    `json:"auth_secret_hex"`
	ProofKeyHex    string    `json:"proof_key_hex"`
	VerifierHex    string    `json:"verifier_hex"`
	PasswordHash   string    `json:"password_hash"`
	PwvHex         string    `json:"pwv_hex"`
}

type passwordFile struct {
	fileHeader
	Vectors []passwordVector `json:"vectors"`
}

type hashValid struct {
	Name        string    `json:"name"`
	Input       string    `json:"input"`
	Argon2      argonJSON `json:"argon2"`
	SaltHex     string    `json:"salt_hex"`
	VerifierHex string    `json:"verifier_hex"`
	PwvHex      string    `json:"pwv_hex"`
}

type invalidInput struct {
	Name  string `json:"name"`
	Input string `json:"input"`
}

type hashParseFile struct {
	fileHeader
	Valid   []hashValid    `json:"valid"`
	Invalid []invalidInput `json:"invalid"`
}

type proofVector struct {
	Name         string `json:"name"`
	ProofKeyHex  string `json:"proof_key_hex"`
	Namespace    string `json:"namespace"`
	DeviceID     string `json:"device_id"`
	PublicKeyHex string `json:"public_key_hex"`
	InputHex     string `json:"input_hex,omitempty"`
	ProofHex     string `json:"proof_hex"`
	Valid        bool   `json:"valid"`
}

type proofFile struct {
	fileHeader
	Vectors  []proofVector `json:"vectors"`
	Negative []proofVector `json:"negative"`
}

type deviceFP struct {
	PublicKeyHex string `json:"public_key_hex"`
	SHA256Hex    string `json:"sha256_hex"`
	Fingerprint  string `json:"fingerprint"`
}

type certFP struct {
	DerHex    string `json:"der_hex"`
	SHA256Hex string `json:"sha256_hex"`
	Display   string `json:"display"`
}

type fingerprintFile struct {
	fileHeader
	Device      []deviceFP `json:"device"`
	Certificate []certFP   `json:"certificate"`
}

type envelopeVector struct {
	Name                string `json:"name"`
	Namespace           string `json:"namespace"`
	Epoch               uint32 `json:"epoch"`
	SenderDeviceID      string `json:"sender_device_id"`
	RecipientDeviceID   string `json:"recipient_device_id"`
	SenderPrivateHex    string `json:"sender_private_hex,omitempty"`
	SenderPublicHex     string `json:"sender_public_hex"`
	RecipientPrivateHex string `json:"recipient_private_hex"`
	RecipientPublicHex  string `json:"recipient_public_hex"`
	SharedSecretHex     string `json:"shared_secret_hex,omitempty"`
	KNsHex              string `json:"k_ns_hex,omitempty"`
	HKDFSaltHex         string `json:"hkdf_salt_hex"`
	NonceHex            string `json:"nonce_hex"`
	ContextHex          string `json:"context_hex,omitempty"`
	WrapKeyHex          string `json:"wrap_key_hex,omitempty"`
	CiphertextHex       string `json:"ciphertext_hex"`
	Error               string `json:"error,omitempty"`
}

type envelopeFile struct {
	fileHeader
	Vectors  []envelopeVector `json:"vectors"`
	Negative []envelopeVector `json:"negative"`
}

type headerJSON struct {
	ClipID           string `json:"clip_id"`
	Epoch            uint32 `json:"epoch"`
	SenderDeviceID   string `json:"sender_device_id"`
	Kind             uint32 `json:"kind"`
	Mime             string `json:"mime"`
	PlaintextSize    uint64 `json:"plaintext_size"`
	ChunkSize        uint32 `json:"chunk_size"`
	ChunkCount       uint32 `json:"chunk_count"`
	NoncePrefixHex   string `json:"nonce_prefix_hex"`
	CreatedAtSeconds int64  `json:"created_at_seconds"`
	CreatedAtNanos   int32  `json:"created_at_nanos"`
	// Contract v1.2; omitted when 0 so clip.json stays byte-identical.
	SensitiveTTLSeconds uint32 `json:"sensitive_ttl_seconds,omitempty"`
}

func hj(h e2e.ClipHeader) headerJSON {
	return headerJSON{h.ClipID, h.Epoch, h.SenderDeviceID, h.Kind, h.Mime, h.PlaintextSize,
		h.ChunkSize, h.ChunkCount, hx(h.NoncePrefix), h.CreatedAtSeconds, h.CreatedAtNanos, h.SensitiveTTLSeconds}
}

type chunkJSON struct {
	Index         uint32 `json:"index"`
	IsLast        bool   `json:"is_last"`
	NonceHex      string `json:"nonce_hex,omitempty"`
	AADHex        string `json:"aad_hex,omitempty"`
	CiphertextHex string `json:"ciphertext_hex"`
}

type clipVector struct {
	Name               string      `json:"name"`
	Description        string      `json:"description,omitempty"`
	KeyHex             string      `json:"key_hex"`
	Namespace          string      `json:"namespace"`
	Header             headerJSON  `json:"header"`
	PlaintextHex       string      `json:"plaintext_hex"`
	PlaintextUTF8      *string     `json:"plaintext_utf8,omitempty"`
	CanonicalHeaderHex string      `json:"canonical_header_hex,omitempty"`
	AADBaseHex         string      `json:"aad_base_hex,omitempty"`
	Chunks             []chunkJSON `json:"chunks"`
	Error              string      `json:"error,omitempty"`
}

type clipFile struct {
	fileHeader
	Vectors  []clipVector `json:"vectors"`
	Negative []clipVector `json:"negative"`
}

type linkValid struct {
	Input         string  `json:"input"`
	Host          string  `json:"host"`
	Port          uint16  `json:"port"`
	Namespace     string  `json:"namespace"`
	CertSHA256Hex *string `json:"cert_sha256_hex"`
	Address       string  `json:"address"`
	Canonical     string  `json:"canonical"`
}

type linkFile struct {
	fileHeader
	Valid   []linkValid    `json:"valid"`
	Invalid []invalidInput `json:"invalid"`
}

// ---- generation -----------------------------------------------------------

// Generate returns file name -> JSON content.
func Generate() (map[string][]byte, error) {
	gens := map[string]func() (any, error){
		"password.json":            genPassword,
		"password_hash_parse.json": genHashParse,
		"device_proof.json":        genProof,
		"fingerprint.json":         genFingerprint,
		"envelope.json":            genEnvelope,
		"clip.json":                genClip,
		"file.json":                genFile,
		"connect_link.json":        genLink,
		// contract v1.2
		"clip_sensitive.json":    genClipSensitive,
		"signing_key_proof.json": genSigningKeyProof,
		"clip_signature.json":    genClipSignature,
		"file_signature.json":    genFileSignature,
		"opaque.json":            genOpaque,
	}
	out := map[string][]byte{}
	for name, g := range gens {
		v, err := g()
		if err != nil {
			return nil, fmt.Errorf("%s: %w", name, err)
		}
		var buf bytes.Buffer
		enc := json.NewEncoder(&buf)
		enc.SetEscapeHTML(false)
		enc.SetIndent("", "  ")
		if err := enc.Encode(v); err != nil {
			return nil, fmt.Errorf("%s: %w", name, err)
		}
		out[name] = buf.Bytes()
	}
	return out, nil
}

var small = e2e.Argon2Params{MemoryKiB: 256, Iterations: 1, Parallelism: 1}

func passwordCase(name, pw string, salt []byte, p e2e.Argon2Params) (passwordVector, error) {
	master, err := e2e.DeriveMaster(pw, salt, p)
	if err != nil {
		return passwordVector{}, err
	}
	auth := e2e.AuthSecret(master)
	ph, err := e2e.HashPassword(pw, salt, p)
	if err != nil {
		return passwordVector{}, err
	}
	return passwordVector{
		Name: name, Password: pw, PasswordNFCHex: hx(e2e.NormalizePassword(pw)), SaltHex: hx(salt),
		Argon2: aj(p), Slow: p.MemoryKiB > 4096, MasterHex: hx(master), AuthSecretHex: hx(auth),
		ProofKeyHex: hx(e2e.ProofKey(master)), VerifierHex: hx(e2e.Verifier(auth)),
		PasswordHash: ph.String(), PwvHex: hx(e2e.PasswordVersion(ph.String())),
	}, nil
}

func genPassword() (any, error) {
	cases := []struct {
		name, pw string
		salt     []byte
		p        e2e.Argon2Params
	}{
		{"ascii_small", "coral-tiger-lamp-orbit-velvet", fixed("salt/1", 16), small},
		{"cyrillic_small", "пароль-Семья-2026", fixed("salt/2", 16), small},
		{"nfc_input_small", "caf\u00e9 cr\u00e8me", fixed("salt/3", 16), small},
		// Same text as nfc_input_small in decomposed form (NFD): MUST give identical results.
		{"nfd_input_small", "cafe\u0301 cre\u0300me", fixed("salt/3", 16), small},
		{"emoji_small", "🔑 key with spaces ", fixed("salt/4", 16), small},
		{"single_char_t2", "x", fixed("salt/5", 16), e2e.Argon2Params{MemoryKiB: 64, Iterations: 2, Parallelism: 1}},
		{"memory_not_multiple_of_4", "odd-memory", fixed("salt/6", 16), e2e.Argon2Params{MemoryKiB: 257, Iterations: 1, Parallelism: 1}},
		{"default_params", "coral-tiger-lamp-orbit-velvet", fixed("salt/7", 16), e2e.DefaultArgon2},
	}
	f := passwordFile{fileHeader: fileHeader{
		Description: "Argon2id master key, HKDF auth_secret/proof_key, verifier, password_hash string and pwv. " +
			"password is fed through Unicode NFC before UTF-8 encoding (see password_nfc_utf8_hex). " +
			"Vectors with slow=true use production parameters (64 MiB) and may be skipped in quick test runs.",
		Spec: "spec/crypto.md §3, §4",
	}}
	for _, c := range cases {
		v, err := passwordCase(c.name, c.pw, c.salt, c.p)
		if err != nil {
			return nil, err
		}
		f.Vectors = append(f.Vectors, v)
	}
	return f, nil
}

func genHashParse() (any, error) {
	f := hashParseFile{fileHeader: fileHeader{
		Description: "password_hash strings: valid ones must parse to the given fields (and re-format to exactly the input); invalid ones must be rejected.",
		Spec:        "spec/crypto.md §3.3",
	}}
	salt := fixed("salt/1", 16)
	ver := fixed("verifier/1", 32)
	for _, c := range []struct {
		name string
		p    e2e.Argon2Params
	}{
		{"defaults", e2e.DefaultArgon2},
		{"small", small},
		{"max_memory", e2e.Argon2Params{MemoryKiB: e2e.MaxArgon2MemoryKiB, Iterations: 1000, Parallelism: 1}},
	} {
		h := e2e.PasswordHash{Params: c.p, Salt: salt, Verifier: ver}
		s := h.String()
		if _, err := e2e.ParsePasswordHash(s); err != nil {
			return nil, err
		}
		f.Valid = append(f.Valid, hashValid{c.name, s, aj(c.p), hx(salt), hx(ver), hx(e2e.PasswordVersion(s))})
	}
	good := f.Valid[0].Input
	saltB64 := good[len("$buffer$v1$argon2id$m=65536,t=3,p=1$"):][:22]
	verB64 := good[len(good)-43:]
	// The last char of the 16-byte salt's base64 must have its low 4 bits zero;
	// flipping it to the next letter makes a non-canonical encoding.
	nonCanonSalt := saltB64[:21] + string(rune(saltB64[21])+1)
	invalid := []invalidInput{
		{"empty", ""},
		{"wrong_prefix", "$argon2id$v=19$m=65536,t=3,p=1$" + saltB64 + "$" + verB64},
		{"wrong_version", "$buffer$v2$argon2id$m=65536,t=3,p=1$" + saltB64 + "$" + verB64},
		{"wrong_algorithm", "$buffer$v1$argon2i$m=65536,t=3,p=1$" + saltB64 + "$" + verB64},
		{"param_order", "$buffer$v1$argon2id$t=3,m=65536,p=1$" + saltB64 + "$" + verB64},
		{"leading_zero", "$buffer$v1$argon2id$m=065536,t=3,p=1$" + saltB64 + "$" + verB64},
		{"parallelism_2", "$buffer$v1$argon2id$m=65536,t=3,p=2$" + saltB64 + "$" + verB64},
		{"memory_too_small", "$buffer$v1$argon2id$m=7,t=3,p=1$" + saltB64 + "$" + verB64},
		{"memory_too_large", "$buffer$v1$argon2id$m=4194305,t=3,p=1$" + saltB64 + "$" + verB64},
		{"memory_overflow_u32", "$buffer$v1$argon2id$m=4294967296,t=3,p=1$" + saltB64 + "$" + verB64},
		{"iterations_zero", "$buffer$v1$argon2id$m=65536,t=0,p=1$" + saltB64 + "$" + verB64},
		{"iterations_too_large", "$buffer$v1$argon2id$m=65536,t=1001,p=1$" + saltB64 + "$" + verB64},
		{"padded_base64", "$buffer$v1$argon2id$m=65536,t=3,p=1$" + saltB64 + "==$" + verB64},
		{"urlsafe_base64", "$buffer$v1$argon2id$m=65536,t=3,p=1$" + "-_" + saltB64[2:] + "$" + verB64},
		{"short_salt", "$buffer$v1$argon2id$m=65536,t=3,p=1$" + saltB64[:21] + "$" + verB64},
		{"short_verifier", "$buffer$v1$argon2id$m=65536,t=3,p=1$" + saltB64 + "$" + verB64[:42]},
		{"non_canonical_salt_bits", "$buffer$v1$argon2id$m=65536,t=3,p=1$" + nonCanonSalt + "$" + verB64},
		{"trailing_space", good + " "},
		{"trailing_dollar", good + "$"},
	}
	for _, c := range invalid {
		if _, err := e2e.ParsePasswordHash(c.Input); err == nil {
			return nil, fmt.Errorf("invalid case %q parsed", c.Name)
		}
	}
	f.Invalid = invalid
	return f, nil
}

func keyPair(label string) (*ecdh.PrivateKey, error) { return e2e.DeviceKeyFromBytes(fixed(label, 32)) }

func genProof() (any, error) {
	f := proofFile{fileHeader: fileHeader{
		Description: "device_proof = HMAC-SHA-256(proof_key, lp(\"buffer/v1/device\") || lp(ns) || lp(device_id) || lp(public_key)). " +
			"Negative vectors must verify as invalid.",
		Spec: "spec/crypto.md §2.1, §5",
	}}
	pk := fixed("proof_key/1", 32)
	a, err := keyPair("device/A")
	if err != nil {
		return nil, err
	}
	b, err := keyPair("device/B")
	if err != nil {
		return nil, err
	}
	add := func(name string, key []byte, ns, id string, pub []byte) {
		f.Vectors = append(f.Vectors, proofVector{name, hx(key), ns, id, hx(pub),
			hx(e2e.DeviceProofInput(ns, id, pub)), hx(e2e.DeviceProof(key, ns, id, pub)), true})
	}
	add("device_a", pk, nsFamily, devA, a.PublicKey().Bytes())
	add("device_b", pk, nsFamily, devB, b.PublicKey().Bytes())
	add("long_namespace", pk, "a.very-long_namespace.name-0123456789-0123456789-0123456789-xyz", devA, a.PublicKey().Bytes())
	good := f.Vectors[0]
	proof, _ := hex.DecodeString(good.ProofHex)
	flipped := append([]byte(nil), proof...)
	flipped[31] ^= 0x01
	neg := func(name string, key []byte, ns, id, pubHex string, pr []byte) {
		f.Negative = append(f.Negative, proofVector{Name: name, ProofKeyHex: hx(key), Namespace: ns, DeviceID: id,
			PublicKeyHex: pubHex, ProofHex: hx(pr), Valid: false})
	}
	neg("flipped_proof_bit", pk, nsFamily, devA, good.PublicKeyHex, flipped)
	neg("wrong_proof_key", fixed("proof_key/2", 32), nsFamily, devA, good.PublicKeyHex, proof)
	neg("other_namespace", pk, "work", devA, good.PublicKeyHex, proof)
	neg("other_device_id", pk, nsFamily, devB, good.PublicKeyHex, proof)
	neg("other_public_key", pk, nsFamily, devA, hx(b.PublicKey().Bytes()), proof)
	neg("truncated_proof", pk, nsFamily, devA, good.PublicKeyHex, proof[:31])
	neg("short_public_key", pk, nsFamily, devA, good.PublicKeyHex[:62], e2e.DeviceProof(pk, nsFamily, devA, a.PublicKey().Bytes()[:31]))
	// Without length prefixes these two would collide: ("ab","c") vs ("a","bc").
	neg("lp_boundary_shift", pk, "famil", "y"+devA, good.PublicKeyHex, e2e.DeviceProof(pk, "family", devA, a.PublicKey().Bytes()))
	for _, n := range f.Negative {
		pub, _ := hex.DecodeString(n.PublicKeyHex)
		pr, _ := hex.DecodeString(n.ProofHex)
		key, _ := hex.DecodeString(n.ProofKeyHex)
		if e2e.VerifyDeviceProof(key, n.Namespace, n.DeviceID, pub, pr) {
			return nil, fmt.Errorf("negative proof %q verifies", n.Name)
		}
	}
	return f, nil
}

func genFingerprint() (any, error) {
	f := fingerprintFile{fileHeader: fileHeader{
		Description: "device: base32(SHA-256(public_key)[0:10]) (RFC 4648 alphabet, no padding) in 4 groups of 4 joined by \" · \" (U+00B7). " +
			"certificate: SHA-256 of the leaf certificate DER, displayed as uppercase hex in 16 groups of 4 separated by spaces.",
		Spec: "spec/crypto.md §6.2, §9.3",
	}}
	for _, l := range []string{"device/A", "device/B", "device/C"} {
		k, err := keyPair(l)
		if err != nil {
			return nil, err
		}
		pub := k.PublicKey().Bytes()
		s := sha256.Sum256(pub)
		f.Device = append(f.Device, deviceFP{hx(pub), hx(s[:]), e2e.Fingerprint(pub)})
	}
	for _, l := range []string{"cert/1", "cert/2"} {
		der := fixed(l, 64)
		sum := e2e.CertFingerprint(der)
		f.Certificate = append(f.Certificate, certFP{hx(der), hx(sum), e2e.FormatCertFingerprint(sum)})
	}
	return f, nil
}

func genEnvelope() (any, error) {
	f := envelopeFile{fileHeader: fileHeader{
		Description: "K_ns wrapped with X25519 + HKDF-SHA-256 + AES-256-GCM. context_hex is both the HKDF info and the GCM AAD. " +
			"Negative vectors: unwrapping with the given recipient private key and sender public key MUST fail.",
		Spec: "spec/crypto.md §7",
	}}
	type ecase struct {
		name, ns       string
		epoch          uint32
		sLabel, rLabel string
		sID, rID       string
		k              []byte
		salt, nonce    []byte
	}
	cases := []ecase{
		{"a_to_b_epoch1", nsFamily, 1, "device/A", "device/B", devA, devB, fixed("k_ns/1", 32), fixed("env_salt/1", 32), fixed("env_nonce/1", 12)},
		{"b_to_c_epoch7", nsFamily, 7, "device/B", "device/C", devB, devC, fixed("k_ns/7", 32), fixed("env_salt/2", 32), fixed("env_nonce/2", 12)},
		{"self_envelope", "work", 4294967295, "device/A", "device/A", devA, devA, fixed("k_ns/max", 32), fixed("env_salt/3", 32), fixed("env_nonce/3", 12)},
	}
	for _, c := range cases {
		s, err := keyPair(c.sLabel)
		if err != nil {
			return nil, err
		}
		r, err := keyPair(c.rLabel)
		if err != nil {
			return nil, err
		}
		shared, err := s.ECDH(r.PublicKey())
		if err != nil {
			return nil, err
		}
		ctx := e2e.EnvelopeContext(c.ns, c.epoch, c.sID, c.rID, s.PublicKey().Bytes(), r.PublicKey().Bytes())
		env, err := e2e.WrapKeyWith(c.k, c.ns, c.epoch, c.sID, s, c.rID, r.PublicKey().Bytes(), c.salt, c.nonce)
		if err != nil {
			return nil, err
		}
		wk := hkdfForVector(shared, c.salt, ctx)
		f.Vectors = append(f.Vectors, envelopeVector{
			Name: c.name, Namespace: c.ns, Epoch: c.epoch, SenderDeviceID: c.sID, RecipientDeviceID: c.rID,
			SenderPrivateHex: hx(fixed(c.sLabel, 32)), SenderPublicHex: hx(s.PublicKey().Bytes()),
			RecipientPrivateHex: hx(fixed(c.rLabel, 32)), RecipientPublicHex: hx(r.PublicKey().Bytes()),
			SharedSecretHex: hx(shared), KNsHex: hx(c.k), HKDFSaltHex: hx(c.salt), NonceHex: hx(c.nonce),
			ContextHex: hx(ctx), WrapKeyHex: hx(wk), CiphertextHex: hx(env.Ciphertext),
		})
	}
	base := f.Vectors[0]
	mut := func(name string, fn func(v *envelopeVector)) {
		v := base
		v.Name = name
		v.SenderPrivateHex, v.SharedSecretHex, v.KNsHex, v.ContextHex, v.WrapKeyHex = "", "", "", "", ""
		v.Error = "auth"
		fn(&v)
		f.Negative = append(f.Negative, v)
	}
	flip := func(h string, i int) string {
		b, _ := hex.DecodeString(h)
		b[i] ^= 0x80
		return hx(b)
	}
	mut("ciphertext_bit_flip", func(v *envelopeVector) { v.CiphertextHex = flip(v.CiphertextHex, 3) })
	mut("tag_bit_flip", func(v *envelopeVector) { v.CiphertextHex = flip(v.CiphertextHex, 47) })
	mut("wrong_namespace", func(v *envelopeVector) { v.Namespace = "work" })
	mut("wrong_epoch", func(v *envelopeVector) { v.Epoch = 2 })
	mut("swapped_device_ids", func(v *envelopeVector) {
		v.SenderDeviceID, v.RecipientDeviceID = v.RecipientDeviceID, v.SenderDeviceID
	})
	mut("wrong_hkdf_salt", func(v *envelopeVector) { v.HKDFSaltHex = flip(v.HKDFSaltHex, 0) })
	mut("wrong_nonce", func(v *envelopeVector) { v.NonceHex = flip(v.NonceHex, 11) })
	mut("wrong_sender_public_key", func(v *envelopeVector) {
		c, _ := keyPair("device/C")
		v.SenderPublicHex = hx(c.PublicKey().Bytes())
	})
	mut("wrong_recipient_private_key", func(v *envelopeVector) {
		v.RecipientPrivateHex = hx(fixed("device/C", 32))
		c, _ := keyPair("device/C")
		v.RecipientPublicHex = hx(c.PublicKey().Bytes())
	})
	mut("truncated_ciphertext", func(v *envelopeVector) {
		v.CiphertextHex = v.CiphertextHex[:94]
		v.Error = "malformed"
	})
	mut("low_order_sender_public_key", func(v *envelopeVector) {
		v.SenderPublicHex = hx(make([]byte, 32)) // all-zero shared secret
		v.Error = "malformed"
	})
	for _, n := range f.Negative {
		if err := checkEnvelopeFails(n); err != nil {
			return nil, fmt.Errorf("%s: %w", n.Name, err)
		}
	}
	return f, nil
}

func hkdfForVector(shared, salt, ctx []byte) []byte {
	// Recompute independently of WrapKeyWith through the exported pieces.
	k, err := e2e.HKDF32(shared, salt, ctx)
	if err != nil {
		panic(err)
	}
	return k
}

func unhex(s string) []byte {
	b, err := hex.DecodeString(s)
	if err != nil {
		panic(err)
	}
	return b
}

func checkEnvelopeFails(v envelopeVector) error {
	r, err := e2e.DeviceKeyFromBytes(unhex(v.RecipientPrivateHex))
	if err != nil {
		return err
	}
	_, err = e2e.UnwrapKey(e2e.Envelope{Epoch: v.Epoch, SenderDeviceID: v.SenderDeviceID, RecipientDeviceID: v.RecipientDeviceID,
		HKDFSalt: unhex(v.HKDFSaltHex), Nonce: unhex(v.NonceHex), Ciphertext: unhex(v.CiphertextHex)}, v.Namespace, r, unhex(v.SenderPublicHex))
	switch {
	case err == nil:
		return errors.New("unwrap succeeded")
	case v.Error == "auth" && !errors.Is(err, e2e.ErrAuth):
		return fmt.Errorf("expected auth error, got %v", err)
	case v.Error == "malformed" && !errors.Is(err, e2e.ErrMalformed):
		return fmt.Errorf("expected malformed error, got %v", err)
	}
	return nil
}

func genClip() (any, error) {
	f := clipFile{fileHeader: fileHeader{
		Description: "Clip STREAM encryption with AES-256-GCM. Vectors use tiny chunk sizes (clients use 1048576). " +
			"Negative vectors: decrypting the given chunk list with the given header MUST fail; error is the expected class " +
			"(\"auth\" = AEAD tag mismatch, \"sequence\" = index/is_last/length/count violation detected before or instead of AEAD, " +
			"\"malformed\" = header rejected); implementations MAY report a different class as long as they fail.",
		Spec: "spec/crypto.md §8",
	}}
	key := fixed("clip_key/1", 32)
	text := "Привет! Вот адрес на завтра: ул. Садовая, 14 🚀"
	png := append([]byte{0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n'}, fixed("png_body", 42)...)
	type ccase struct {
		name, desc string
		ns         string
		id         string
		epoch      uint32
		kind       uint32
		mime       string
		pt         []byte
		isText     bool
		chunk      uint32
		sec        int64
		nanos      int32
		prefix     string
	}
	cases := []ccase{
		{"text_multi_chunk", "UTF-8 text, 16-byte chunks, last chunk partial", nsFamily, clipID1, 3, e2e.ClipKindText, e2e.MimeText, []byte(text), true, 16, fixedSecond, 123456789, "nonce_prefix/1"},
		{"image_png_multi_chunk", "binary PNG-like bytes, 16-byte chunks", nsFamily, clipID2, 3, e2e.ClipKindImage, "image/png", png, false, 16, fixedSecond + 60, 0, "nonce_prefix/2"},
		{"exact_multiple", "plaintext is exactly 2 chunks, last chunk full", "work", clipID1, 1, e2e.ClipKindText, e2e.MimeText, []byte("0123456789abcdef0123456789ABCDEF"), true, 16, fixedSecond, 1, "nonce_prefix/3"},
		{"single_chunk_default_size", "short text with the production chunk size", nsFamily, clipID2, 42, e2e.ClipKindText, e2e.MimeText, []byte("hello"), true, e2e.DefaultChunkSize, fixedSecond, 999999999, "nonce_prefix/4"},
		{"chunk_size_1", "1-byte chunks", nsFamily, clipID1, 1, e2e.ClipKindImage, "image/gif", []byte("GIF89a"), false, 1, fixedSecond, 0, "nonce_prefix/5"},
		{"empty_plaintext", "empty plaintext: one empty chunk (crypto-level only; the server rejects plaintext_size 0)", nsFamily, clipID1, 1, e2e.ClipKindText, e2e.MimeText, []byte{}, true, 16, fixedSecond, 0, "nonce_prefix/6"},
		{"negative_created_at", "created_at before 1970 (seconds encoded as two's complement u64)", nsFamily, clipID1, 1, e2e.ClipKindText, e2e.MimeText, []byte("old"), true, 16, -1, 500000000, "nonce_prefix/7"},
	}
	headers := map[string]e2e.ClipHeader{}
	chunkMap := map[string][]e2e.Chunk{}
	for _, c := range cases {
		prefix := fixed(c.prefix, 8)
		h, err := e2e.NewClipHeader(bytes.NewReader(prefix), c.id, c.epoch, devA, c.kind, c.mime, uint64(len(c.pt)), c.chunk, c.sec, c.nanos)
		if err != nil {
			return nil, err
		}
		chunks, err := e2e.EncryptClip(key, c.ns, h, c.pt)
		if err != nil {
			return nil, err
		}
		headers[c.name], chunkMap[c.name] = h, chunks
		aad := e2e.AADBase(c.ns, h)
		v := clipVector{Name: c.name, Description: c.desc, KeyHex: hx(key), Namespace: c.ns, Header: hj(h),
			PlaintextHex: hx(c.pt), CanonicalHeaderHex: hx(e2e.CanonicalHeader(c.ns, h)), AADBaseHex: hx(aad)}
		if c.isText {
			s := string(c.pt)
			v.PlaintextUTF8 = &s
		}
		for _, ch := range chunks {
			v.Chunks = append(v.Chunks, chunkJSON{ch.Index, ch.IsLast, hx(e2e.ChunkNonce(h.NoncePrefix, ch.Index)),
				hx(e2e.ChunkAAD(aad, ch.Index, ch.IsLast)), hx(ch.Ciphertext)})
		}
		f.Vectors = append(f.Vectors, v)
	}

	// Negative cases derived from text_multi_chunk (4 chunks).
	baseH, baseC := headers["text_multi_chunk"], chunkMap["text_multi_chunk"]
	cp := func() []e2e.Chunk {
		out := make([]e2e.Chunk, len(baseC))
		for i, c := range baseC {
			out[i] = e2e.Chunk{Index: c.Index, IsLast: c.IsLast, Ciphertext: append([]byte(nil), c.Ciphertext...)}
		}
		return out
	}
	neg := func(name, desc, errClass, ns string, h e2e.ClipHeader, k []byte, chunks []e2e.Chunk) error {
		_, err := e2e.DecryptClip(k, ns, h, chunks)
		if err == nil {
			return fmt.Errorf("negative clip %q decrypted", name)
		}
		v := clipVector{Name: name, Description: desc, KeyHex: hx(k), Namespace: ns, Header: hj(h), Error: errClass}
		for _, ch := range chunks {
			v.Chunks = append(v.Chunks, chunkJSON{Index: ch.Index, IsLast: ch.IsLast, CiphertextHex: hx(ch.Ciphertext)})
		}
		f.Negative = append(f.Negative, v)
		return nil
	}
	var errs []error
	add := func(err error) { errs = append(errs, err) }

	c := cp()
	c[1].Ciphertext[0] ^= 1
	add(neg("tampered_chunk", "one ciphertext bit flipped in chunk 1", "auth", nsFamily, baseH, key, c))

	c = cp()
	c[1].Ciphertext[len(c[1].Ciphertext)-1] ^= 1
	add(neg("tampered_tag", "tag bit flipped in chunk 1", "auth", nsFamily, baseH, key, c))

	c = cp()
	c[0], c[1] = c[1], c[0]
	add(neg("reordered_chunks", "chunks 0 and 1 swapped (transport indexes kept)", "sequence", nsFamily, baseH, key, c))

	c = cp()
	c[0].Ciphertext, c[1].Ciphertext = c[1].Ciphertext, c[0].Ciphertext
	add(neg("reordered_chunks_relabelled", "ciphertexts of chunks 0 and 1 swapped but indexes relabelled to look in order", "auth", nsFamily, baseH, key, c))

	c = cp()
	add(neg("truncated_stream", "last chunk missing", "sequence", nsFamily, baseH, key, c[:len(c)-1]))

	c = cp()
	c = c[:len(c)-1]
	c[len(c)-1].IsLast = true
	h2 := baseH
	add(neg("truncated_marked_last", "last chunk dropped and previous chunk flagged is_last (header unchanged)", "sequence", nsFamily, h2, key, c))

	c = cp()
	c = c[:len(c)-1]
	c[len(c)-1].IsLast = true
	h3 := baseH
	h3.ChunkCount--
	h3.PlaintextSize = uint64(h3.ChunkCount) * uint64(h3.ChunkSize)
	add(neg("truncated_with_forged_header", "last chunk dropped, header chunk_count/plaintext_size forged to match", "auth", nsFamily, h3, key, c))

	c = cp()
	c = append(c, c[len(c)-1])
	add(neg("extra_chunk", "last chunk duplicated at the end", "sequence", nsFamily, baseH, key, c))

	c = cp()
	c[0].IsLast = true
	add(neg("wrong_is_last_flag", "chunk 0 flagged is_last", "sequence", nsFamily, baseH, key, c))

	add(neg("wrong_namespace", "decrypted under another namespace name (AAD mismatch)", "auth", "work", baseH, key, cp()))

	h4 := baseH
	h4.Mime = "text/plain"
	add(neg("header_mime_changed", "header mime altered in transit", "auth", nsFamily, h4, key, cp()))

	h5 := baseH
	h5.SenderDeviceID = devB
	add(neg("header_sender_changed", "header sender_device_id altered", "auth", nsFamily, h5, key, cp()))

	h6 := baseH
	h6.CreatedAtNanos++
	add(neg("header_created_at_changed", "created_at nanos altered by 1", "auth", nsFamily, h6, key, cp()))

	h7 := baseH
	h7.Epoch++
	add(neg("header_epoch_changed", "epoch altered", "auth", nsFamily, h7, key, cp()))

	add(neg("wrong_key", "decrypted with a different K_ns", "auth", nsFamily, baseH, fixed("clip_key/2", 32), cp()))

	h8 := baseH
	h8.ChunkCount++
	add(neg("inconsistent_chunk_count", "header chunk_count does not match plaintext_size/chunk_size", "malformed", nsFamily, h8, key, cp()))

	c = cp()
	c[2].Ciphertext = c[2].Ciphertext[:len(c[2].Ciphertext)-1]
	add(neg("short_chunk", "chunk 2 ciphertext one byte short", "sequence", nsFamily, baseH, key, c))

	if err := errors.Join(errs...); err != nil {
		return nil, err
	}
	return f, nil
}

func genLink() (any, error) {
	f := linkFile{fileHeader: fileHeader{
		Description: "Connect links buffer://host[:port]/name[#fp=<64 hex>]. valid: expected parse result, address to dial and canonical re-formatting " +
			"(cert_sha256_hex null = no pin, TOFU). invalid: must be rejected.",
		Spec: "spec/crypto.md §9",
	}}
	fp := "A1F39C0E77B2D41A5E60C3B80F2D91AA4C7E2B19E8D036F5AB027C4D11E9F0B6"
	valid := []string{
		"buffer://clip.home.lan:7443/family#fp=" + fp,
		"buffer://clip.home.lan:7443/family#fp=" + toLower(fp),
		"  BUFFER://Clip.Home.LAN:7443/family#fp=" + fp + "\n",
		"buffer://192.168.1.10:8443/work",
		"buffer://clip.example.com/family.2026_a-b",
		"buffer://[2001:db8::1]:7443/family#fp=" + fp,
		"buffer://[::1]/x",
		"buffer://clip.home.lan:7443/family#fp=" + fp + "&v=2",
		"buffer://clip.home.lan:7443/family#v=2",
		"buffer://localhost:1/0",
		"buffer://h:65535/" + repeat("a", 63),
	}
	for _, in := range valid {
		l, err := e2e.ParseConnectLink(in)
		if err != nil {
			return nil, fmt.Errorf("valid link %q: %w", in, err)
		}
		var fpHex *string
		if l.CertSHA256 != nil {
			s := hx(l.CertSHA256)
			fpHex = &s
		}
		f.Valid = append(f.Valid, linkValid{in, l.Host, l.Port, l.Namespace, fpHex, l.Address(), l.String()})
	}
	invalid := []invalidInput{
		{"empty", ""},
		{"wrong_scheme", "https://clip.home.lan:7443/family"},
		{"no_scheme", "clip.home.lan:7443/family"},
		{"missing_namespace", "buffer://clip.home.lan:7443"},
		{"empty_namespace", "buffer://clip.home.lan:7443/"},
		{"trailing_slash", "buffer://clip.home.lan:7443/family/"},
		{"extra_path", "buffer://clip.home.lan:7443/family/more"},
		{"uppercase_namespace", "buffer://clip.home.lan:7443/Family"},
		{"namespace_too_long", "buffer://h/" + repeat("a", 64)},
		{"namespace_bad_start", "buffer://h/-family"},
		{"percent_encoded_namespace", "buffer://h/fam%69ly"},
		{"query", "buffer://clip.home.lan:7443/family?x=1"},
		{"userinfo", "buffer://user@clip.home.lan:7443/family"},
		{"empty_host", "buffer://:7443/family"},
		{"non_ascii_host_kelvin_sign", "buffer://\u212Aey.lan:7443/family"},
		{"idn_host", "buffer://клип.рф:7443/family"},
		{"host_underscore", "buffer://clip_home:7443/family"},
		{"host_label_dash", "buffer://-clip.lan:7443/family"},
		{"host_empty_label", "buffer://clip..lan:7443/family"},
		{"empty_port", "buffer://clip.home.lan:/family"},
		{"port_zero", "buffer://clip.home.lan:0/family"},
		{"port_leading_zero", "buffer://clip.home.lan:07443/family"},
		{"port_too_large", "buffer://clip.home.lan:65536/family"},
		{"port_not_numeric", "buffer://clip.home.lan:abc/family"},
		{"ipv6_unbracketed", "buffer://2001:db8::1:7443/family"},
		{"ipv6_unterminated", "buffer://[2001:db8::1:7443/family"},
		{"ipv6_invalid", "buffer://[2001:db8::zz]:7443/family"},
		{"ipv6_zone", "buffer://[fe80::1%25en0]:7443/family"},
		{"ipv4_in_brackets", "buffer://[192.168.1.1]:7443/family"},
		{"empty_fragment", "buffer://clip.home.lan:7443/family#"},
		{"fp_short", "buffer://clip.home.lan:7443/family#fp=" + fp[:63]},
		{"fp_long", "buffer://clip.home.lan:7443/family#fp=" + fp + "0"},
		{"fp_not_hex", "buffer://clip.home.lan:7443/family#fp=" + fp[:63] + "G"},
		{"fp_grouped", "buffer://clip.home.lan:7443/family#fp=A1F3 9C0E"},
		{"fp_duplicate", "buffer://clip.home.lan:7443/family#fp=" + fp + "&fp=" + fp},
		{"fragment_param_without_value", "buffer://clip.home.lan:7443/family#fp"},
	}
	for _, c := range invalid {
		if _, err := e2e.ParseConnectLink(c.Input); err == nil {
			return nil, fmt.Errorf("invalid link %q parsed", c.Name)
		}
	}
	f.Invalid = invalid
	return f, nil
}

func toLower(s string) string { return string(bytes.ToLower([]byte(s))) }

func repeat(s string, n int) string { return string(bytes.Repeat([]byte(s), n)) }
