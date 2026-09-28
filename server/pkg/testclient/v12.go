package testclient

import (
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"errors"
	"fmt"
	"io"
	"time"

	"google.golang.org/protobuf/types/known/timestamppb"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/pkg/e2e"
)

// Contract v1.2 client features: signing keys, signed / sensitive / opaque
// clips, pinning.

// EnableSigning gives the device an Ed25519 signing key (spec §15.1). The
// next Login sends it with its proof; RegisterSigningKey registers it for a
// device that is already logged in.
func (c *Client) EnableSigning() error {
	priv, err := e2e.GenerateSigningKey(rand.Reader)
	if err != nil {
		return err
	}
	c.mu.Lock()
	c.signing = priv
	c.mu.Unlock()
	return nil
}

// SigningPublicKey returns the device's signing public key (nil if none).
func (c *Client) SigningPublicKey() []byte {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.signing == nil {
		return nil
	}
	return e2e.SigningPublicKey(c.signing)
}

func (c *Client) signingKey() ed25519.PrivateKey {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.signing
}

// RegisterSigningKey registers the signing key (EnableSigning) of a
// logged-in device.
func (c *Client) RegisterSigningKey(ctx context.Context) (*bufferv1.DeviceInfo, error) {
	pub := c.SigningPublicKey()
	if pub == nil {
		return nil, errors.New("testclient: no signing key (EnableSigning)")
	}
	c.mu.Lock()
	pk := c.proofKey
	c.mu.Unlock()
	resp, err := c.Keys.RegisterSigningKey(c.Ctx(ctx), &bufferv1.RegisterSigningKeyRequest{
		SigningPublicKey: pub, SigningKeyProof: e2e.SigningKeyProof(pk, c.Namespace, c.DeviceID, pub)})
	if err != nil {
		return nil, err
	}
	return resp.Device, nil
}

// PushOptions select contract v1.2 clip features.
type PushOptions struct {
	// SensitiveTTL (10..86400 s) makes a self-destructing sensitive clip.
	SensitiveTTL uint32
	// Sign appends a ContentSignature trailer (needs EnableSigning).
	Sign bool
	// Opaque hides kind and mime: the clip is pushed as CLIP_KIND_OPAQUE
	// with the padded inner envelope (spec §14).
	Opaque bool
	// Signature, if non-nil, is sent verbatim as the trailer instead of a
	// real signature (tests of the server's validation).
	Signature []byte
}

// PushWith encrypts data with the current epoch key and uploads it with the
// given options.
func (c *Client) PushWith(ctx context.Context, kind bufferv1.ClipKind, mime string, data []byte, o PushOptions) (*bufferv1.ClipInfo, error) {
	epoch := c.CurrentEpoch()
	key := c.Key(epoch)
	if key == nil {
		return nil, fmt.Errorf("testclient: no key for epoch %d", epoch)
	}
	if o.Opaque {
		inner, err := e2e.EncodeOpaque(e2e.OpaqueContent{Kind: uint32(kind), Mime: mime, Content: data})
		if err != nil {
			return nil, err
		}
		kind, mime, data = bufferv1.ClipKind_CLIP_KIND_OPAQUE, e2e.MimeOpaque, inner
	}
	now := time.Now()
	h, err := e2e.NewClipHeader(rand.Reader, NewUUIDv7(), epoch, c.DeviceID, uint32(kind), mime, uint64(len(data)),
		e2e.DefaultChunkSize, now.Unix(), int32(now.Nanosecond()))
	if err != nil {
		return nil, err
	}
	h.SensitiveTTLSeconds = o.SensitiveTTL
	chunks, err := e2e.EncryptClip(key, c.Namespace, h, data)
	if err != nil {
		return nil, err
	}
	sig := o.Signature
	if o.Sign && sig == nil {
		priv := c.signingKey()
		if priv == nil {
			return nil, errors.New("testclient: Sign without a signing key (EnableSigning)")
		}
		sig = e2e.SignClip(priv, c.Namespace, h, chunks)
	}
	st, err := c.Clips.Push(c.Ctx(ctx))
	if err != nil {
		return nil, err
	}
	hdr := &bufferv1.ClipHeader{ClipId: h.ClipID, Epoch: h.Epoch, SenderDeviceId: h.SenderDeviceID, Kind: kind, Mime: mime,
		PlaintextSize: h.PlaintextSize, ChunkSize: h.ChunkSize, ChunkCount: h.ChunkCount, NoncePrefix: h.NoncePrefix,
		CreatedAt: &timestamppb.Timestamp{Seconds: h.CreatedAtSeconds, Nanos: h.CreatedAtNanos}, SensitiveTtlSeconds: h.SensitiveTTLSeconds}
	msgs := []*bufferv1.PushRequest{{Msg: &bufferv1.PushRequest_Header{Header: hdr}}}
	for _, ch := range chunks {
		msgs = append(msgs, &bufferv1.PushRequest{Msg: &bufferv1.PushRequest_Chunk{Chunk: &bufferv1.EncryptedChunk{
			Index: ch.Index, IsLast: ch.IsLast, Ciphertext: ch.Ciphertext}}})
	}
	if sig != nil {
		msgs = append(msgs, &bufferv1.PushRequest{Msg: &bufferv1.PushRequest_Signature{Signature: &bufferv1.ContentSignature{Signature: sig}}})
	}
	for _, m := range msgs {
		if err := st.Send(m); err != nil {
			break // the real error comes from CloseAndRecv
		}
	}
	resp, err := st.CloseAndRecv()
	if err != nil {
		return nil, err
	}
	return resp.Clip, nil
}

// SignatureStatus is the receiver-side signature state (spec §15.4).
type SignatureStatus int

// Signature states.
const (
	Unverified SignatureStatus = iota
	Verified
	Invalid
)

func (s SignatureStatus) String() string {
	return [...]string{"unverified", "verified", "invalid"}[s]
}

// Fetched is a downloaded and decrypted clip.
type Fetched struct {
	Info *bufferv1.ClipInfo
	// Plaintext is the decrypted clip (the padded inner envelope for OPAQUE).
	Plaintext []byte
	// Kind, Mime and Content are the real clip type and content (unwrapped
	// for OPAQUE clips).
	Kind    bufferv1.ClipKind
	Mime    string
	Content []byte
	// Signature is the trailer (only with includeSignature).
	Signature []byte

	chunks []e2e.Chunk
}

func clipHeader(h *bufferv1.ClipHeader) e2e.ClipHeader {
	return e2e.ClipHeader{
		ClipID: h.ClipId, Epoch: h.Epoch, SenderDeviceID: h.SenderDeviceId, Kind: uint32(h.Kind), Mime: h.Mime,
		PlaintextSize: h.PlaintextSize, ChunkSize: h.ChunkSize, ChunkCount: h.ChunkCount, NoncePrefix: h.NoncePrefix,
		CreatedAtSeconds: h.CreatedAt.GetSeconds(), CreatedAtNanos: h.CreatedAt.GetNanos(),
		SensitiveTTLSeconds: h.SensitiveTtlSeconds,
	}
}

// FetchWith downloads and decrypts a clip (empty id = latest), optionally
// requesting the signature trailer. On a decryption error the returned
// Fetched still carries Info.
func (c *Client) FetchWith(ctx context.Context, clipID string, includeSignature bool) (*Fetched, error) {
	st, err := c.Clips.Fetch(c.Ctx(ctx), &bufferv1.FetchRequest{ClipId: clipID, IncludeSignature: includeSignature})
	if err != nil {
		return nil, err
	}
	f := &Fetched{}
	for {
		r, err := st.Recv()
		if errors.Is(err, io.EOF) {
			break
		}
		if err != nil {
			return nil, err
		}
		switch {
		case r.GetInfo() != nil:
			f.Info = r.GetInfo()
		case r.GetChunk() != nil:
			if f.Signature != nil {
				return nil, errors.New("testclient: chunk after signature")
			}
			ch := r.GetChunk()
			f.chunks = append(f.chunks, e2e.Chunk{Index: ch.Index, IsLast: ch.IsLast, Ciphertext: ch.Ciphertext})
		case r.GetSignature() != nil:
			if f.Signature != nil {
				return nil, errors.New("testclient: second signature")
			}
			f.Signature = r.GetSignature().Signature
		}
	}
	if f.Info == nil {
		return nil, errors.New("testclient: no clip info")
	}
	h := f.Info.Header
	key := c.Key(h.Epoch)
	if key == nil {
		return f, fmt.Errorf("testclient: no key for epoch %d", h.Epoch)
	}
	if f.Plaintext, err = e2e.DecryptClip(key, c.Namespace, clipHeader(h), f.chunks); err != nil {
		return f, err
	}
	f.Kind, f.Mime, f.Content = h.Kind, h.Mime, f.Plaintext
	if h.Kind == bufferv1.ClipKind_CLIP_KIND_OPAQUE {
		inner, err := e2e.DecodeOpaque(f.Plaintext)
		if err != nil {
			return f, err
		}
		f.Kind, f.Mime, f.Content = bufferv1.ClipKind(inner.Kind), inner.Mime, inner.Content
	}
	return f, nil
}

// VerifySignature decides the signature state of a fetched clip (spec
// §15.4): the sender's signing key comes from ListDevices and must carry a
// valid proof.
func (c *Client) VerifySignature(ctx context.Context, f *Fetched) (SignatureStatus, error) {
	if f.Signature == nil {
		return Unverified, nil
	}
	ld, err := c.Keys.ListDevices(c.Ctx(ctx), &bufferv1.ListDevicesRequest{IncludeRevoked: true})
	if err != nil {
		return Unverified, err
	}
	sender := f.Info.Header.SenderDeviceId
	for _, d := range ld.Devices {
		if d.DeviceId != sender {
			continue
		}
		c.mu.Lock()
		pk := c.proofKey
		c.mu.Unlock()
		if len(d.SigningPublicKey) == 0 || !e2e.VerifySigningKeyProof(pk, c.Namespace, sender, d.SigningPublicKey, d.SigningKeyProof) {
			return Unverified, nil
		}
		if e2e.VerifyClipSignature(d.SigningPublicKey, c.Namespace, clipHeader(f.Info.Header), f.chunks, f.Signature) != nil {
			return Invalid, nil
		}
		return Verified, nil
	}
	return Unverified, nil
}

// Pin pins or unpins a clip.
func (c *Client) Pin(ctx context.Context, clipID string, pinned bool) (*bufferv1.ClipInfo, error) {
	resp, err := c.Clips.PinClip(c.Ctx(ctx), &bufferv1.PinClipRequest{ClipId: clipID, Pinned: pinned})
	if err != nil {
		return nil, err
	}
	return resp.Clip, nil
}

// History lists the clip history (limit 0 = server default).
func (c *Client) History(ctx context.Context, limit uint32) ([]*bufferv1.ClipInfo, error) {
	resp, err := c.Clips.ListHistory(c.Ctx(ctx), &bufferv1.ListHistoryRequest{Limit: limit})
	if err != nil {
		return nil, err
	}
	return resp.Clips, nil
}

// ListEpochs returns the namespace's epochs and min_live_epoch.
func (c *Client) ListEpochs(ctx context.Context) (*bufferv1.ListEpochsResponse, error) {
	return c.Keys.ListEpochs(c.Ctx(ctx), &bufferv1.ListEpochsRequest{})
}
