// Package testclient is a Go Buffer client for integration tests. It uses
// pkg/e2e for all cryptography and behaves like a real device: login with
// the password, epoch creation, key exchange (serving KeyRequested,
// accepting EnvelopeAvailable), encrypted push/fetch, the files feed
// (streaming upload, download with resume) and event streaming.
package testclient

import (
	"bytes"
	"context"
	"crypto/ecdh"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"encoding/hex"
	"errors"
	"fmt"
	"sync"
	"time"

	"google.golang.org/grpc"
	"google.golang.org/grpc/credentials"
	"google.golang.org/grpc/metadata"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/pkg/e2e"
)

// ClientVersion is the client_version the test client reports: a contract
// v1.2 client (≥ 1.4.0, CONTRACT.md §13.5), e.g. able to resume uploads.
const ClientVersion = "1.4.0+testclient"

// Dial connects with TLS 1.3, pinning the leaf certificate SHA-256
// (spec §9: hostname and CA are not checked).
func Dial(addr string, certSHA256 []byte) (*grpc.ClientConn, error) {
	creds := credentials.NewTLS(&tls.Config{
		MinVersion:         tls.VersionTLS13,
		InsecureSkipVerify: true, // replaced by the pin below
		VerifyPeerCertificate: func(raw [][]byte, _ [][]*x509.Certificate) error {
			if len(raw) == 0 {
				return errors.New("testclient: no certificate")
			}
			s := sha256.Sum256(raw[0])
			if !bytes.Equal(s[:], certSHA256) {
				return errors.New("testclient: certificate fingerprint mismatch")
			}
			return nil
		},
	})
	// Same receive windows as the server and the Dart client (8/16 MiB):
	// grpc-go's BDP estimate caps downloads on high-RTT links.
	return grpc.NewClient(addr, grpc.WithTransportCredentials(creds),
		grpc.WithInitialWindowSize(8<<20), grpc.WithInitialConnWindowSize(16<<20))
}

// NewUUIDv7 returns a random canonical lowercase UUIDv7.
func NewUUIDv7() string {
	var b [16]byte
	rand.Read(b[:])
	ms := uint64(time.Now().UnixMilli())
	for i := 0; i < 6; i++ {
		b[i] = byte(ms >> (40 - 8*i))
	}
	b[6] = b[6]&0x0f | 0x70
	b[8] = b[8]&0x3f | 0x80
	h := hex.EncodeToString(b[:])
	return h[0:8] + "-" + h[8:12] + "-" + h[12:16] + "-" + h[16:20] + "-" + h[20:32]
}

// Client is one device in one namespace.
type Client struct {
	Namespace string
	Name      string
	DeviceID  string

	Auth   bufferv1.AuthServiceClient
	Keys   bufferv1.KeyServiceClient
	Clips  bufferv1.ClipServiceClient
	Events bufferv1.EventServiceClient
	Files  bufferv1.FileServiceClient

	// Params, if non-nil, is used by Login instead of calling
	// GetNamespaceParams (that RPC is rate limited per IP; load tests share it).
	Params *bufferv1.GetNamespaceParamsResponse
	// ForgeProof makes Login send a random device_proof, i.e. a device that
	// does not know the password-derived proof key (key holders must refuse it).
	ForgeProof bool

	password string
	priv     *ecdh.PrivateKey

	mu         sync.Mutex
	proofKey   []byte
	authSecret []byte
	tokens     *bufferv1.TokenPair
	keys       map[uint32][]byte
	epoch      uint32
	// signing is the Ed25519 signing key (contract v1.2), nil = none; see
	// EnableSigning.
	signing ed25519.PrivateKey
}

// New creates a device with a fresh identity (device id + X25519 key).
func New(conn grpc.ClientConnInterface, ns, password, name string) (*Client, error) {
	priv, err := e2e.GenerateDeviceKey(rand.Reader)
	if err != nil {
		return nil, err
	}
	return &Client{
		Namespace: ns, Name: name, DeviceID: NewUUIDv7(), password: password, priv: priv, keys: map[uint32][]byte{},
		Auth: bufferv1.NewAuthServiceClient(conn), Keys: bufferv1.NewKeyServiceClient(conn),
		Clips: bufferv1.NewClipServiceClient(conn), Events: bufferv1.NewEventServiceClient(conn),
		Files: bufferv1.NewFileServiceClient(conn),
	}, nil
}

// Rebind switches the client to another connection (e.g. after a server
// restart), keeping identity, tokens and keys.
func (c *Client) Rebind(conn grpc.ClientConnInterface) {
	c.Auth, c.Keys = bufferv1.NewAuthServiceClient(conn), bufferv1.NewKeyServiceClient(conn)
	c.Clips, c.Events = bufferv1.NewClipServiceClient(conn), bufferv1.NewEventServiceClient(conn)
	c.Files = bufferv1.NewFileServiceClient(conn)
}

// PublicKey returns the device's X25519 public key.
func (c *Client) PublicKey() []byte { return c.priv.PublicKey().Bytes() }

// Tokens returns the current token pair.
func (c *Client) Tokens() *bufferv1.TokenPair {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.tokens
}

// Key returns K_ns for epoch (nil if unknown).
func (c *Client) Key(epoch uint32) []byte {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.keys[epoch]
}

// CurrentEpoch is the latest epoch known to the client.
func (c *Client) CurrentEpoch() uint32 {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.epoch
}

func (c *Client) setEpoch(e uint32) {
	c.mu.Lock()
	if e > c.epoch {
		c.epoch = e
	}
	c.mu.Unlock()
}

// Ctx adds the bearer token to ctx.
func (c *Client) Ctx(ctx context.Context) context.Context {
	return metadata.AppendToOutgoingContext(ctx, "authorization", "Bearer "+c.Tokens().AccessToken)
}

// SetPassword changes the password used by the next Login.
func (c *Client) SetPassword(pw string) {
	c.mu.Lock()
	c.password = pw
	c.mu.Unlock()
}

// Login derives the secrets from the password and logs in. If the
// namespace has no epoch yet it creates epoch 1 (losing the race is fine).
func (c *Client) Login(ctx context.Context) (*bufferv1.LoginResponse, error) {
	p := c.Params
	if p == nil {
		var err error
		if p, err = c.Auth.GetNamespaceParams(ctx, &bufferv1.GetNamespaceParamsRequest{Namespace: c.Namespace}); err != nil {
			return nil, err
		}
	}
	params := e2e.Argon2Params{MemoryKiB: p.Argon2.MemoryKib, Iterations: p.Argon2.Iterations, Parallelism: p.Argon2.Parallelism}
	c.mu.Lock()
	pw := c.password
	c.mu.Unlock()
	master, err := e2e.DeriveMaster(pw, p.Salt, params)
	if err != nil {
		return nil, err
	}
	authSecret, proofKey := e2e.AuthSecret(master), e2e.ProofKey(master)
	proof := e2e.DeviceProof(proofKey, c.Namespace, c.DeviceID, c.PublicKey())
	if c.ForgeProof {
		proof = make([]byte, len(proof))
		rand.Read(proof)
	}
	req := &bufferv1.LoginRequest{
		Namespace: c.Namespace, AuthSecret: authSecret, DeviceId: c.DeviceID, DisplayName: c.Name,
		Platform: bufferv1.Platform_PLATFORM_LINUX, PublicKey: c.PublicKey(),
		DeviceProof:     proof,
		ProtocolVersion: e2e.ProtocolVersion, ClientVersion: ClientVersion,
	}
	if pub := c.SigningPublicKey(); pub != nil {
		// Re-sent with a fresh proof on every login (contract v1.2 §13.3).
		req.SigningPublicKey, req.SigningKeyProof = pub, e2e.SigningKeyProof(proofKey, c.Namespace, c.DeviceID, pub)
	}
	resp, err := c.Auth.Login(ctx, req)
	if err != nil {
		return nil, err
	}
	c.mu.Lock()
	c.tokens, c.authSecret, c.proofKey = resp.Tokens, authSecret, proofKey
	c.mu.Unlock()
	c.setEpoch(resp.CurrentEpoch)
	if resp.CurrentEpoch == 0 {
		if err := c.createEpoch(ctx, 1, bufferv1.EpochReason_EPOCH_REASON_INITIAL); err != nil && !isReason(err, bufferv1.ErrorReason_ERROR_REASON_EPOCH_ALREADY_EXISTS) {
			return resp, err
		}
	}
	return resp, nil
}

// Refresh rotates the token pair.
func (c *Client) Refresh(ctx context.Context) error {
	resp, err := c.Auth.Refresh(ctx, &bufferv1.RefreshRequest{RefreshToken: c.Tokens().RefreshToken})
	if err != nil {
		return err
	}
	c.mu.Lock()
	c.tokens = resp.Tokens
	c.mu.Unlock()
	return nil
}

func (c *Client) verifyProof(deviceID string, pub, proof []byte) bool {
	c.mu.Lock()
	pk := c.proofKey
	c.mu.Unlock()
	return e2e.VerifyDeviceProof(pk, c.Namespace, deviceID, pub, proof)
}

func (c *Client) wrap(epoch uint32, key []byte, d *bufferv1.DeviceInfo) (*bufferv1.KeyEnvelope, error) {
	env, err := e2e.WrapKey(rand.Reader, key, c.Namespace, epoch, c.DeviceID, c.priv, d.DeviceId, d.PublicKey)
	if err != nil {
		return nil, err
	}
	return &bufferv1.KeyEnvelope{Epoch: epoch, SenderDeviceId: c.DeviceID, RecipientDeviceId: d.DeviceId,
		HkdfSalt: env.HKDFSalt, Nonce: env.Nonce, Ciphertext: env.Ciphertext}, nil
}

// servable reports whether d may receive keys from us (spec §5).
func (c *Client) servable(d *bufferv1.DeviceInfo) bool {
	return d.DeviceId != c.DeviceID && !d.Revoked && !d.NeedsRelogin && c.verifyProof(d.DeviceId, d.PublicKey, d.DeviceProof)
}

func (c *Client) createEpoch(ctx context.Context, epoch uint32, reason bufferv1.EpochReason) error {
	key := make([]byte, e2e.KeySize)
	rand.Read(key)
	ld, err := c.Keys.ListDevices(c.Ctx(ctx), &bufferv1.ListDevicesRequest{})
	if err != nil {
		return err
	}
	var envs []*bufferv1.KeyEnvelope
	for _, d := range ld.Devices {
		if c.servable(d) {
			e, err := c.wrap(epoch, key, d)
			if err != nil {
				return err
			}
			envs = append(envs, e)
		}
	}
	if _, err := c.Keys.CreateEpoch(c.Ctx(ctx), &bufferv1.CreateEpochRequest{Epoch: epoch, Reason: reason, Envelopes: envs}); err != nil {
		return err
	}
	c.mu.Lock()
	c.keys[epoch] = key
	c.mu.Unlock()
	c.setEpoch(epoch)
	return nil
}

// Rotate creates epoch current+1 with envelopes for every verifiable device.
func (c *Client) Rotate(ctx context.Context, reason bufferv1.EpochReason) error {
	ld, err := c.Keys.ListDevices(c.Ctx(ctx), &bufferv1.ListDevicesRequest{})
	if err != nil {
		return err
	}
	return c.createEpoch(ctx, ld.CurrentEpoch+1, reason)
}

func (c *Client) acceptEnvelope(ke *bufferv1.KeyEnvelope) error {
	if !c.verifyProof(ke.SenderDeviceId, ke.SenderPublicKey, ke.SenderDeviceProof) {
		return fmt.Errorf("testclient: envelope sender %s proof does not verify", ke.SenderDeviceId)
	}
	key, err := e2e.UnwrapKey(e2e.Envelope{Epoch: ke.Epoch, SenderDeviceID: ke.SenderDeviceId, RecipientDeviceID: ke.RecipientDeviceId,
		HKDFSalt: ke.HkdfSalt, Nonce: ke.Nonce, Ciphertext: ke.Ciphertext}, c.Namespace, c.priv, ke.SenderPublicKey)
	if err != nil {
		return err
	}
	c.mu.Lock()
	c.keys[ke.Epoch] = key
	c.mu.Unlock()
	c.setEpoch(ke.Epoch)
	return nil
}

// SyncKeys fetches and opens every envelope addressed to this device.
func (c *Client) SyncKeys(ctx context.Context) error {
	resp, err := c.Keys.GetEnvelopes(c.Ctx(ctx), &bufferv1.GetEnvelopesRequest{})
	if err != nil {
		return err
	}
	var firstErr error
	for _, ke := range resp.Envelopes {
		if err := c.acceptEnvelope(ke); err != nil && firstErr == nil {
			firstErr = err
		}
	}
	return firstErr
}

// serveKey answers a KeyRequested event with envelopes for every epoch we hold.
func (c *Client) serveKey(ctx context.Context, d *bufferv1.DeviceInfo) error {
	if !c.servable(d) {
		return nil
	}
	c.mu.Lock()
	held := make(map[uint32][]byte, len(c.keys))
	for e, k := range c.keys {
		held[e] = k
	}
	c.mu.Unlock()
	var envs []*bufferv1.KeyEnvelope
	for e, k := range held {
		env, err := c.wrap(e, k, d)
		if err != nil {
			return err
		}
		envs = append(envs, env)
	}
	if len(envs) == 0 {
		return nil
	}
	_, err := c.Keys.SubmitEnvelopes(c.Ctx(ctx), &bufferv1.SubmitEnvelopesRequest{Envelopes: envs})
	return err
}
