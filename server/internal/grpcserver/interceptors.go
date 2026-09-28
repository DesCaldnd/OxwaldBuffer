package grpcserver

import (
	"context"
	"log/slog"
	"runtime/debug"
	"time"

	"google.golang.org/grpc"
	"google.golang.org/grpc/status"

	"buffer/server/internal/apierr"
	"buffer/server/internal/auth"
	"buffer/server/internal/service"
)

// Recovery turns panics into INTERNAL errors (stack only in the log).
func Recovery(log *slog.Logger) (grpc.UnaryServerInterceptor, grpc.StreamServerInterceptor) {
	rec := func(ctx context.Context, method string, err *error) {
		if r := recover(); r != nil {
			log.ErrorContext(ctx, "panic in handler", "method", method, "panic", r, "stack", string(debug.Stack()))
			*err = apierr.Internal()
		}
	}
	unary := func(ctx context.Context, req any, info *grpc.UnaryServerInfo, h grpc.UnaryHandler) (resp any, err error) {
		defer rec(ctx, info.FullMethod, &err)
		return h(ctx, req)
	}
	stream := func(srv any, ss grpc.ServerStream, info *grpc.StreamServerInfo, h grpc.StreamHandler) (err error) {
		defer rec(ss.Context(), info.FullMethod, &err)
		return h(srv, ss)
	}
	return unary, stream
}

// Logging logs method, peer, code and duration. Payloads and metadata
// (tokens, secrets, ciphertext) are never logged.
func Logging(log *slog.Logger) (grpc.UnaryServerInterceptor, grpc.StreamServerInterceptor) {
	logCall := func(ctx context.Context, method string, start time.Time, err error) {
		lvl := slog.LevelDebug
		if err != nil {
			lvl = slog.LevelInfo
		}
		log.Log(ctx, lvl, "rpc", "method", method, "peer", service.PeerIP(ctx), "code", status.Code(err).String(),
			"reason", apierr.ReasonOf(err).String(), "duration", time.Since(start).Round(time.Microsecond))
	}
	unary := func(ctx context.Context, req any, info *grpc.UnaryServerInfo, h grpc.UnaryHandler) (any, error) {
		start := time.Now()
		resp, err := h(ctx, req)
		logCall(ctx, info.FullMethod, start, err)
		return resp, err
	}
	stream := func(srv any, ss grpc.ServerStream, info *grpc.StreamServerInfo, h grpc.StreamHandler) error {
		start := time.Now()
		err := h(srv, ss)
		logCall(ss.Context(), info.FullMethod, start, err)
		return err
	}
	return unary, stream
}

// RateLimit applies a coarse per-IP limit on every RPC (flood protection;
// the fine-grained limits of CONTRACT.md §10 live in the services).
func RateLimit(perMinute int) (grpc.UnaryServerInterceptor, grpc.StreamServerInterceptor) {
	l := auth.NewLimiter(perMinute, nil)
	check := func(ctx context.Context) error {
		if ok, wait := l.Allow(auth.IPKey(service.PeerIP(ctx))); !ok {
			return apierr.RateLimited(int(wait.Seconds()) + 1)
		}
		return nil
	}
	unary := func(ctx context.Context, req any, info *grpc.UnaryServerInfo, h grpc.UnaryHandler) (any, error) {
		if err := check(ctx); err != nil {
			return nil, err
		}
		return h(ctx, req)
	}
	stream := func(srv any, ss grpc.ServerStream, info *grpc.StreamServerInfo, h grpc.StreamHandler) error {
		if err := check(ss.Context()); err != nil {
			return err
		}
		return h(srv, ss)
	}
	return unary, stream
}
