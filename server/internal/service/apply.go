package service

import (
	"context"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/apierr"
	"buffer/server/internal/config"
	"buffer/server/internal/hub"
)

// SyncConfig reconciles stored namespace state with the current config at
// startup: a namespace whose password changed while the server was down gets
// rotation_required (tokens are already invalid through pwv).
func (s *Server) SyncConfig(ctx context.Context) error {
	for _, ns := range s.Config().Namespaces {
		if _, err := s.syncNamespace(ns.Name, ns.Pwv); err != nil {
			return err
		}
		// Namespaces from before contract v1.2 get their min_live_epoch.
		unlock := s.lock(ns.Name)
		s.updateMinLiveEpoch(ctx, ns.Name)
		unlock()
	}
	return nil
}

// syncNamespace records pwv and reports whether it changed.
func (s *Server) syncNamespace(name, pwv string) (bool, error) {
	defer s.lock(name)()
	st, err := s.opts.Store.GetNamespace(name)
	if err != nil {
		return false, err
	}
	if st.Pwv == pwv {
		return false, nil
	}
	changed := st.Pwv != ""
	if changed && st.CurrentEpoch > 0 {
		st.RotationRequired = true
	}
	st.Pwv = pwv
	return changed, s.opts.Store.PutNamespace(st)
}

// ApplyConfig switches to a new validated config (hot reload): removed
// namespaces and namespaces with a new password get SessionInvalidated and
// their streams are closed; limits apply at once.
func (s *Server) ApplyConfig(ctx context.Context, c *config.Config) {
	old := s.cfg.Swap(c)
	s.applyBlobLimits(c)
	s.login.SetRate(c.Limits.LoginAttemptsPerMinute)
	for _, ns := range old.Namespaces {
		if c.Namespace(ns.Name) == nil {
			s.opts.Log.InfoContext(ctx, "namespace removed from config", "namespace", ns.Name)
			s.endAllSessions(ns.Name, bufferv1.SessionInvalidatedReason_SESSION_INVALIDATED_REASON_NAMESPACE_REMOVED,
				bufferv1.ErrorReason_ERROR_REASON_NAMESPACE_REMOVED)
		}
	}
	for _, ns := range c.Namespaces {
		changed, err := s.syncNamespace(ns.Name, ns.Pwv)
		if err != nil {
			s.opts.Log.ErrorContext(ctx, "applying config", "namespace", ns.Name, "error", err.Error())
			continue
		}
		if changed {
			s.opts.Log.InfoContext(ctx, "namespace password changed, sessions revoked", "namespace", ns.Name)
			s.endAllSessions(ns.Name, bufferv1.SessionInvalidatedReason_SESSION_INVALIDATED_REASON_PASSWORD_CHANGED,
				bufferv1.ErrorReason_ERROR_REASON_PASSWORD_CHANGED)
		}
		s.mu.Lock()
		delete(s.removedAt, ns.Name)
		s.mu.Unlock()
	}
	s.publishSettingsChanges(ctx, old, c)
}

// endAllSessions tells every device of ns why its session ended and closes
// all streams of ns.
func (s *Server) endAllSessions(ns string, reason bufferv1.SessionInvalidatedReason, closeReason bufferv1.ErrorReason) {
	devices, err := s.opts.Store.ListDevices(ns)
	if err != nil {
		s.opts.Log.Error("listing devices", "namespace", ns, "error", err.Error())
	}
	for _, d := range devices {
		if d.Revoked {
			continue
		}
		ev := event(s.now())
		ev.Payload = &bufferv1.Event_SessionInvalidated{SessionInvalidated: &bufferv1.SessionInvalidated{Reason: reason}}
		s.publish(ns, ev, hub.Target{Device: d.ID})
	}
	s.opts.Hub.CloseNamespace(ns, apierr.Unauthenticated(closeReason))
}
