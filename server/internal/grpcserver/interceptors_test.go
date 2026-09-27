package grpcserver

import (
	"bytes"
	"context"
	"errors"
	"log/slog"
	"strings"
	"testing"

	"google.golang.org/grpc"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/apierr"
)

type fakeStream struct{ grpc.ServerStream }

func (fakeStream) Context() context.Context { return context.Background() }

func TestRecovery(t *testing.T) {
	var buf bytes.Buffer
	u, s := Recovery(slog.New(slog.NewTextHandler(&buf, nil)))
	_, err := u(context.Background(), nil, &grpc.UnaryServerInfo{FullMethod: "/x"}, func(context.Context, any) (any, error) { panic("boom") })
	if status.Code(err) != codes.Internal || apierr.ReasonOf(err) != bufferv1.ErrorReason_ERROR_REASON_INTERNAL {
		t.Fatal(err)
	}
	err = s(nil, fakeStream{}, &grpc.StreamServerInfo{FullMethod: "/y"}, func(any, grpc.ServerStream) error { panic("boom") })
	if status.Code(err) != codes.Internal || !strings.Contains(buf.String(), "panic") {
		t.Fatal(err)
	}
	if _, err := u(context.Background(), nil, &grpc.UnaryServerInfo{}, func(context.Context, any) (any, error) { return 1, nil }); err != nil {
		t.Fatal(err)
	}
}

func TestLogging(t *testing.T) {
	var buf bytes.Buffer
	u, s := Logging(slog.New(slog.NewTextHandler(&buf, &slog.HandlerOptions{Level: slog.LevelDebug})))
	u(context.Background(), "secret-payload", &grpc.UnaryServerInfo{FullMethod: "/a"}, func(context.Context, any) (any, error) { return nil, nil })
	s(nil, fakeStream{}, &grpc.StreamServerInfo{FullMethod: "/b"}, func(any, grpc.ServerStream) error { return errors.New("x") })
	out := buf.String()
	if !strings.Contains(out, "method=/a") || !strings.Contains(out, "method=/b") || strings.Contains(out, "secret-payload") {
		t.Fatal(out)
	}
}

func TestRateLimitInterceptor(t *testing.T) {
	u, s := RateLimit(2)
	ok := func(context.Context, any) (any, error) { return nil, nil }
	info := &grpc.UnaryServerInfo{}
	u(context.Background(), nil, info, ok)
	u(context.Background(), nil, info, ok)
	if _, err := u(context.Background(), nil, info, ok); apierr.ReasonOf(err) != bufferv1.ErrorReason_ERROR_REASON_RATE_LIMITED {
		t.Fatal(err)
	}
	err := s(nil, fakeStream{}, &grpc.StreamServerInfo{}, func(any, grpc.ServerStream) error { return nil })
	if apierr.ReasonOf(err) != bufferv1.ErrorReason_ERROR_REASON_RATE_LIMITED {
		t.Fatal(err)
	}
	u2, s2 := RateLimit(10)
	if _, err := u2(context.Background(), nil, info, ok); err != nil {
		t.Fatal(err)
	}
	if err := s2(nil, fakeStream{}, &grpc.StreamServerInfo{}, func(any, grpc.ServerStream) error { return nil }); err != nil {
		t.Fatal(err)
	}
}
