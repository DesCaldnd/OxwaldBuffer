package memory

import (
	"testing"

	"buffer/server/internal/store"
	"buffer/server/internal/store/storetest"
)

func TestContract(t *testing.T) {
	storetest.Run(t, func(t *testing.T) store.Store { return New() })
}
