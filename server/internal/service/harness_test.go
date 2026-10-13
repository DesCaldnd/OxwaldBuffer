package service

import (
	"bytes"
	"context"
	"crypto/ecdh"
	"crypto/rand"
	"encoding/hex"
	"fmt"
	"log/slog"
	"net"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"crypto/ed25519"
	"google.golang.org/grpc"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/credentials/insecure"
	"google.golang.org/grpc/metadata"
	"google.golang.org/grpc/status"
	"google.golang.org/grpc/test/bufconn"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/apierr"
	"buffer/server/internal/blobstore"
	"buffer/server/internal/config"
	"buffer/server/internal/hub"
	"buffer/server/internal/store"
	"buffer/server/internal/store/memory"
	"buffer/server/internal/token"
	"buffer/server/internal/transport"
	"buffer/server/pkg/e2e"
)

var testArgon = e2e.Argon2Params{MemoryKiB: 64, Iterations: 1, Parallelism: 1}

var (
	hashOnce  sync.Mutex
	hashCache = map[string]string{}
)

// hashFor returns a (cached) password_hash for password with a salt
// derived from the password (tests only).
func hashFor(password string) string {
	hashOnce.Lock()
	defer hashOnce.Unlock()
	if h, ok := hashCache[password]; ok {
		return h
	}
	salt := make([]byte, 16)
	copy(salt, password)
	h, err := e2e.HashPassword(password, salt, testArgon)
	if err != nil {
		panic(err)
	}
	hashCache[password] = h.String()
	return h.String()
}

// configJSON builds a config with ns → password pairs.
func configJSON(extra string, nsPw ...string) string {
	var parts []string
	for i := 0; i < len(nsPw); i += 2 {
		parts = append(parts, fmt.Sprintf(`{"name":%q,"password_hash":%q}`, nsPw[i], hashFor(nsPw[i+1])))
	}
	if extra != "" {
		extra += ","
	}
	return `{` + extra + `"namespaces":[` + strings.Join(parts, ",") + `]}`
}

func mustConfig(t testing.TB, src string) *config.Config {
	t.Helper()
	c, err := config.Parse("test.json", []byte(src))
	if err != nil {
		t.Fatal(err)
	}
	return c
}

const (
	familyPW = "family-password-long"
	workPW   = "work-password-long"
)

type env struct {
	t      testing.TB
	srv    *Server
	store  store.Store
	hub    *hub.Hub
	signer *token.Signer
	conn   *grpc.ClientConn
	auth   bufferv1.AuthServiceClient
	keys   bufferv1.KeyServiceClient
	clips  bufferv1.ClipServiceClient
	events bufferv1.EventServiceClient
	files  bufferv1.FileServiceClient
	blobs  blobstore.Store
	lis    *bufconn.Listener
	logs   *syncBuffer
}

type syncBuffer struct {
	mu sync.Mutex
	b  bytes.Buffer
}

func (s *syncBuffer) Write(p []byte) (int, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.b.Write(p)
}
func (s *syncBuffer) String() string { s.mu.Lock(); defer s.mu.Unlock(); return s.b.String() }

type envOpt func(*Options)

func newEnv(t testing.TB, cfgSrc string, opts ...envOpt) *env {
	t.Helper()
	if cfgSrc == "" {
		cfgSrc = configJSON(`"limits":{"login_attempts_per_minute":1000}`, "family", familyPW, "work", workPW)
	}
	_, priv, _ := ed25519.GenerateKey(rand.Reader)
	logs := &syncBuffer{}
	o := Options{
		Store:  memory.New(),
		Hub:    hub.New(hub.Options{}),
		Signer: token.NewSigner(priv, nil),
		Secret: bytes.Repeat([]byte{42}, 32),
		Config: mustConfig(t, cfgSrc),
		Log:    slog.New(slog.NewTextHandler(logs, &slog.HandlerOptions{Level: slog.LevelDebug})),
	}
	blobs, err := blobstore.OpenFS(filepath.Join(t.TempDir(), "files"))
	if err != nil {
		t.Fatal(err)
	}
	o.Blobs = blobs
	for _, f := range opts {
		f(&o)
	}
	srv := New(o)
	if err := srv.SyncConfig(context.Background()); err != nil {
		t.Fatal(err)
	}
	if err := srv.ReconcileFiles(context.Background()); err != nil {
		t.Fatal(err)
	}
	lis := bufconn.Listen(1 << 20)
	g := grpc.NewServer(append(transport.ServerOptions(), grpc.ChainUnaryInterceptor(srv.UnaryAuth), grpc.ChainStreamInterceptor(srv.StreamAuth))...)
	srv.Register(g)
	go g.Serve(lis)
	conn, err := grpc.NewClient("passthrough:///bufnet",
		grpc.WithContextDialer(func(ctx context.Context, _ string) (net.Conn, error) { return lis.DialContext(ctx) }),
		grpc.WithTransportCredentials(insecure.NewCredentials()))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		conn.Close()
		o.Hub.CloseAll(apierr.ShuttingDown())
		g.Stop()
		if strings.Contains(logs.String(), familyPW) || strings.Contains(logs.String(), workPW) {
			t.Error("logs contain a password")
		}
	})
	return &env{
		t: t, srv: srv, store: o.Store, hub: o.Hub, signer: o.Signer, conn: conn, logs: logs,
		auth: bufferv1.NewAuthServiceClient(conn), keys: bufferv1.NewKeyServiceClient(conn),
		clips: bufferv1.NewClipServiceClient(conn), events: bufferv1.NewEventServiceClient(conn),
		files: bufferv1.NewFileServiceClient(conn), blobs: o.Blobs, lis: lis,
	}
}

func ctxT(t testing.TB) context.Context {
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	t.Cleanup(cancel)
	return ctx
}

// newUUIDv7 returns a random canonical UUIDv7.
func newUUIDv7() string {
	var b [16]byte
	rand.Read(b[:])
	ms := uint64(time.Now().UnixMilli())
	b[0], b[1], b[2], b[3], b[4], b[5] = byte(ms>>40), byte(ms>>32), byte(ms>>24), byte(ms>>16), byte(ms>>8), byte(ms)
	b[6] = b[6]&0x0f | 0x70
	b[8] = b[8]&0x3f | 0x80
	h := hex.EncodeToString(b[:])
	return h[0:8] + "-" + h[8:12] + "-" + h[12:16] + "-" + h[16:20] + "-" + h[20:32]
}

// member is a test client acting like a real device, using pkg/e2e.
type member struct {
	e          *env
	t          testing.TB
	ns         string
	name       string
	id         string
	priv       *ecdh.PrivateKey
	authSecret []byte
	proofKey   []byte
	tokens     *bufferv1.TokenPair
	keys       map[uint32][]byte
	// clientVersion reported at login (default 1.4.0, a v1.2 client).
	clientVersion string
}

func (e *env) member(ns, password, name string) *member {
	e.t.Helper()
	resp, err := e.auth.GetNamespaceParams(ctxT(e.t), &bufferv1.GetNamespaceParamsRequest{Namespace: ns})
	if err != nil {
		e.t.Fatal(err)
	}
	p := e2e.Argon2Params{MemoryKiB: resp.Argon2.MemoryKib, Iterations: resp.Argon2.Iterations, Parallelism: resp.Argon2.Parallelism}
	master, err := e2e.DeriveMaster(password, resp.Salt, p)
	if err != nil {
		e.t.Fatal(err)
	}
	priv, _ := e2e.GenerateDeviceKey(rand.Reader)
	return &member{e: e, t: e.t, ns: ns, name: name, id: newUUIDv7(), priv: priv,
		authSecret: e2e.AuthSecret(master), proofKey: e2e.ProofKey(master), keys: map[uint32][]byte{}, clientVersion: "1.4.0"}
}

func (m *member) pub() []byte { return m.priv.PublicKey().Bytes() }

func (m *member) loginReq() *bufferv1.LoginRequest {
	return &bufferv1.LoginRequest{
		Namespace: m.ns, AuthSecret: m.authSecret, DeviceId: m.id, DisplayName: m.name,
		Platform: bufferv1.Platform_PLATFORM_LINUX, PublicKey: m.pub(),
		DeviceProof: e2e.DeviceProof(m.proofKey, m.ns, m.id, m.pub()), ProtocolVersion: 1, ClientVersion: m.clientVersion,
	}
}

func (m *member) loginErr() (*bufferv1.LoginResponse, error) {
	resp, err := m.e.auth.Login(ctxT(m.t), m.loginReq())
	if err == nil {
		m.tokens = resp.Tokens
	}
	return resp, err
}

func (m *member) login() *bufferv1.LoginResponse {
	m.t.Helper()
	resp, err := m.loginErr()
	if err != nil {
		m.t.Fatalf("login %s: %v", m.name, err)
	}
	return resp
}

func (m *member) ctx() context.Context {
	return metadata.AppendToOutgoingContext(ctxT(m.t), "authorization", "Bearer "+m.tokens.AccessToken)
}

// bootstrap logs in and, if first, creates epoch 1.
func (m *member) bootstrap() {
	m.t.Helper()
	resp := m.login()
	if resp.CurrentEpoch == 0 {
		k := make([]byte, 32)
		rand.Read(k)
		if _, err := m.e.keys.CreateEpoch(m.ctx(), &bufferv1.CreateEpochRequest{Epoch: 1, Reason: bufferv1.EpochReason_EPOCH_REASON_INITIAL}); err != nil {
			m.t.Fatal(err)
		}
		m.keys[1] = k
	}
}

// wrapFor builds an envelope of K_ns(epoch) for other.
func (m *member) wrapFor(other *member, epoch uint32) *bufferv1.KeyEnvelope {
	m.t.Helper()
	env, err := e2e.WrapKey(rand.Reader, m.keys[epoch], m.ns, epoch, m.id, m.priv, other.id, other.pub())
	if err != nil {
		m.t.Fatal(err)
	}
	return &bufferv1.KeyEnvelope{Epoch: env.Epoch, SenderDeviceId: env.SenderDeviceID, RecipientDeviceId: env.RecipientDeviceID,
		HkdfSalt: env.HKDFSalt, Nonce: env.Nonce, Ciphertext: env.Ciphertext}
}

// unwrap opens an envelope addressed to m, verifying the sender proof.
func (m *member) unwrap(ke *bufferv1.KeyEnvelope) {
	m.t.Helper()
	if !e2e.VerifyDeviceProof(m.proofKey, m.ns, ke.SenderDeviceId, ke.SenderPublicKey, ke.SenderDeviceProof) {
		m.t.Fatal("sender proof does not verify")
	}
	k, err := e2e.UnwrapKey(e2e.Envelope{Epoch: ke.Epoch, SenderDeviceID: ke.SenderDeviceId, RecipientDeviceID: ke.RecipientDeviceId,
		HKDFSalt: ke.HkdfSalt, Nonce: ke.Nonce, Ciphertext: ke.Ciphertext}, m.ns, m.priv, ke.SenderPublicKey)
	if err != nil {
		m.t.Fatal(err)
	}
	m.keys[ke.Epoch] = k
}

// clipMsgs encrypts text into Push messages with chunkSize.
func (m *member) clipMsgs(epoch uint32, kind bufferv1.ClipKind, mime string, plain []byte, chunkSize uint32) (*bufferv1.ClipHeader, []*bufferv1.PushRequest) {
	m.t.Helper()
	now := time.Now()
	h, err := e2e.NewClipHeader(rand.Reader, newUUIDv7(), epoch, m.id, uint32(kind), mime, uint64(len(plain)), chunkSize, now.Unix(), int32(now.Nanosecond()))
	if err != nil {
		m.t.Fatal(err)
	}
	key := m.keys[epoch]
	if key == nil {
		key = make([]byte, 32)
	}
	chunks, err := e2e.EncryptClip(key, m.ns, h, plain)
	if err != nil {
		m.t.Fatal(err)
	}
	ph := &bufferv1.ClipHeader{ClipId: h.ClipID, Epoch: h.Epoch, SenderDeviceId: h.SenderDeviceID, Kind: kind, Mime: mime,
		PlaintextSize: h.PlaintextSize, ChunkSize: h.ChunkSize, ChunkCount: h.ChunkCount, NoncePrefix: h.NoncePrefix,
		CreatedAt: ts(time.Unix(h.CreatedAtSeconds, int64(h.CreatedAtNanos)))}
	msgs := []*bufferv1.PushRequest{{Msg: &bufferv1.PushRequest_Header{Header: ph}}}
	for _, c := range chunks {
		msgs = append(msgs, &bufferv1.PushRequest{Msg: &bufferv1.PushRequest_Chunk{Chunk: &bufferv1.EncryptedChunk{Index: c.Index, IsLast: c.IsLast, Ciphertext: c.Ciphertext}}})
	}
	return ph, msgs
}

func (m *member) pushMsgs(msgs []*bufferv1.PushRequest) (*bufferv1.PushResponse, error) {
	st, err := m.e.clips.Push(m.ctx())
	if err != nil {
		return nil, err
	}
	for _, msg := range msgs {
		if err := st.Send(msg); err != nil {
			break // server already failed; CloseAndRecv reports it
		}
	}
	return st.CloseAndRecv()
}

func (m *member) pushText(text string) *bufferv1.PushResponse {
	m.t.Helper()
	ns, _ := m.e.store.GetNamespace(m.ns)
	_, msgs := m.clipMsgs(ns.CurrentEpoch, bufferv1.ClipKind_CLIP_KIND_TEXT, e2e.MimeText, []byte(text), e2e.DefaultChunkSize)
	resp, err := m.pushMsgs(msgs)
	if err != nil {
		m.t.Fatal(err)
	}
	return resp
}

// subscribe opens an event stream and returns a channel of events.
type stream struct {
	events chan *bufferv1.Event
	err    chan error
	cancel context.CancelFunc
}

func (m *member) subscribe(req *bufferv1.SubscribeRequest) *stream {
	m.t.Helper()
	ctx, cancel := context.WithCancel(metadata.AppendToOutgoingContext(context.Background(), "authorization", "Bearer "+m.tokens.AccessToken))
	st, err := m.e.events.Subscribe(ctx, req)
	if err != nil {
		cancel()
		m.t.Fatal(err)
	}
	s := &stream{events: make(chan *bufferv1.Event, 1000), err: make(chan error, 1), cancel: cancel}
	go func() {
		for {
			ev, err := st.Recv()
			if err != nil {
				s.err <- err
				close(s.events)
				return
			}
			s.events <- ev
		}
	}()
	m.t.Cleanup(cancel)
	return s
}

// next returns the next event that is not a heartbeat/presence change.
func (s *stream) next(t *testing.T) *bufferv1.Event {
	t.Helper()
	for {
		select {
		case ev, ok := <-s.events:
			if !ok {
				t.Fatalf("stream closed: %v", <-s.err)
			}
			if ev.GetHeartbeat() != nil || ev.GetPresenceChanged() != nil {
				continue
			}
			return ev
		case <-time.After(5 * time.Second):
			t.Fatal("timeout waiting for event")
		}
	}
}

// waitFor returns the first event matching pred.
func (s *stream) waitFor(t *testing.T, what string, pred func(*bufferv1.Event) bool) *bufferv1.Event {
	t.Helper()
	deadline := time.After(5 * time.Second)
	for {
		select {
		case ev, ok := <-s.events:
			if !ok {
				t.Fatalf("stream closed while waiting for %s: %v", what, <-s.err)
			}
			if pred(ev) {
				return ev
			}
		case <-deadline:
			t.Fatalf("timeout waiting for %s", what)
		}
	}
}

// closedWith waits for the stream to end and checks code/reason.
func (s *stream) closedWith(t *testing.T, code codes.Code, reason bufferv1.ErrorReason) []*bufferv1.Event {
	t.Helper()
	var seen []*bufferv1.Event
	deadline := time.After(5 * time.Second)
	for {
		select {
		case ev, ok := <-s.events:
			if !ok {
				err := <-s.err
				expectErr(t, err, code, reason)
				return seen
			}
			seen = append(seen, ev)
		case <-deadline:
			t.Fatal("stream not closed")
		}
	}
}

func expectErr(t *testing.T, err error, code codes.Code, reason bufferv1.ErrorReason) {
	t.Helper()
	if err == nil {
		t.Fatalf("expected %v/%v, got nil", code, reason)
	}
	if status.Code(err) != code || apierr.ReasonOf(err) != reason {
		t.Fatalf("expected %v/%v, got %v/%v (%v)", code, reason, status.Code(err), apierr.ReasonOf(err), err)
	}
}
