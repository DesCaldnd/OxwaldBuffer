package service

import (
	"context"
	"sync/atomic"
	"testing"
	"time"

	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/metadata"
	"google.golang.org/grpc/status"

	bufferv1 "buffer/server/gen/buffer/v1"
)

type testPassAuthorizer func(ctx context.Context, token, namespace string) (PassAccess, error)

func (authorize testPassAuthorizer) Authorize(ctx context.Context, token, namespace string) (PassAccess, error) {
	return authorize(ctx, token, namespace)
}

func TestOxwaldPassBindsRegisteredKeysAndIsolatesNamespaces(t *testing.T) {
	const user = "8170e44f-702e-423f-804b-14a5140b9ab2"
	const first = "8170e44f-702e-423f-804b-14a5140b9ab3"
	const second = "8170e44f-702e-423f-804b-14a5140b9ab4"
	const otherUser = "8170e44f-702e-423f-804b-14a5140b9ab5"
	const ns = "personal-" + user
	one := PassDevice{ID: first, UserID: user, ExchangeKey: randBytes(32), SigningKey: randBytes(32)}
	two := PassDevice{ID: second, UserID: user, ExchangeKey: randBytes(32), SigningKey: randBytes(32)}
	var registry atomic.Value
	registry.Store([]PassDevice{one, two})
	authorize := testPassAuthorizer(func(_ context.Context, bearer, namespace string) (PassAccess, error) {
		if namespace != ns || bearer != first && bearer != second {
			return PassAccess{}, status.Error(codes.PermissionDenied, "space denied")
		}
		return PassAccess{UserID: user, DeviceID: bearer, SessionID: bearer, ExpiresAt: time.Now().Add(time.Minute), Devices: registry.Load().([]PassDevice)}, nil
	})
	env := newEnv(t, configJSON(""), func(o *Options) { o.Pass = authorize })
	ctx := func(device, scope string) context.Context {
		return metadata.AppendToOutgoingContext(context.Background(), "authorization", "Bearer "+device, namespaceHeader, scope)
	}
	request := func(device PassDevice) *bufferv1.LoginRequest {
		return &bufferv1.LoginRequest{Namespace: ns, DeviceId: device.ID, PublicKey: device.ExchangeKey,
			SigningPublicKey: device.SigningKey, ProtocolVersion: ProtocolVersion, DisplayName: "Test device"}
	}
	if _, err := env.auth.Login(ctx(first, ns), request(two)); status.Code(err) != codes.PermissionDenied {
		t.Fatalf("other device login: %v", err)
	}
	tampered := request(one)
	tampered.PublicKey = randBytes(32)
	if _, err := env.auth.Login(ctx(first, ns), tampered); status.Code(err) != codes.PermissionDenied {
		t.Fatalf("wrong directory key: %v", err)
	}
	for _, device := range registry.Load().([]PassDevice) {
		result, err := env.auth.Login(ctx(device.ID, ns), request(device))
		if err != nil || result.GetDeviceId() != device.ID || result.GetTokens() != nil {
			t.Fatalf("login %+v: %v", result, err)
		}
	}
	if _, err := env.keys.ListDevices(ctx(first, "personal-"+otherUser), &bufferv1.ListDevicesRequest{}); status.Code(err) != codes.PermissionDenied {
		t.Fatalf("other account namespace: %v", err)
	}
	registry.Store([]PassDevice{one})
	result, err := env.keys.ListDevices(ctx(first, ns), &bufferv1.ListDevicesRequest{})
	if err != nil || !result.GetRotationRequired() || len(result.GetDevices()) != 1 {
		t.Fatalf("device removal did not require rotation: %+v, %v", result, err)
	}
	if _, err := env.keys.ListDevices(ctx(second, ns), &bufferv1.ListDevicesRequest{}); status.Code(err) != codes.PermissionDenied {
		t.Fatalf("removed device still accepted: %v", err)
	}
	registry.Store([]PassDevice{one, two})
	resultOnRejoin, err := env.auth.Login(ctx(second, ns), request(two))
	if err != nil || !resultOnRejoin.GetRotationRequired() || len(resultOnRejoin.GetDevices()) != 2 {
		t.Fatalf("directory device could not rejoin after restoration: %+v, %v", resultOnRejoin, err)
	}
	if _, err := env.keys.RevokeDevice(ctx(first, ns), &bufferv1.RevokeDeviceRequest{DeviceId: second}); err != nil {
		t.Fatal(err)
	}
	if _, err := env.auth.Login(ctx(second, ns), request(two)); status.Code(err) != codes.PermissionDenied {
		t.Fatalf("explicitly revoked device could login: %v", err)
	}
}
