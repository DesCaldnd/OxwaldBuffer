package metrics

import (
	"context"
	"time"

	"github.com/prometheus/client_golang/prometheus"
	"google.golang.org/grpc"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/apierr"
)

// transfer describes a streaming method whose chunk bytes are counted.
type transfer struct {
	recv          bool // chunks arrive in client messages (else server messages)
	count, volume prometheus.Counter
}

func (m *Metrics) transferOf(method string) *transfer {
	switch method {
	case bufferv1.ClipService_Push_FullMethodName:
		return &transfer{recv: true, count: m.clipsPushed, volume: m.clipsPushedBytes}
	case bufferv1.ClipService_Fetch_FullMethodName:
		return &transfer{count: m.clipsFetched, volume: m.clipsFetchedBytes}
	case bufferv1.FileService_Upload_FullMethodName:
		return &transfer{recv: true, count: m.filesUploaded, volume: m.filesUploadedBytes}
	case bufferv1.FileService_Download_FullMethodName:
		return &transfer{count: m.filesDownloaded, volume: m.filesDownloadedBytes}
	}
	return nil
}

func (m *Metrics) observe(method string, start time.Time, err error) codes.Code {
	code := status.Code(err)
	c := code.String()
	m.rpcTotal.WithLabelValues(method, c).Inc()
	m.rpcDuration.WithLabelValues(method, c).Observe(time.Since(start).Seconds())
	return code
}

// UnaryInterceptor records request counts and latency, and login results.
// Install it first in the chain so that it sees the final status (after
// panic recovery) and rejected calls (rate limit, authentication).
func (m *Metrics) UnaryInterceptor() grpc.UnaryServerInterceptor {
	return func(ctx context.Context, req any, info *grpc.UnaryServerInfo, h grpc.UnaryHandler) (any, error) {
		start := time.Now()
		resp, err := h(ctx, req)
		code := m.observe(info.FullMethod, start, err)
		if info.FullMethod == bufferv1.AuthService_Login_FullMethodName {
			m.logins.WithLabelValues(loginResult(code, err)).Inc()
		}
		return resp, err
	}
}

func loginResult(code codes.Code, err error) string {
	switch {
	case code == codes.OK:
		return LoginSuccess
	case apierr.ReasonOf(err) == bufferv1.ErrorReason_ERROR_REASON_RATE_LIMITED:
		return LoginRateLimited
	default:
		return LoginFailure
	}
}

// StreamInterceptor records request counts and latency, and the transfers
// of Push, Fetch, Upload and Download (count on success; ciphertext chunk
// bytes as they pass, so interrupted transfers are included).
func (m *Metrics) StreamInterceptor() grpc.StreamServerInterceptor {
	return func(srv any, ss grpc.ServerStream, info *grpc.StreamServerInfo, h grpc.StreamHandler) error {
		start := time.Now()
		t := m.transferOf(info.FullMethod)
		if t != nil {
			ss = &countingStream{ServerStream: ss, t: t}
		}
		err := h(srv, ss)
		if code := m.observe(info.FullMethod, start, err); code == codes.OK && t != nil {
			t.count.Inc()
		}
		return err
	}
}

// chunked is implemented by PushRequest, FetchResponse, UploadRequest and
// DownloadResponse.
type chunked interface {
	GetChunk() *bufferv1.EncryptedChunk
}

func chunkBytes(msg any) int {
	if c, ok := msg.(chunked); ok {
		return len(c.GetChunk().GetCiphertext())
	}
	return 0
}

type countingStream struct {
	grpc.ServerStream
	t *transfer
}

func (s *countingStream) RecvMsg(msg any) error {
	err := s.ServerStream.RecvMsg(msg)
	if err == nil && s.t.recv {
		s.t.volume.Add(float64(chunkBytes(msg)))
	}
	return err
}

func (s *countingStream) SendMsg(msg any) error {
	err := s.ServerStream.SendMsg(msg)
	if err == nil && !s.t.recv {
		s.t.volume.Add(float64(chunkBytes(msg)))
	}
	return err
}
