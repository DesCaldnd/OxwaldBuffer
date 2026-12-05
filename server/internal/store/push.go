package store

import "time"

// PushRegistration stores the delivery preferences for one Pass device.
type PushRegistration struct {
	DeviceID, UserID, Token string
	Files, Clips            bool
}

// PendingPush contains only routing data for a committed notification.
type PendingPush struct {
	Namespace, ItemID, Kind, DeviceID, Token string
	Attempt                                  int
}

type PushStore interface {
	RegisterPush(PushRegistration) error
	ClaimPushes() ([]PendingPush, error)
	FinishPush(PendingPush, time.Duration, bool) error
}
