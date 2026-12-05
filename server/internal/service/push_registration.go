package service

import (
	"context"
	"strings"
	"unicode"

	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/store"
)

func (a *AuthService) SetPushRegistration(ctx context.Context, req *bufferv1.SetPushRegistrationRequest) (*bufferv1.SetPushRegistrationResponse, error) {
	s := a.s
	principal, err := mustPrincipal(ctx)
	if err != nil {
		return nil, err
	}
	if s.opts.Push == nil || principal.UserID == "" {
		return nil, status.Error(codes.Unimplemented, "push notifications are not configured")
	}
	token := req.GetFcmToken()
	if len(token) > 4096 || strings.ContainsFunc(token, func(r rune) bool { return unicode.IsSpace(r) || unicode.IsControl(r) }) {
		return nil, status.Error(codes.InvalidArgument, "invalid push token")
	}
	if err := s.opts.Push.RegisterPush(store.PushRegistration{DeviceID: principal.DeviceID, UserID: principal.UserID,
		Token: token, Files: req.GetFiles(), Clips: req.GetClips()}); err != nil {
		return nil, s.internal(ctx, "update push registration", err)
	}
	return &bufferv1.SetPushRegistrationResponse{}, nil
}
