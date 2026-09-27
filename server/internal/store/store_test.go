package store

import (
	"errors"
	"testing"
)

func TestCheckNextEpoch(t *testing.T) {
	if CheckNextEpoch(0, 1) != nil || CheckNextEpoch(4, 5) != nil {
		t.Fatal("next rejected")
	}
	var ee *EpochError
	err := CheckNextEpoch(3, 3)
	if !errors.Is(err, ErrEpochExists) || !errors.As(err, &ee) || ee.Current != 3 || err.Error() == "" {
		t.Fatalf("exists: %v", err)
	}
	for _, c := range [][2]uint32{{0, 0}, {3, 5}, {3, 2}} {
		if !errors.Is(CheckNextEpoch(c[0], c[1]), ErrEpochNotNext) {
			t.Fatalf("%v", c)
		}
	}
}

func TestSorts(t *testing.T) {
	ds := []Device{{ID: "b"}, {ID: "a"}}
	SortDevices(ds)
	if ds[0].ID != "a" {
		t.Fatal("devices")
	}
	es := []Envelope{{Epoch: 1, Sender: "b"}, {Epoch: 1, Sender: "a"}, {Epoch: 2}}
	SortEnvelopes(es)
	if es[0].Epoch != 2 || es[1].Sender != "a" {
		t.Fatal("envelopes")
	}
}
