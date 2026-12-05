package service

import (
	"context"
	"errors"
	"time"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/apierr"
	"buffer/server/internal/hub"
)

// EventService implements bufferv1.EventServiceServer.
type EventService struct {
	bufferv1.UnimplementedEventServiceServer
	s *Server
}

// errSlowSubscriber: the client should reconnect with backoff and resume.
// See the proposal in proto/CHANGES.md for a dedicated reason.
func errSlowSubscriber() error {
	return apierr.ShuttingDown()
}

// Subscribe implements EventService.
func (e *EventService) Subscribe(req *bufferv1.SubscribeRequest, stream bufferv1.EventService_SubscribeServer) error {
	s := e.s
	ctx := stream.Context()
	p, err := mustPrincipal(ctx)
	if err != nil {
		return err
	}
	r := s.opts.Hub.Subscribe(p.Namespace, p.DeviceID, p.FamilyID, req.ResumeGeneration, req.ResumeAfterSeq)
	defer s.unsubscribe(r.Sub)
	// A revocation between authentication and registration would not
	// reach this stream: check again now that it is registered.
	if err := s.recheck(ctx, p); err != nil {
		return err
	}
	if r.BecameOnline {
		s.publishPresence(p.Namespace, p.DeviceID, true, s.now())
	}
	st, err := s.opts.Store.GetNamespace(p.Namespace)
	if err != nil {
		return s.internal(ctx, "subscribe state", err)
	}
	welcome := event(s.now())
	cfg := s.Config()
	welcome.Payload = &bufferv1.Event_Welcome{Welcome: &bufferv1.Welcome{
		Generation: s.opts.Hub.Generation(), Resumed: r.Resumed, LatestSeq: r.LatestSeq,
		CurrentEpoch: st.CurrentEpoch, RotationRequired: st.RotationRequired,
		HeartbeatIntervalSeconds: uint32(s.opts.HeartbeatInterval / time.Second),
		MinLiveEpoch:             minLiveEpoch(st), Options: nsOptions(cfg, p.Namespace), Limits: s.limits(cfg, p.Namespace),
	}}
	if err := stream.Send(welcome); err != nil {
		return err
	}
	for _, ev := range r.Replay {
		if err := stream.Send(ev); err != nil {
			return err
		}
	}
	if d, err := s.opts.Store.GetDevice(p.Namespace, p.DeviceID); err == nil {
		s.requestKeyIfMissing(d, st.CurrentEpoch, s.pwv(p.Namespace))
	}
	heartbeat := time.NewTicker(s.opts.HeartbeatInterval)
	defer heartbeat.Stop()
	expiry := time.NewTimer(p.ExpiresAt.Sub(s.now()))
	defer expiry.Stop()
	sub := r.Sub
	var revoked <-chan struct{}
	if watcher, ok := s.opts.Pass.(interface {
		WatchRevocations(context.Context, string, Principal) <-chan struct{}
	}); ok {
		watchContext, cancel := context.WithCancel(ctx)
		defer cancel()
		revoked = watcher.WatchRevocations(watchContext, bearer(ctx), p)
	}
	for {
		select {
		case ev := <-sub.Events():
			if err := stream.Send(ev); err != nil {
				return err
			}
		case <-heartbeat.C:
			if s.opts.Pass != nil {
				if _, err := s.authenticatePass(ctx, p.Namespace, true); err != nil {
					return err
				}
			}
			hb := event(s.now())
			hb.Payload = &bufferv1.Event_Heartbeat{Heartbeat: &bufferv1.Heartbeat{ServerTime: ts(s.now())}}
			if err := stream.Send(hb); err != nil {
				return err
			}
		case <-expiry.C:
			return apierr.Unauthenticated(bufferv1.ErrorReason_ERROR_REASON_TOKEN_EXPIRED)
		case <-revoked:
			return apierr.Unauthenticated(bufferv1.ErrorReason_ERROR_REASON_SESSION_REVOKED)
		case <-sub.Done():
		drain:
			for {
				select {
				case ev := <-sub.Events():
					if err := stream.Send(ev); err != nil {
						return err
					}
				default:
					break drain
				}
			}
			if errors.Is(sub.Err(), hub.ErrSlowSubscriber) {
				return errSlowSubscriber()
			}
			return sub.Err()
		case <-ctx.Done():
			return ctx.Err()
		}
	}
}

func (s *Server) unsubscribe(sub *hub.Sub) {
	if !s.opts.Hub.Unsubscribe(sub) {
		return
	}
	now := s.now()
	s.setLastSeen(sub.NS, sub.DeviceID, now)
	s.publishPresence(sub.NS, sub.DeviceID, false, now)
}

func (s *Server) publishPresence(ns, deviceID string, online bool, at time.Time) {
	ev := event(at)
	ev.Payload = &bufferv1.Event_PresenceChanged{PresenceChanged: &bufferv1.PresenceChanged{DeviceId: deviceID, Online: online, LastSeenAt: ts(at)}}
	s.publish(ns, ev, hub.Target{})
}
