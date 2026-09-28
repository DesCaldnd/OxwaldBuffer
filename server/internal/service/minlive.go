package service

import (
	"context"
	"time"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/hub"
	"buffer/server/internal/store"
)

// minLiveEpoch is the min_live_epoch to report for a namespace state
// (contract v1.2 §13.6): 0 without epochs; otherwise the stored value, at
// least 1 (a lower bound until the first computation).
func minLiveEpoch(st store.NamespaceState) uint32 {
	if st.CurrentEpoch == 0 {
		return 0
	}
	return min(max(st.MinLiveEpoch, 1), st.CurrentEpoch)
}

// updateMinLiveEpoch recomputes min_live_epoch = the oldest epoch referenced
// by a stored clip (pinned or not) or file, current_epoch if there are none.
// If it increased it is persisted, envelopes of older epochs are deleted and
// MinLiveEpochChanged is broadcast. Sensitive clips past their expiry are
// not live (they are no longer served, see clipVisible) and do not count;
// other expired items that the janitor has not deleted yet still count (the
// value may lag, never overshoot). The caller holds the namespace lock.
func (s *Server) updateMinLiveEpoch(ctx context.Context, ns string) {
	st, err := s.opts.Store.GetNamespace(ns)
	if err != nil {
		s.opts.Log.ErrorContext(ctx, "min live epoch state", "namespace", ns, "error", err.Error())
		return
	}
	if st.CurrentEpoch == 0 {
		return
	}
	oldest := st.CurrentEpoch
	clips, err := s.opts.Store.ListClips(ns, 0)
	if err != nil {
		s.opts.Log.ErrorContext(ctx, "min live epoch clips", "namespace", ns, "error", err.Error())
		return
	}
	now := s.now()
	for _, c := range clips {
		if !clipVisible(c, now) {
			continue
		}
		if c.Epoch > 0 && c.Epoch < oldest {
			oldest = c.Epoch
		}
	}
	files, err := s.opts.Store.ListFiles(ns, store.FilePos{}, time.Time{}, 0)
	if err != nil {
		s.opts.Log.ErrorContext(ctx, "min live epoch files", "namespace", ns, "error", err.Error())
		return
	}
	for _, f := range files {
		if f.Epoch > 0 && f.Epoch < oldest {
			oldest = f.Epoch
		}
	}
	if oldest <= st.MinLiveEpoch {
		return
	}
	st.MinLiveEpoch = oldest
	if err := s.opts.Store.PutNamespace(st); err != nil {
		s.opts.Log.ErrorContext(ctx, "min live epoch put", "namespace", ns, "error", err.Error())
		return
	}
	s.gcEnvelopes(ctx, ns, oldest)
	ev := event(s.now())
	ev.Payload = &bufferv1.Event_MinLiveEpochChanged{MinLiveEpochChanged: &bufferv1.MinLiveEpochChanged{MinLiveEpoch: oldest}}
	s.publish(ns, ev, hub.Target{})
	s.opts.Log.InfoContext(ctx, "min live epoch raised", "namespace", ns, "min_live_epoch", oldest)
}

// gcEnvelopes deletes the envelopes of epochs below minLive.
func (s *Server) gcEnvelopes(ctx context.Context, ns string, minLive uint32) {
	if minLive <= 1 {
		return
	}
	n, err := s.opts.Store.DeleteEnvelopesBelow(ns, minLive)
	if err != nil {
		s.opts.Log.ErrorContext(ctx, "deleting old envelopes", "namespace", ns, "error", err.Error())
	} else if n > 0 {
		s.opts.Log.DebugContext(ctx, "old envelopes deleted", "namespace", ns, "count", n, "below_epoch", minLive)
	}
}

// itemsDeleted re-evaluates min_live_epoch after clips or files were
// deleted; the caller holds the namespace lock.
func (s *Server) itemsDeleted(ctx context.Context, ns string, n int) {
	if n > 0 {
		s.updateMinLiveEpoch(ctx, ns)
	}
}

// fileDeleted re-evaluates min_live_epoch after a file was deleted outside
// the janitor (DeleteFile); it takes the namespace lock.
func (s *Server) fileDeleted(ctx context.Context, ns string) {
	defer s.lock(ns)()
	s.updateMinLiveEpoch(ctx, ns)
}
