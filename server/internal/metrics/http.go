package metrics

import (
	"context"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/json"
	"errors"
	"log/slog"
	"net"
	"net/http"
	"strings"
	"time"

	"github.com/prometheus/client_golang/prometheus"
	"github.com/prometheus/client_golang/prometheus/promhttp"
)

// Check is one readiness condition.
type Check struct {
	Name string
	// Run returns nil when the condition holds. The error text is shown in
	// the /readyz response; it must not contain secrets.
	Run func(ctx context.Context) error
}

// HandlerOptions configure NewHandler.
type HandlerOptions struct {
	Gatherer prometheus.Gatherer
	// Token, if non-empty, is required as a bearer token on /metrics.
	Token string
	// Checks are evaluated by /readyz, in order.
	Checks []Check
	// CheckTimeout bounds all checks of one /readyz request (default 5 s).
	CheckTimeout time.Duration
	Log          *slog.Logger
}

// ReadyResponse is the JSON body of /readyz.
type ReadyResponse struct {
	// Status is "ready" or "not ready".
	Status string `json:"status"`
	// Checks maps a check name to "ok" or its error.
	Checks map[string]string `json:"checks"`
}

// NewHandler serves:
//
//	GET /healthz  200 "ok" while the process runs (liveness)
//	GET /readyz   200/503 with a ReadyResponse (readiness)
//	GET /metrics  Prometheus text format (bearer token if configured)
func NewHandler(o HandlerOptions) http.Handler {
	if o.CheckTimeout <= 0 {
		o.CheckTimeout = 5 * time.Second
	}
	if o.Log == nil {
		o.Log = slog.Default()
	}
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "text/plain; charset=utf-8")
		w.Header().Set("Cache-Control", "no-store")
		_, _ = w.Write([]byte("ok\n"))
	})
	mux.HandleFunc("GET /readyz", func(w http.ResponseWriter, r *http.Request) {
		ctx, cancel := context.WithTimeout(r.Context(), o.CheckTimeout)
		defer cancel()
		resp, ok := runChecks(ctx, o.Checks)
		w.Header().Set("Content-Type", "application/json")
		w.Header().Set("Cache-Control", "no-store")
		if !ok {
			w.WriteHeader(http.StatusServiceUnavailable)
		}
		_ = json.NewEncoder(w).Encode(resp)
	})
	metrics := promhttp.HandlerFor(o.Gatherer, promhttp.HandlerOpts{
		// A failing scrape-time query drops only its metrics.
		ErrorHandling: promhttp.ContinueOnError,
		ErrorLog:      slog.NewLogLogger(o.Log.Handler(), slog.LevelWarn),
	})
	mux.Handle("GET /metrics", requireToken(o.Token, metrics))
	return mux
}

func runChecks(ctx context.Context, checks []Check) (ReadyResponse, bool) {
	resp := ReadyResponse{Status: "ready", Checks: make(map[string]string, len(checks))}
	ok := true
	for _, c := range checks {
		err := c.Run(ctx)
		if err == nil {
			err = ctx.Err()
		}
		if err != nil {
			ok = false
			resp.Checks[c.Name] = err.Error()
			continue
		}
		resp.Checks[c.Name] = "ok"
	}
	if !ok {
		resp.Status = "not ready"
	}
	return resp, ok
}

// requireToken checks "Authorization: Bearer <token>" in constant time.
func requireToken(token string, next http.Handler) http.Handler {
	if token == "" {
		return next
	}
	want := sha256.Sum256([]byte(token))
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		got, found := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer ")
		sum := sha256.Sum256([]byte(got))
		if !found || subtle.ConstantTimeCompare(sum[:], want[:]) != 1 {
			w.Header().Set("WWW-Authenticate", `Bearer realm="buffer-metrics"`)
			http.Error(w, "unauthorized", http.StatusUnauthorized)
			return
		}
		next.ServeHTTP(w, r)
	})
}

// Server is the HTTP listener of the handler.
type Server struct {
	lis net.Listener
	srv *http.Server
}

// Listen binds addr (errors surface at startup, before serving).
func Listen(addr string, h http.Handler) (*Server, error) {
	lis, err := net.Listen("tcp", addr)
	if err != nil {
		return nil, err
	}
	return &Server{lis: lis, srv: &http.Server{
		Handler:           h,
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       10 * time.Second,
		WriteTimeout:      30 * time.Second,
		IdleTimeout:       60 * time.Second,
		MaxHeaderBytes:    16 << 10,
	}}, nil
}

// Addr is the bound address.
func (s *Server) Addr() net.Addr { return s.lis.Addr() }

// Serve serves until Shutdown (then returns nil).
func (s *Server) Serve() error {
	if err := s.srv.Serve(s.lis); !errors.Is(err, http.ErrServerClosed) {
		return err
	}
	return nil
}

// Shutdown stops accepting connections and waits for active requests until
// ctx is done, then closes them. It also releases the listener if Serve was
// never called.
func (s *Server) Shutdown(ctx context.Context) error {
	err := s.srv.Shutdown(ctx)
	if err != nil {
		err = s.srv.Close()
	}
	_ = s.lis.Close() // no-op error if Serve already closed it
	return err
}

// Close releases the listener of a Server that never served (startup
// failure paths).
func (s *Server) Close() error { return s.lis.Close() }
