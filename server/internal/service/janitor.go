package service

import (
	"context"
	"time"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/hub"
	"buffer/server/internal/store"
)

// Sweep deletes expired clips (ClipDeleted EXPIRED), expired files
// (FileDeleted TTL), expired refresh tokens, and the data (including file
// blobs) of namespaces removed from the config for longer than the clip TTL.
func (s *Server) Sweep(ctx context.Context) {
	c := s.Config()
	now := s.now()
	ttl := time.Duration(c.Limits.ClipTTLHours) * time.Hour
	names, err := s.opts.Store.ListNamespaces()
	if err != nil {
		s.opts.Log.ErrorContext(ctx, "sweep", "error", err.Error())
		return
	}
	for _, name := range names {
		s.sweepNamespace(ctx, name, c.Namespace(name) != nil, now, ttl)
	}
	if err := s.opts.Store.DeleteExpiredTokens(now); err != nil {
		s.opts.Log.ErrorContext(ctx, "deleting expired tokens", "error", err.Error())
	}
	s.login.Prune()
	s.params.Prune()
	s.keyReq.Prune()
}

func (s *Server) sweepNamespace(ctx context.Context, name string, configured bool, now time.Time, ttl time.Duration) {
	defer s.lock(name)()
	expired, err := s.opts.Store.ExpireClips(name, now.Add(-ttl))
	if err != nil {
		s.opts.Log.ErrorContext(ctx, "expiring clips", "namespace", name, "error", err.Error())
	}
	s.sweepFiles(ctx, name, configured, now)
	if configured {
		for _, id := range expired {
			s.publishClipDeleted(name, id, bufferv1.ClipDeletedReason_CLIP_DELETED_REASON_EXPIRED, "")
		}
		return
	}
	s.mu.Lock()
	since, seen := s.removedAt[name]
	if !seen {
		s.removedAt[name] = now
	}
	s.mu.Unlock()
	if !seen || now.Sub(since) < ttl {
		return
	}
	files, err := s.opts.Store.ListFiles(name, store.FilePos{}, time.Time{}, 0)
	if err != nil {
		s.opts.Log.ErrorContext(ctx, "listing files of removed namespace", "namespace", name, "error", err.Error())
		return
	}
	if err := s.opts.Store.DeleteNamespace(name); err != nil {
		s.opts.Log.ErrorContext(ctx, "deleting removed namespace", "namespace", name, "error", err.Error())
		return
	}
	s.purgeNamespaceFiles(ctx, name, files)
	s.opts.Log.InfoContext(ctx, "data of removed namespace deleted", "namespace", name)
	s.mu.Lock()
	delete(s.removedAt, name)
	s.mu.Unlock()
}

// RunJanitor calls Sweep at once and then every interval until ctx is done.
func (s *Server) RunJanitor(ctx context.Context, interval time.Duration) {
	s.Sweep(ctx)
	t := time.NewTicker(interval)
	defer t.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-t.C:
			s.Sweep(ctx)
		}
	}
}

func (s *Server) publishClipDeleted(ns, id string, reason bufferv1.ClipDeletedReason, by string) {
	ev := event(s.now())
	ev.Payload = &bufferv1.Event_ClipDeleted{ClipDeleted: &bufferv1.ClipDeleted{ClipId: id, Reason: reason, DeletedByDeviceId: by}}
	s.publish(ns, ev, hub.Target{})
}
