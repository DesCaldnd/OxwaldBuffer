// Package passclient connects OxwaldBuffer to the OxwaldPass identity services.
package passclient

import (
	"context"
	"crypto/ed25519"
	"crypto/tls"
	"errors"
	"slices"
	"strings"
	"time"

	oxa "github.com/DesCaldnd/OxwaldApi/go/auth"
	idv1 "github.com/DesCaldnd/OxwaldApi/go/gen/oxwald/id/v1"
	"github.com/golang-jwt/jwt/v5"
	"google.golang.org/grpc"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/credentials"
	"google.golang.org/grpc/metadata"
	"google.golang.org/grpc/status"
	"google.golang.org/protobuf/proto"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/apierr"
	"buffer/server/internal/service"
)

const appID = "oxwald.buffer"

type Client struct {
	keys     *oxa.JWKSProvider
	verifier *oxa.Verifier
	conn     *grpc.ClientConn
	groups   idv1.GroupsServiceClient
	devices  idv1.DevicesServiceClient
	auth     idv1.AuthServiceClient
	metrics  chan pendingMetrics
}

func New(issuer, authority string) (*Client, error) {
	issuer = strings.TrimRight(issuer, "/")
	keys := oxa.NewJWKSProvider(issuer + "/.well-known/jwks.json")
	conn, err := grpc.NewClient(authority, grpc.WithTransportCredentials(credentials.NewTLS(&tls.Config{MinVersion: tls.VersionTLS12})))
	if err != nil {
		return nil, err
	}
	return &Client{keys: keys, verifier: oxa.NewVerifier(keys, oxa.WithIssuer(issuer), oxa.WithAudience(appID)), conn: conn,
		groups: idv1.NewGroupsServiceClient(conn), devices: idv1.NewDevicesServiceClient(conn), auth: idv1.NewAuthServiceClient(conn),
		metrics: make(chan pendingMetrics, 512)}, nil
}

func (c *Client) Close() error {
	c.keys.Close()
	return c.conn.Close()
}

func (c *Client) Authorize(ctx context.Context, raw, namespace string) (service.PassAccess, error) {
	var result service.PassAccess
	if raw == "" {
		return result, apierr.Unauthenticated(bufferv1.ErrorReason_ERROR_REASON_TOKEN_MISSING)
	}
	ctx, cancel := context.WithTimeout(ctx, 8*time.Second)
	defer cancel()
	principal, err := c.verifier.Verify(ctx, raw)
	if err != nil {
		if errors.Is(err, oxa.ErrTokenExpired) {
			return result, apierr.Unauthenticated(bufferv1.ErrorReason_ERROR_REASON_TOKEN_EXPIRED)
		}
		return result, apierr.Unauthenticated(bufferv1.ErrorReason_ERROR_REASON_TOKEN_INVALID)
	}
	if principal.AppID != appID || !principal.IsEcosystem() || principal.UserID == "" || principal.DeviceID == "" || principal.SessionID == "" {
		return result, status.Error(codes.PermissionDenied, "a device-bound OxwaldBuffer session is required")
	}
	// The verifier above authenticates the same JWT before its expiry is used.
	claims := struct {
		jwt.RegisteredClaims
		DeviceID  string `json:"did"`
		SessionID string `json:"sid"`
		AppID     string `json:"azp"`
	}{}
	if _, _, err := jwt.NewParser().ParseUnverified(raw, &claims); err != nil || claims.ExpiresAt == nil || !time.Now().Before(claims.ExpiresAt.Time) {
		return result, apierr.Unauthenticated(bufferv1.ErrorReason_ERROR_REASON_TOKEN_EXPIRED)
	}
	if len(claims.Audience) != 1 || claims.Audience[0] != appID || claims.AppID != appID ||
		claims.DeviceID != principal.DeviceID || claims.SessionID != principal.SessionID {
		return result, apierr.Unauthenticated(bufferv1.ErrorReason_ERROR_REASON_TOKEN_INVALID)
	}
	ctx = authContext(ctx, raw)
	groupType, groupID, manager, err := c.scope(ctx, principal.UserID, namespace)
	if err != nil {
		return result, err
	}
	response, err := c.devices.ListGroupDeviceKeys(ctx, &idv1.ListGroupDeviceKeysRequest{GroupType: groupType, GroupId: groupID})
	if err != nil {
		return result, serviceError(err)
	}
	bundle := response.GetBundle()
	if err := c.verifyDirectory(ctx, bundle, groupType, groupID); err != nil {
		return result, status.Error(codes.Unavailable, "OxwaldPass device directory could not be verified")
	}
	result = service.PassAccess{UserID: principal.UserID, DeviceID: principal.DeviceID, SessionID: principal.SessionID,
		ExpiresAt: claims.ExpiresAt.Time, DirectoryAt: bundle.GetIssuedAt().AsTime(), ManageOtherDevices: manager}
	for _, device := range bundle.GetDevices() {
		result.Devices = append(result.Devices, service.PassDevice{ID: device.GetDeviceId(), UserID: device.GetUserId(),
			ExchangeKey: device.GetX25519Pub(), SigningKey: device.GetEd25519Pub()})
	}
	return result, nil
}

func authContext(ctx context.Context, raw string) context.Context {
	return metadata.NewOutgoingContext(ctx, metadata.Pairs("authorization", "Bearer "+raw))
}

func (c *Client) scope(ctx context.Context, userID, namespace string) (idv1.GroupType, string, bool, error) {
	kind, id, _ := strings.Cut(namespace, "-")
	if kind == "personal" && id == userID {
		return idv1.GroupType_GROUP_TYPE_UNSPECIFIED, "", true, nil
	}
	if kind != "family" && kind != "team" {
		return 0, "", false, status.Error(codes.PermissionDenied, "space is not available to this account")
	}
	response, err := c.groups.GetMyGroups(ctx, &idv1.GetMyGroupsRequest{})
	if err != nil {
		return 0, "", false, serviceError(err)
	}
	if kind == "family" && response.GetFamily().GetId() == id {
		return idv1.GroupType_GROUP_TYPE_FAMILY, id, isManager(userID, response.GetFamily().GetMembers()), nil
	}
	if kind == "team" {
		for _, team := range response.GetTeams() {
			if team.GetId() != id {
				continue
			}
			for _, permission := range team.GetAppPermissions() {
				if permission.GetAppId() == appID && slices.Contains(permission.GetScopes(), "buffer:use") {
					return idv1.GroupType_GROUP_TYPE_TEAM, id, isManager(userID, team.GetMembers()), nil
				}
			}
		}
	}
	return 0, "", false, status.Error(codes.PermissionDenied, "space is not available to this account")
}

func isManager(userID string, members []*idv1.GroupMember) bool {
	for _, member := range members {
		if member.GetUserId() == userID {
			return member.GetRole() == idv1.GroupRole_GROUP_ROLE_OWNER || member.GetRole() == idv1.GroupRole_GROUP_ROLE_ADMIN
		}
	}
	return false
}

func (c *Client) verifyDirectory(ctx context.Context, bundle *idv1.GroupDeviceKeysBundle, groupType idv1.GroupType, groupID string) error {
	now := time.Now()
	if bundle.GetGroupType() != groupType || bundle.GetGroupId() != groupID || bundle.GetIssuedAt() == nil || bundle.GetExpiresAt() == nil ||
		!now.Before(bundle.GetExpiresAt().AsTime()) || bundle.GetIssuedAt().AsTime().After(now.Add(30*time.Second)) {
		return errors.New("unexpected OxwaldPass device directory")
	}
	pub, err := c.keys.GetKey(ctx, bundle.GetSigningKeyId())
	if err != nil {
		return err
	}
	key, ok := pub.(ed25519.PublicKey)
	if !ok || !ed25519.Verify(key, bundle.GetPayload(), bundle.GetServerSignatureEd25519()) {
		return errors.New("invalid OxwaldPass device directory signature")
	}
	var signed idv1.GroupDeviceKeysBundle
	if err := proto.Unmarshal(bundle.GetPayload(), &signed); err != nil {
		return err
	}
	outer := proto.CloneOf(bundle)
	outer.Payload, outer.ServerSignatureEd25519, outer.SigningKeyId = nil, nil, ""
	if !proto.Equal(outer, &signed) {
		return errors.New("OxwaldPass device directory does not match signed contents")
	}
	return nil
}

func (c *Client) WatchRevocations(ctx context.Context, raw string, principal service.Principal) <-chan struct{} {
	invalid := make(chan struct{})
	_, groupID, _ := strings.Cut(principal.Namespace, "-")
	cache := oxa.NewRevocationCache(oxa.WithOnRevocation(func(event *idv1.RevocationEvent) {
		if event.GetUserId() != principal.UserID {
			return
		}
		match := false
		switch event.GetKind() {
		case idv1.RevocationKind_REVOCATION_KIND_DEVICE:
			match = event.GetDeviceId() == principal.DeviceID
		case idv1.RevocationKind_REVOCATION_KIND_SESSION:
			match = event.GetSessionId() == principal.FamilyID
		case idv1.RevocationKind_REVOCATION_KIND_USER:
			match = true
		case idv1.RevocationKind_REVOCATION_KIND_GROUP_MEMBERSHIP:
			match = event.GetGroupId() == groupID
		}
		if match {
			select {
			case <-invalid:
			default:
				close(invalid)
			}
		}
	}))
	go func() {
		_ = cache.WatchRevocations(authContext(ctx, raw), c.auth, oxa.WithWatchAppID(appID))
	}()
	return invalid
}

func serviceError(err error) error {
	switch status.Code(err) {
	case codes.Unauthenticated:
		return apierr.Unauthenticated(bufferv1.ErrorReason_ERROR_REASON_TOKEN_INVALID)
	case codes.PermissionDenied, codes.NotFound:
		return status.Error(codes.PermissionDenied, "space is not available to this account")
	default:
		return status.Error(codes.Unavailable, "OxwaldPass is temporarily unavailable")
	}
}
