package postgres

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"net/url"
	"os"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"

	"buffer/server/internal/store"
	"buffer/server/internal/store/storetest"
)

func isolatedDatabase(t *testing.T) string {
	t.Helper()
	base := os.Getenv("BUFFER_TEST_DATABASE_URL")
	if base == "" {
		t.Skip("BUFFER_TEST_DATABASE_URL is required for PostgreSQL integration tests")
	}
	var random [12]byte
	if _, err := rand.Read(random[:]); err != nil {
		t.Fatal(err)
	}
	name := "buffer_test_" + hex.EncodeToString(random[:])
	quoted := pgx.Identifier{name}.Sanitize()
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	admin, err := pgx.Connect(ctx, base)
	if err != nil {
		t.Fatal("could not connect to test PostgreSQL")
	}
	t.Cleanup(func() {
		ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
		defer cancel()
		defer admin.Close(ctx)
		if _, err := admin.Exec(ctx, "DROP SCHEMA "+quoted+" CASCADE"); err != nil {
			t.Errorf("clean up test schema: %v", err)
		}
	})
	if _, err := admin.Exec(ctx, "CREATE SCHEMA "+quoted); err != nil {
		t.Fatalf("create test schema: %v", err)
	}
	dsn, err := url.Parse(base)
	if err != nil || (dsn.Scheme != "postgres" && dsn.Scheme != "postgresql") {
		t.Fatal("test PostgreSQL configuration must be a URL")
	}
	options := dsn.Query()
	options.Set("search_path", name)
	dsn.RawQuery = options.Encode()
	return dsn.String()
}

func openTestStore(t *testing.T, dsn string) *Store {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	database, err := Open(ctx, dsn)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = database.Close() })
	return database
}

func TestContract(t *testing.T) {
	storetest.Run(t, func(t *testing.T) store.Store {
		return openTestStore(t, isolatedDatabase(t))
	})
}

func TestPersistence(t *testing.T) {
	dsn := isolatedDatabase(t)
	database := openTestStore(t, dsn)
	at := time.Date(2026, 1, 2, 3, 4, 5, 6, time.UTC)
	clip := store.Clip{ClipMeta: store.ClipMeta{Namespace: "personal", ID: "clip", ReceivedAt: at}, Chunks: [][]byte{{1, 2}}}
	if _, err := database.PutClip(clip, 5); err != nil {
		t.Fatal(err)
	}
	if err := database.Close(); err != nil {
		t.Fatal(err)
	}
	reopened := openTestStore(t, dsn)
	got, err := reopened.GetClip(clip.Namespace, clip.ID)
	if err != nil || !got.ReceivedAt.Equal(at) || len(got.Chunks) != 1 || len(got.Chunks[0]) != 2 || got.Chunks[0][1] != 2 {
		t.Fatalf("clip %+v %v", got, err)
	}
}

func TestNotificationOutbox(t *testing.T) {
	database := openTestStore(t, isolatedDatabase(t))
	const ns = "personal"
	for _, device := range []store.Device{
		{Namespace: ns, ID: "sender", UserID: "u"},
		{Namespace: ns, ID: "files", UserID: "u"},
		{Namespace: ns, ID: "all", UserID: "u"},
		{Namespace: ns, ID: "removed", UserID: "u", Revoked: true},
		{Namespace: "other", ID: "other", UserID: "v"},
	} {
		if err := database.PutDevice(device); err != nil {
			t.Fatal(err)
		}
		if err := database.RegisterPush(store.PushRegistration{DeviceID: device.ID, UserID: device.UserID, Token: device.ID,
			Files: true, Clips: device.ID != "files"}); err != nil {
			t.Fatal(err)
		}
	}
	at := time.Now()
	if err := database.PutFile(store.FileMeta{Namespace: ns, ID: "file", SenderID: "sender", ReceivedAt: at}); err != nil {
		t.Fatal(err)
	}
	clip := store.Clip{ClipMeta: store.ClipMeta{Namespace: ns, ID: "clip", SenderID: "sender", ReceivedAt: at}}
	if _, err := database.PutClip(clip, 3); err != nil {
		t.Fatal(err)
	}
	clip.ID, clip.SensitiveTTLSeconds = "sensitive", 30
	if _, err := database.PutClip(clip, 3); err != nil {
		t.Fatal(err)
	}
	got, err := database.ClaimPushes()
	if err != nil || len(got) != 3 {
		t.Fatalf("claims %+v: %v", got, err)
	}
	for _, item := range got {
		if item.DeviceID != "all" && (item.DeviceID != "files" || item.Kind != "file") || item.ItemID == "sensitive" {
			t.Fatalf("unexpected claim %+v", item)
		}
		if err := database.FinishPush(item, 0, false); err != nil {
			t.Fatal(err)
		}
	}
	if again, err := database.ClaimPushes(); len(again) != 0 || err != nil {
		t.Fatalf("duplicate claims %+v: %v", again, err)
	}
	if err := database.RegisterPush(store.PushRegistration{DeviceID: "all", UserID: "u"}); err != nil {
		t.Fatal(err)
	}
	if err := database.PutFile(store.FileMeta{Namespace: ns, ID: "second", SenderID: "sender", ReceivedAt: at}); err != nil {
		t.Fatal(err)
	}
	if got, err := database.ClaimPushes(); len(got) != 1 || got[0].DeviceID != "files" || err != nil {
		t.Fatalf("claims after logout %+v: %v", got, err)
	}
}
