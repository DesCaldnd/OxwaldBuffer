package apierr

import (
	"errors"
	"testing"

	"google.golang.org/genproto/googleapis/rpc/errdetails"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"

	bufferv1 "buffer/server/gen/buffer/v1"
)

func TestNew(t *testing.T) {
	err := New(codes.ResourceExhausted, bufferv1.ErrorReason_ERROR_REASON_RATE_LIMITED, "slow down", "retry_after_seconds", "7")
	st := status.Convert(err)
	if st.Code() != codes.ResourceExhausted || st.Message() != "slow down" {
		t.Fatalf("status %v", st)
	}
	if len(st.Details()) != 1 {
		t.Fatalf("details %v", st.Details())
	}
	info := st.Details()[0].(*errdetails.ErrorInfo)
	if info.Domain != "buffer.v1" || info.Reason != "ERROR_REASON_RATE_LIMITED" || info.Metadata["retry_after_seconds"] != "7" {
		t.Fatalf("info %v", info)
	}
	if r := ReasonOf(err); r != bufferv1.ErrorReason_ERROR_REASON_RATE_LIMITED {
		t.Fatalf("ReasonOf = %v", r)
	}
	if MetadataOf(err)["retry_after_seconds"] != "7" {
		t.Fatal("metadata")
	}
}

func TestOddMetadataPanics(t *testing.T) {
	defer func() {
		if recover() == nil {
			t.Fatal("expected panic")
		}
	}()
	_ = New(codes.Internal, bufferv1.ErrorReason_ERROR_REASON_INTERNAL, "x", "k") //nolint:staticcheck // SA5012: the odd count is the point
}

func TestReasonOfOther(t *testing.T) {
	if ReasonOf(nil) != bufferv1.ErrorReason_ERROR_REASON_UNSPECIFIED {
		t.Fatal("nil")
	}
	if ReasonOf(errors.New("x")) != bufferv1.ErrorReason_ERROR_REASON_UNSPECIFIED {
		t.Fatal("plain")
	}
	if ReasonOf(status.Error(codes.Internal, "x")) != bufferv1.ErrorReason_ERROR_REASON_UNSPECIFIED {
		t.Fatal("no details")
	}
	if MetadataOf(errors.New("x")) != nil {
		t.Fatal("metadata of plain")
	}
}

func TestHelpers(t *testing.T) {
	checks := []struct {
		err  error
		code codes.Code
		r    bufferv1.ErrorReason
	}{
		{Internal(), codes.Internal, bufferv1.ErrorReason_ERROR_REASON_INTERNAL},
		{Malformed("f"), codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_MALFORMED_REQUEST},
		{InvalidID("device_id"), codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_ID},
		{RateLimited(3), codes.ResourceExhausted, bufferv1.ErrorReason_ERROR_REASON_RATE_LIMITED},
		{Unauthenticated(bufferv1.ErrorReason_ERROR_REASON_TOKEN_MISSING), codes.Unauthenticated, bufferv1.ErrorReason_ERROR_REASON_TOKEN_MISSING},
		{ShuttingDown(), codes.Unavailable, bufferv1.ErrorReason_ERROR_REASON_SERVER_SHUTTING_DOWN},
	}
	for _, c := range checks {
		if status.Code(c.err) != c.code || ReasonOf(c.err) != c.r {
			t.Errorf("%v: got %v/%v", c.err, status.Code(c.err), ReasonOf(c.err))
		}
	}
	if MetadataOf(RateLimited(0))["retry_after_seconds"] != "1" {
		t.Error("retry_after must be at least 1")
	}
}
