// Package grpcserver assembles the Buffer server: TLS, interceptors, gRPC
// health, config hot-apply, janitor, startup banner and graceful shutdown.
package grpcserver

import (
	"context"
	"fmt"
	"io"
	"log/slog"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"time"

	"google.golang.org/grpc"
	"google.golang.org/grpc/credentials"
	"google.golang.org/grpc/health"
	healthpb "google.golang.org/grpc/health/grpc_health_v1"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/apierr"
	"buffer/server/internal/blobstore"
	"buffer/server/internal/bootstrap"
	"buffer/server/internal/cache"
	"buffer/server/internal/config"
	"buffer/server/internal/fcm"
	"buffer/server/internal/hub"
	"buffer/server/internal/metrics"
	"buffer/server/internal/passclient"
	"buffer/server/internal/service"
	"buffer/server/internal/store"
	"buffer/server/internal/store/bolt"
	"buffer/server/internal/store/postgres"
	"buffer/server/internal/telemetry"
	"buffer/server/internal/token"
	"buffer/server/internal/transport"
)

// Options configure an App.
type Options struct {
	ConfigPath string
	DataDir    string
	Version    string
	Revision   string
	// LogOutput receives logs and the banner (default os.Stderr).
	LogOutput io.Writer
	// ListenOverride replaces config "listen" (tests).
	ListenOverride string
	// WatchInterval is the config polling interval (default 10 s).
	WatchInterval time.Duration
	// ShutdownTimeout bounds the graceful stop (default 15 s).
	ShutdownTimeout time.Duration
	// JanitorInterval (default 1 min).
	JanitorInterval time.Duration
	// RPCPerMinutePerIP is the coarse flood limit (default 1200).
	RPCPerMinutePerIP int
	// S3ProbeTimeout bounds the startup probe of the S3 tier (default 20 s).
	S3ProbeTimeout time.Duration
}

// App is a configured, listening server.
type App struct {
	opts     Options
	log      *slog.Logger
	level    *slog.LevelVar
	cfg      *config.Config
	salter   config.Salter
	store    store.Store
	pass     *passclient.Client
	push     *fcm.Client
	hub      *hub.Hub
	srv      *service.Server
	grpc     *grpc.Server
	health   *health.Server
	lis      net.Listener
	tls      *TLSSetup
	bannerTx string

	blobs *blobstore.Tiered
	// cache is the optional Redis hot cache (nil: cache.redis not set).
	cache   *cache.Redis
	metrics *metrics.Metrics
	// httpSrv serves /healthz, /readyz, /metrics (nil if metrics.listen is
	// empty).
	httpSrv *metrics.Server
	serving atomic.Bool
	// telemetry serves TelemetryService (client metrics, error reports).
	telemetry *telemetry.Service
}

// New prepares everything and starts listening (but does not serve yet).
func New(o Options) (*App, error) {
	if o.LogOutput == nil {
		o.LogOutput = os.Stderr
	}
	if o.ShutdownTimeout <= 0 {
		o.ShutdownTimeout = 15 * time.Second
	}
	if o.JanitorInterval <= 0 {
		o.JanitorInterval = time.Minute
	}
	if o.RPCPerMinutePerIP <= 0 {
		o.RPCPerMinutePerIP = 1200
	}
	if o.S3ProbeTimeout <= 0 {
		o.S3ProbeTimeout = 20 * time.Second
	}
	a := &App{opts: o, level: new(slog.LevelVar)}
	a.log = slog.New(slog.NewTextHandler(o.LogOutput, &slog.HandlerOptions{Level: a.level}))
	mat, err := bootstrap.Load(o.DataDir)
	if err != nil {
		return nil, err
	}
	if mat.Created {
		a.log.Info("created server keys", "data_dir", o.DataDir)
	}
	a.salter = config.SecretSalter(mat.ServerSecret)
	if a.cfg, err = config.LoadAndHash(o.ConfigPath, a.salter, a.log); err != nil {
		return nil, err
	}
	a.log = NewLogger(a.cfg.Log, o.LogOutput, a.level)
	for _, w := range a.cfg.Warnings {
		a.log.Warn("config: " + w)
	}
	a.tls = &TLSSetup{}
	if os.Getenv("BUFFER_GRPC_BEHIND_TLS_PROXY") != "true" {
		if a.tls, err = BuildTLS(a.cfg, o.DataDir); err != nil {
			return nil, err
		}
	}
	a.metrics = metrics.New(metrics.Options{Version: o.Version, NamespaceLabels: a.cfg.Metrics.NamespaceLabels})
	metricsToken, err := a.cfg.Metrics.ResolveToken()
	if err != nil {
		return nil, err
	}
	if a.store, err = a.openStore(); err != nil {
		return nil, err
	}
	blobs, err := a.openBlobs()
	if err != nil {
		_ = a.store.Close()
		return nil, fmt.Errorf("file storage: %w", err)
	}
	for name, dir := range blobs.Tiers() {
		free, ferr := blobstore.StatfsFree(dir)
		attrs := []any{"tier", name, "dir", dir}
		if ferr == nil {
			attrs = append(attrs, "free_mb", free>>20)
		}
		a.log.Info("file storage tier", attrs...)
	}
	a.blobs = blobs
	if a.cache, err = a.openCache(mat.ServerSecret); err != nil {
		_ = a.store.Close()
		return nil, err
	}
	// Error returns from here on release the store and the cache.
	closeOnErr := func() {
		if a.cache != nil {
			_ = a.cache.Close()
		}
		if a.pass != nil {
			_ = a.pass.Close()
		}
		_ = a.store.Close()
	}
	a.hub = hub.New(hub.Options{})
	so := service.Options{
		Store: instrumentedStore{Store: a.store, m: a.metrics}, Blobs: blobs, Hub: a.hub, Signer: token.NewSigner(mat.JWTKey, nil), Secret: mat.ServerSecret,
		Config: a.cfg, Log: a.log, Version: o.Version,
		PartialUploadsSwept: func(n int) { a.metrics.JanitorDeleted(metrics.DeletedPartialUploads, n) },
	}
	if a.cache != nil {
		so.Cache = a.cache
	}
	if issuer := os.Getenv("BUFFER_PASS_ISSUER"); issuer != "" {
		authority := os.Getenv("BUFFER_PASS_GRPC_AUTHORITY")
		if authority == "" {
			closeOnErr()
			return nil, fmt.Errorf("BUFFER_PASS_GRPC_AUTHORITY is required with BUFFER_PASS_ISSUER")
		}
		a.pass, err = passclient.New(issuer, authority)
		if err != nil {
			closeOnErr()
			return nil, err
		}
		so.Pass = a.pass
	}
	if credentialsPath := os.Getenv("BUFFER_FCM_CREDENTIALS_FILE"); credentialsPath != "" {
		pushStore, ok := a.store.(store.PushStore)
		if !ok || a.pass == nil {
			closeOnErr()
			return nil, fmt.Errorf("configure PostgreSQL and OxwaldPass before enabling Firebase notifications")
		}
		a.push, err = fcm.New(credentialsPath, pushStore, a.log)
		if err != nil {
			closeOnErr()
			return nil, err
		}
		so.Push = pushStore
	}
	a.srv = service.New(so)
	if err := a.srv.SyncConfig(context.Background()); err != nil {
		closeOnErr()
		return nil, err
	}
	if err := a.srv.ReconcileFiles(context.Background()); err != nil {
		closeOnErr()
		return nil, fmt.Errorf("reconciling files: %w", err)
	}
	if err := a.metrics.RegisterSource(&metricsSource{a: a, now: time.Now, free: blobstore.StatfsFree}); err != nil {
		closeOnErr()
		return nil, err
	}
	a.telemetry = telemetry.New(telemetry.Options{Config: a.cfg.Telemetry, NamespaceLabels: a.metrics.NamespaceLabels(),
		Secret: mat.ServerSecret, Log: a.log, Principal: principalFrom})
	if err := a.telemetry.Register(a.metrics.Registry()); err != nil {
		closeOnErr()
		return nil, err
	}
	a.buildGRPC()
	if l := a.cfg.Metrics.Listen; l != "" {
		h := metrics.NewHandler(metrics.HandlerOptions{Gatherer: a.metrics.Registry(), Token: metricsToken,
			Checks: a.readinessChecks(), Log: a.log})
		digest := os.Getenv("BUFFER_IMAGE_DIGEST")
		withRelease := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			if r.URL.Path == "/readyz" {
				w.Header().Set("X-OxwaldBuffer-Version", o.Version)
				w.Header().Set("X-OxwaldBuffer-Revision", o.Revision)
				w.Header().Set("X-OxwaldBuffer-Image-Digest", digest)
			}
			h.ServeHTTP(w, r)
		})
		if a.httpSrv, err = metrics.Listen(l, withRelease); err != nil {
			closeOnErr()
			return nil, fmt.Errorf("metrics listen %s: %w", l, err)
		}
	}
	listen := a.cfg.Listen
	if o.ListenOverride != "" {
		listen = o.ListenOverride
	}
	if a.lis, err = net.Listen("tcp", listen); err != nil {
		if a.httpSrv != nil {
			_ = a.httpSrv.Close()
		}
		closeOnErr()
		return nil, fmt.Errorf("listen %s: %w", listen, err)
	}
	a.bannerTx = Banner(BannerInfo{
		Version: o.Version, Listen: listen, TLSMode: a.cfg.TLS.Mode, PublicAddress: a.cfg.PublicAddress,
		CertSHA256: a.tls.CertSHA256, Namespaces: a.namespaceCounts(),
	})
	return a, nil
}

func (a *App) openStore() (store.Store, error) {
	dsn := strings.TrimSpace(os.Getenv("BUFFER_DATABASE_URL"))
	if dsn == "" {
		return bolt.Open(a.dbPath())
	}
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	return postgres.Open(ctx, dsn)
}

// openBlobs opens the tiered blob store: <data>/files, the optional large
// files directory and the optional S3/MinIO tier (README §6.1). The S3 tier
// is probed at startup (connectivity, bucket creation, write/read/delete) so
// that a misconfiguration fails fast with an actionable error.
func (a *App) openBlobs() (*blobstore.Tiered, error) {
	primary := filepath.Join(a.opts.DataDir, "files")
	fs := a.cfg.FileStorage
	o := blobstore.TieredOptions{PrimaryDir: primary, LargeDir: fs.LargeFilesDir, Logger: a.log}
	if fs.S3.Enabled() {
		access, secret, err := fs.S3.Credentials(nil)
		if err != nil {
			return nil, err
		}
		staging, err := a.cfg.S3StagingDir(primary)
		if err != nil {
			return nil, err
		}
		a.log.Info("file storage: connecting to S3", "config", fs.S3.String())
		ctx, cancel := context.WithTimeout(context.Background(), a.opts.S3ProbeTimeout+5*time.Second)
		defer cancel()
		s3, err := blobstore.OpenS3(ctx, blobstore.S3Options{
			Endpoint: fs.S3.Endpoint, UseSSL: fs.S3.UseSSL, Bucket: fs.S3.Bucket, Region: fs.S3.Region,
			AccessKey: access, SecretKey: secret, VirtualHost: !fs.S3.PathStyle, Prefix: fs.S3.Prefix,
			StagingDir: staging, ProbeTimeout: a.opts.S3ProbeTimeout,
		})
		if err != nil {
			return nil, err
		}
		a.log.Info("file storage: S3 tier ready", "s3", s3.Describe(), "applies_to", fs.S3.AppliesTo)
		o.S3, o.S3AppliesTo = s3, fs.S3.AppliesTo
	}
	return blobstore.OpenTiered(o)
}

// openCache creates the optional Redis hot cache (README §6.6). It never
// fails because Redis is unreachable (the cache is fail-open); only an
// unreadable password file is fatal.
func (a *App) openCache(secret []byte) (*cache.Redis, error) {
	rc := a.cfg.Cache.Redis
	if !rc.Enabled() {
		return nil, nil
	}
	pw, err := rc.Password()
	if err != nil {
		return nil, err
	}
	c := cache.NewRedis(cache.RedisOptions{
		Addr: rc.Addr, Password: pw, DB: rc.DB, OpTimeout: rc.OpTimeout,
		KeyPrefix: cache.InstancePrefix(secret), Observer: a.metrics, Log: a.log,
	})
	a.metrics.InitCacheLabels()
	a.log.Info("hot cache enabled", "config", rc.String())
	go func() {
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		if err := c.Ping(ctx); err != nil {
			a.log.Warn("hot cache: redis not reachable yet (requests bypass it until it is)", "addr", rc.Addr, "error", err.Error())
		}
	}()
	return c, nil
}

// NewLogger builds the slog logger for the config's log settings.
func NewLogger(c config.Log, w io.Writer, level *slog.LevelVar) *slog.Logger {
	level.Set(parseLevel(c.Level))
	opts := &slog.HandlerOptions{Level: level}
	if c.Format == "json" {
		return slog.New(slog.NewJSONHandler(w, opts))
	}
	return slog.New(slog.NewTextHandler(w, opts))
}

func parseLevel(s string) slog.Level {
	var l slog.Level
	if err := l.UnmarshalText([]byte(s)); err != nil {
		return slog.LevelInfo
	}
	return l
}

// Transport limits (see package transport).
const (
	MaxRecvMsgSize       = transport.MaxRecvMsgSize
	MaxConcurrentStreams = transport.MaxConcurrentStreams
	MaxConnectionIdle    = transport.MaxConnectionIdle
)

func (a *App) buildGRPC() {
	mu, ms := a.metrics.UnaryInterceptor(), a.metrics.StreamInterceptor()
	ru, rs := Recovery(a.log)
	lu, ls := Logging(a.log)
	qu, qs := RateLimit(a.opts.RPCPerMinutePerIP)
	opts := append(transport.ServerOptions(),
		grpc.ChainUnaryInterceptor(mu, ru, lu, qu, a.srv.UnaryAuth),
		grpc.ChainStreamInterceptor(ms, rs, ls, qs, a.srv.StreamAuth),
	)
	if a.tls.Config != nil {
		opts = append(opts, grpc.Creds(credentials.NewTLS(a.tls.Config)))
	}
	a.grpc = grpc.NewServer(opts...)
	a.srv.Register(a.grpc)
	bufferv1.RegisterTelemetryServiceServer(a.grpc, a.telemetry)
	a.health = health.NewServer()
	healthpb.RegisterHealthServer(a.grpc, a.health)
}

// principalFrom adapts the service's auth principal for TelemetryService.
func principalFrom(ctx context.Context) (string, string, bool) {
	p, ok := service.PrincipalFrom(ctx)
	return p.Namespace, p.DeviceID, ok
}

func (a *App) namespaceCounts() []NamespaceCount {
	var out []NamespaceCount
	for _, ns := range a.srv.Config().Namespaces {
		n := 0
		if ds, err := a.store.ListDevices(ns.Name); err == nil {
			for _, d := range ds {
				if !d.Revoked {
					n++
				}
			}
		}
		out = append(out, NamespaceCount{Name: ns.Name, Devices: n})
	}
	return out
}

// Addr is the listening address.
func (a *App) Addr() net.Addr { return a.lis.Addr() }

// MetricsAddr is the address of the metrics HTTP listener (nil if
// disabled).
func (a *App) MetricsAddr() net.Addr {
	if a.httpSrv == nil {
		return nil
	}
	return a.httpSrv.Addr()
}

// Metrics exposes the metrics registry (tests).
func (a *App) Metrics() *metrics.Metrics { return a.metrics }

func (a *App) dbPath() string { return filepath.Join(a.opts.DataDir, "buffer.db") }

// CertSHA256 is the pinned certificate fingerprint (nil for ACME).
func (a *App) CertSHA256() []byte { return a.tls.CertSHA256 }

// Banner is the startup banner text.
func (a *App) Banner() string { return a.bannerTx }

// Service exposes the service layer (tests).
func (a *App) Service() *service.Server { return a.srv }

// Run serves until ctx is done, then shuts down gracefully: health goes
// NOT_SERVING, event streams end with UNAVAILABLE/SERVER_SHUTTING_DOWN,
// in-flight RPCs (Push) finish within ShutdownTimeout.
func (a *App) Run(ctx context.Context) error {
	fmt.Fprint(a.opts.LogOutput, a.bannerTx)
	bg, stopBG := context.WithCancel(ctx)
	defer stopBG()
	go a.watch(bg)
	if a.pass != nil {
		go a.pass.RunPulse(bg)
	}
	janitorDone := make(chan struct{})
	go func() {
		defer close(janitorDone)
		a.runJanitor(bg)
	}()
	pushDone := make(chan struct{})
	if a.push != nil {
		go func() {
			defer close(pushDone)
			a.push.Run(bg)
		}()
	} else {
		close(pushDone)
	}
	a.telemetry.Start()
	serveErr := make(chan error, 1)
	go func() { serveErr <- a.grpc.Serve(a.lis) }()
	httpDone := make(chan struct{})
	if a.httpSrv != nil {
		go func() {
			defer close(httpDone)
			if err := a.httpSrv.Serve(); err != nil {
				a.log.Error("metrics listener stopped", "error", err.Error())
			}
		}()
		a.log.Info("metrics listener started", "addr", a.httpSrv.Addr().String())
	} else {
		close(httpDone)
	}
	a.health.SetServingStatus("", healthpb.HealthCheckResponse_SERVING)
	a.serving.Store(true)
	a.log.Info("server started", "addr", a.lis.Addr().String())
	var err error
	select {
	case <-ctx.Done():
	case err = <-serveErr:
	}
	// A sweep in progress finishes before the cache and the store close
	// (its deletions and their cache invalidations are not lost).
	stopBG()
	<-janitorDone
	<-pushDone
	a.shutdown()
	<-httpDone
	return err
}

func (a *App) shutdown() {
	a.log.Info("shutting down")
	a.serving.Store(false)
	a.health.Shutdown()
	a.hub.CloseAll(apierr.ShuttingDown())
	done := make(chan struct{})
	go func() { a.grpc.GracefulStop(); close(done) }()
	select {
	case <-done:
	case <-time.After(a.opts.ShutdownTimeout):
		a.log.Warn("graceful stop timed out, forcing")
		a.grpc.Stop()
	}
	// Queued client error reports go to Loki before the process exits.
	tctx, tcancel := context.WithTimeout(context.Background(), 5*time.Second)
	if err := a.telemetry.Close(tctx); err != nil {
		a.log.Warn("flushing client error reports", "error", err.Error())
	}
	tcancel()
	// The metrics listener stays up during the graceful stop (/readyz
	// reports "serving" as failing); it closes before the store.
	if a.httpSrv != nil {
		ctx, cancel := context.WithTimeout(context.Background(), time.Second)
		if err := a.httpSrv.Shutdown(ctx); err != nil {
			a.log.Warn("closing metrics listener", "error", err.Error())
		}
		cancel()
	}
	if a.cache != nil {
		if err := a.cache.Close(); err != nil {
			a.log.Warn("closing hot cache", "error", err.Error())
		}
	}
	if err := a.store.Close(); err != nil {
		a.log.Error("closing store", "error", err.Error())
	}
	if a.pass != nil {
		_ = a.pass.Close()
	}
}

func (a *App) watch(ctx context.Context) {
	w := &config.Watcher{
		Path:     a.opts.ConfigPath,
		Interval: a.opts.WatchInterval,
		Load: func(p string) (*config.Config, error) {
			c, err := config.LoadAndHash(p, a.salter, a.log)
			a.metrics.ConfigReload(err == nil)
			return c, err
		},
		OnChange: a.apply,
		Log:      a.log,
	}
	if err := w.Run(ctx, a.cfg.Raw()); err != nil {
		a.log.Error("config watcher stopped", "error", err.Error())
	}
}

func (a *App) apply(c *config.Config) {
	old := a.srv.Config()
	if c.Listen != old.Listen || c.TLS != old.TLS {
		a.log.Warn("config: changes of \"listen\" and \"tls\" take effect after a restart")
	}
	if c.Metrics != old.Metrics {
		a.log.Warn("config: changes of \"metrics\" take effect after a restart")
	}
	if c.FileStorage.LargeFilesDir != old.FileStorage.LargeFilesDir {
		a.log.Warn("config: changes of \"file_storage.large_files_dir\" take effect after a restart")
	}
	if c.Cache != old.Cache {
		a.log.Warn("config: changes of \"cache\" take effect after a restart")
	}
	if c.FileStorage.S3 != old.FileStorage.S3 {
		a.log.Warn("config: changes of \"file_storage.s3\" take effect after a restart")
	}
	if c.Telemetry.LokiURL != old.Telemetry.LokiURL || c.Telemetry.LokiTenant != old.Telemetry.LokiTenant {
		a.log.Warn("config: changes of \"telemetry.loki_url\" and \"telemetry.loki_tenant\" take effect after a restart")
	}
	a.telemetry.SetEnabled(c.Telemetry.Enabled)
	a.level.Set(parseLevel(c.Log.Level))
	for _, w := range c.Warnings {
		a.log.Warn("config: " + w)
	}
	a.srv.ApplyConfig(context.Background(), c)
}
