package grpcserver

import (
	"bytes"
	"context"
	"errors"
	"log/slog"
	"net"
	"strings"
	"testing"

	"google.golang.org/grpc"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/peer"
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

func TestRateLimitIPv6Prefix(t *testing.T) {
	u, _ := RateLimit(1)
	ok := func(context.Context, any) (any, error) { return nil, nil }
	info := &grpc.UnaryServerInfo{}
	from := func(ip string) context.Context {
		return peer.NewContext(context.Background(), &peer.Peer{Addr: &net.TCPAddr{IP: net.ParseIP(ip), Port: 5000}})
	}
	if _, err := u(from("2001:db8:1:2::1"), nil, info, ok); err != nil {
		t.Fatal(err)
	}
	// another address of the same /64 shares the budget
	if _, err := u(from("2001:db8:1:2::ffff"), nil, info, ok); apierr.ReasonOf(err) != bufferv1.ErrorReason_ERROR_REASON_RATE_LIMITED {
		t.Fatalf("same /64: %v", err)
	}
	for _, ip := range []string{"2001:db8:1:3::1", "192.0.2.1", "192.0.2.2"} {
		if _, err := u(from(ip), nil, info, ok); err != nil {
			t.Fatalf("%s: %v", ip, err)
		}
	}
}
