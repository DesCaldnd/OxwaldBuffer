package store

import (
	"sort"
	"time"
)

// WithPin returns m with the given pin state (see Store.SetClipPinned).
func WithPin(m ClipMeta, pinned bool, at time.Time, by string) ClipMeta {
	m.Pinned = pinned
	if pinned {
		m.PinnedAt, m.PinnedBy = at, by
	} else {
		m.PinnedAt, m.PinnedBy = time.Time{}, ""
	}
	return m
}

// CheckNextEpoch returns nil if next == current+1, else an *EpochError.
func CheckNextEpoch(current, next uint32) error {
	switch {
	case next == current+1:
		return nil
	case next == current && current > 0:
		return &EpochError{Current: current, Err: ErrEpochExists}
	default:
		return &EpochError{Current: current, Err: ErrEpochNotNext}
	}
}

// SortDevices orders devices by RegisteredAt, then ID.
func SortDevices(ds []Device) {
	sort.Slice(ds, func(i, j int) bool {
		if !ds[i].RegisteredAt.Equal(ds[j].RegisteredAt) {
			return ds[i].RegisteredAt.Before(ds[j].RegisteredAt)
		}
		return ds[i].ID < ds[j].ID
	})
}

// SortEnvelopes orders envelopes by epoch desc, then CreatedAt desc, then sender.
func SortEnvelopes(es []Envelope) {
	sort.Slice(es, func(i, j int) bool {
		a, b := es[i], es[j]
		if a.Epoch != b.Epoch {
			return a.Epoch > b.Epoch
		}
		if !a.CreatedAt.Equal(b.CreatedAt) {
			return a.CreatedAt.After(b.CreatedAt)
		}
		return a.Sender < b.Sender
	})
}
