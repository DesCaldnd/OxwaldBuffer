package service

import (
	"context"

	bufferv1 "buffer/server/gen/buffer/v1"
)

func (s *Server) recordMetric(ctx context.Context, p Principal, name string, value float64, label string) {
	if pulse, ok := s.opts.Pass.(interface {
		RecordMetric(string, Principal, string, float64, string)
	}); ok {
		pulse.RecordMetric(bearer(ctx), p, name, value, label)
	}
}

func (s *Server) recordDirection(ctx context.Context, p Principal, senderID string) {
	if s.opts.Pass == nil || senderID == p.DeviceID {
		return
	}
	classify := func(platform bufferv1.Platform) string {
		switch platform {
		case bufferv1.Platform_PLATFORM_ANDROID, bufferv1.Platform_PLATFORM_IOS:
			return "mobile"
		case bufferv1.Platform_PLATFORM_LINUX, bufferv1.Platform_PLATFORM_MACOS, bufferv1.Platform_PLATFORM_WINDOWS:
			return "desktop"
		default:
			return ""
		}
	}
	from := classify(s.lookupSender(p.Namespace, senderID).platform)
	to := classify(s.lookupSender(p.Namespace, p.DeviceID).platform)
	if from != "" && to != "" {
		s.recordMetric(ctx, p, "buffer.direction", 0, from+"_to_"+to)
	}
}
