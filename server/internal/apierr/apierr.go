// Package apierr builds gRPC errors carrying a google.rpc.ErrorInfo with
// domain "buffer.v1" (CONTRACT.md §3).
package apierr

import (
	"errors"
	"strconv"

	"google.golang.org/genproto/googleapis/rpc/errdetails"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"

	bufferv1 "buffer/server/gen/buffer/v1"
)

// Domain is the ErrorInfo domain of every Buffer error.
const Domain = "buffer.v1"

// New returns a status error with one ErrorInfo. kv are metadata key/value
// pairs and must have even length. msg is for logs only; never put secrets
// in it.
func New(code codes.Code, reason bufferv1.ErrorReason, msg string, kv ...string) error {
	if len(kv)%2 != 0 {
		panic("apierr: odd metadata key/value list")
	}
	info := &errdetails.ErrorInfo{Domain: Domain, Reason: reason.String()}
	if len(kv) > 0 {
		info.Metadata = make(map[string]string, len(kv)/2)
		for i := 0; i < len(kv); i += 2 {
			info.Metadata[kv[i]] = kv[i+1]
		}
	}
	st, err := status.New(code, msg).WithDetails(info)
	if err != nil { // cannot happen for ErrorInfo
		return status.Error(code, msg)
	}
	return st.Err()
}

func info(err error) *errdetails.ErrorInfo {
	if err == nil {
		return nil
	}
	var se interface{ GRPCStatus() *status.Status }
	if !errors.As(err, &se) {
		return nil
	}
	for _, d := range se.GRPCStatus().Details() {
		if i, ok := d.(*errdetails.ErrorInfo); ok {
			return i
		}
	}
	return nil
}

// ReasonOf extracts the ErrorReason of an error built by New (UNSPECIFIED
// otherwise).
func ReasonOf(err error) bufferv1.ErrorReason {
	i := info(err)
	if i == nil {
		return bufferv1.ErrorReason_ERROR_REASON_UNSPECIFIED
	}
	return bufferv1.ErrorReason(bufferv1.ErrorReason_value[i.Reason])
}

// MetadataOf returns the ErrorInfo metadata of an error built by New.
func MetadataOf(err error) map[string]string {
	i := info(err)
	if i == nil {
		return nil
	}
	return i.Metadata
}

// Internal is INTERNAL/INTERNAL.
func Internal() error {
	return New(codes.Internal, bufferv1.ErrorReason_ERROR_REASON_INTERNAL, "internal error")
}

// Malformed is INVALID_ARGUMENT/MALFORMED_REQUEST for field.
func Malformed(field string) error {
	return New(codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_MALFORMED_REQUEST, "malformed request", "field", field)
}

// InvalidID is INVALID_ARGUMENT/INVALID_ID for field.
func InvalidID(field string) error {
	return New(codes.InvalidArgument, bufferv1.ErrorReason_ERROR_REASON_INVALID_ID, "invalid id", "field", field)
}

// RateLimited is RESOURCE_EXHAUSTED/RATE_LIMITED; retryAfter is rounded up
// to at least one second.
func RateLimited(retryAfterSeconds int) error {
	if retryAfterSeconds < 1 {
		retryAfterSeconds = 1
	}
	return New(codes.ResourceExhausted, bufferv1.ErrorReason_ERROR_REASON_RATE_LIMITED, "rate limited",
		"retry_after_seconds", strconv.Itoa(retryAfterSeconds))
}

// Unauthenticated is UNAUTHENTICATED with the given reason.
func Unauthenticated(reason bufferv1.ErrorReason) error {
	return New(codes.Unauthenticated, reason, "unauthenticated")
}

// ShuttingDown is UNAVAILABLE/SERVER_SHUTTING_DOWN.
func ShuttingDown() error {
	return New(codes.Unavailable, bufferv1.ErrorReason_ERROR_REASON_SERVER_SHUTTING_DOWN, "server shutting down")
}
