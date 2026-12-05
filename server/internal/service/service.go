// Package service implements the Buffer gRPC services (AuthService,
// KeyService, ClipService, EventService, FileService) exactly per CONTRACT.md, plus the
// authentication interceptors and config hot-apply logic.
package service

import (
	"context"
	"crypto/rand"
	"errors"
	"io"
	"log/slog"
	"math"
	"sync"
	"sync/atomic"
	"time"

	"google.golang.org/grpc"
	"google.golang.org/grpc/codes"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/apierr"
	"buffer/server/internal/auth"
	"buffer/server/internal/blobstore"
	"buffer/server/internal/cache"
	"buffer/server/internal/config"
	"buffer/server/internal/hub"
	"buffer/server/internal/store"
	"buffer/server/internal/token"
)

// Protocol constants.
const (
	ProtocolVersion = 1
	MaxChunkSize    = 1 << 20
	// MinChunkSize bounds the chunk count of multi-chunk clips and files
	// (a single chunk may be smaller); clients use 1 MiB.
	MinChunkSize = 4096
	// MaxFilesPerNamespace caps the live files of a namespace.
	MaxFilesPerNamespace     = 10000
	DefaultHeartbeat         = 20 * time.Second
	DefaultPushIdleTimeout   = 60 * time.Second
	ParamsPerMinutePerIP     = 60
	RequestKeyPerMinute      = 6
	lastSeenWriteGranularity = time.Minute
)

// Options configure a Server.
type Options struct {
	Store store.Store
	// Blobs stores file ciphertext; nil disables FileService (limits report
	// max_file_bytes = 0 and the RPCs answer UNIMPLEMENTED).
	Blobs  blobstore.Store
	Hub    *hub.Hub
	Signer *token.Signer
	// Pass enables account-based authentication and device directory checks.
	Pass PassAuthorizer
	Push store.PushStore
	// Secret is the server secret (fake salts).
	Secret  []byte
	Config  *config.Config
	Log     *slog.Logger
	Now     func() time.Time
	Rand    io.Reader
	Version string
	// HeartbeatInterval of Subscribe streams (default 20 s).
	HeartbeatInterval time.Duration
	// PushIdleTimeout aborts idle Push and Upload streams (default 60 s).
	PushIdleTimeout time.Duration
	// Cache is the optional hot cache of recent ciphertext (nil: none); its
	// limits and TTLs come from Config.Cache.Redis (fixed at New: changes
	// require a restart).
	Cache cache.Cache
	// PartialUploadsSwept, if set, is called by the janitor with the number
	// of partial uploads it deleted (expired or of a removed namespace).
	PartialUploadsSwept func(n int)
}

// Server holds the state shared by all services.
type Server struct {
	opts      Options
	cfg       atomic.Pointer[config.Config]
	refresher *token.Refresher
	login     *auth.LoginGuard
	params    *auth.Limiter
	keyReq    *auth.Limiter
	cacheCfg  config.RedisCache

	locksMu sync.Mutex
	locks   map[string]*sync.Mutex

	mu            sync.Mutex
	lastClip      map[string]time.Time // monotonic received_at per namespace
	lastSeen      map[string]time.Time // last LastSeenAt write per ns/device
	removedAt     map[string]time.Time // namespaces missing from the config
	lastFile      map[string]time.Time // monotonic file received_at per namespace
	reserved      map[string]uint64    // quota reserved by in-flight uploads per namespace
	reservedFiles map[string]int       // in-flight uploads per namespace
	uploads       map[string]*upload   // ns\x00file_id of in-flight and kept partial uploads (files_resume.go)
}

// New creates a Server.
func New(o Options) *Server {
	if o.Now == nil {
		o.Now = time.Now
	}
	if o.Rand == nil {
		o.Rand = rand.Reader
	}
	if o.Log == nil {
		o.Log = slog.Default()
	}
	if o.HeartbeatInterval <= 0 {
		o.HeartbeatInterval = DefaultHeartbeat
	}
	if o.PushIdleTimeout <= 0 {
		o.PushIdleTimeout = DefaultPushIdleTimeout
	}
	if o.Version == "" {
		o.Version = "dev"
	}
	s := &Server{
		opts:          o,
		refresher:     &token.Refresher{Store: o.Store, Now: o.Now, Rand: o.Rand},
		login:         auth.NewLoginGuard(o.Config.Limits.LoginAttemptsPerMinute, o.Now),
		params:        auth.NewLimiter(ParamsPerMinutePerIP, o.Now),
		keyReq:        auth.NewLimiter(RequestKeyPerMinute, o.Now),
		locks:         map[string]*sync.Mutex{},
		lastClip:      map[string]time.Time{},
		lastSeen:      map[string]time.Time{},
		removedAt:     map[string]time.Time{},
		lastFile:      map[string]time.Time{},
		reserved:      map[string]uint64{},
		reservedFiles: map[string]int{},
		uploads:       map[string]*upload{},
		cacheCfg:      o.Config.Cache.Redis,
	}
	s.cfg.Store(o.Config)
	s.applyBlobLimits(o.Config)
	return s
}

// Register registers the services on g (FileService only with a blob store).
func (s *Server) Register(g grpc.ServiceRegistrar) {
	bufferv1.RegisterAuthServiceServer(g, &AuthService{s: s})
	bufferv1.RegisterKeyServiceServer(g, &KeyService{s: s})
	bufferv1.RegisterClipServiceServer(g, &ClipService{s: s})
	bufferv1.RegisterEventServiceServer(g, &EventService{s: s})
	if s.filesEnabled() {
		bufferv1.RegisterFileServiceServer(g, &FileService{s: s})
	}
}

// Config returns the current config.
func (s *Server) Config() *config.Config { return s.cfg.Load() }

func (s *Server) now() time.Time { return s.opts.Now() }

// lock serializes all mutations of a namespace.
func (s *Server) lock(ns string) func() {
	s.locksMu.Lock()
	m := s.locks[ns]
	if m == nil {
		m = &sync.Mutex{}
		s.locks[ns] = m
	}
	s.locksMu.Unlock()
	m.Lock()
	return m.Unlock
}

// internal logs err and returns INTERNAL. Never log secrets: callers pass
// only store/infrastructure errors.
func (s *Server) internal(ctx context.Context, op string, err error) error {
	s.opts.Log.ErrorContext(ctx, "internal error", "op", op, "error", err.Error())
	return apierr.Internal()
}

// publish is a shorthand for hub.Publish.
func (s *Server) publish(ns string, ev *bufferv1.Event, t hub.Target) {
	s.opts.Hub.Publish(ns, ev, t)
}

// retrySeconds rounds a wait up to whole seconds (at least 1).
func retrySeconds(d time.Duration) int {
	return max(1, int(math.Ceil(d.Seconds())))
}

func epochError(err error) error {
	var ee *store.EpochError
	if !errors.As(err, &ee) {
		return nil
	}
	cur := itoa(ee.Current)
	if errors.Is(err, store.ErrEpochExists) {
		return apierr.New(codes.AlreadyExists, bufferv1.ErrorReason_ERROR_REASON_EPOCH_ALREADY_EXISTS, "epoch already exists", "current_epoch", cur)
	}
	return apierr.New(codes.FailedPrecondition, bufferv1.ErrorReason_ERROR_REASON_EPOCH_NOT_NEXT, "epoch is not current+1", "current_epoch", cur)
}
