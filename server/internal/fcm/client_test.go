package fcm

import (
	"context"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"strings"
	"testing"
	"time"

	"buffer/server/internal/store"
)

type transportFunc func(*http.Request) (*http.Response, error)

func (transport transportFunc) RoundTrip(request *http.Request) (*http.Response, error) {
	return transport(request)
}

func TestReceiptPayloadDoesNotExposeContentOrSpace(t *testing.T) {
	var ids []string
	var spaces []string
	receiver := transportFunc(func(req *http.Request) (*http.Response, error) {
		var msg struct {
			Message struct {
				Data map[string]string `json:"data"`
			} `json:"message"`
		}
		data, err := io.ReadAll(req.Body)
		if err != nil || json.Unmarshal(data, &msg) != nil {
			t.Fatalf("invalid FCM request: %v", err)
		}
		if strings.Contains(string(data), "personal") || strings.Contains(string(data), "example.txt") || len(msg.Message.Data) != 3 || msg.Message.Data["kind"] != "file" {
			t.Fatal("notification contains unexpected references")
		}
		ids = append(ids, msg.Message.Data["notification_id"])
		spaces = append(spaces, msg.Message.Data["space"])
		return &http.Response{StatusCode: http.StatusOK, Body: io.NopCloser(strings.NewReader("{}"))}, nil
	})
	sender := &Client{http: &http.Client{Transport: receiver}, path: "https://example.test/", log: slog.New(slog.DiscardHandler)}
	item := store.PendingPush{Namespace: "personal", ItemID: "example.txt", Kind: "file", Token: "fixture-token"}
	for range 2 {
		if retry, invalid := sender.send(context.Background(), item); retry != 0 || invalid {
			t.Fatalf("successful notification requested retry %v or removal %t", retry, invalid)
		}
	}
	if ids[0] == "" || ids[0] != ids[1] {
		t.Fatal("retry did not reuse the notification ID")
	}
	const want = "589442533a1c1041a02bd2a65f3dd0c999f2632e177f7e233c44258cbd147350"
	if spaces[0] != want || spaces[1] != want {
		t.Fatal("notification does not carry the matching opaque space routing key")
	}
}

func TestFCMRetryAndUnregisteredToken(t *testing.T) {
	for _, test := range []struct {
		status       int
		body         string
		retry        time.Duration
		invalidToken bool
	}{
		{http.StatusTooManyRequests, `{}`, 120 * time.Second, false},
		{http.StatusNotFound, `{"error":{"details":[{"errorCode":"UNREGISTERED"}]}}`, 0, true},
	} {
		receiver := transportFunc(func(*http.Request) (*http.Response, error) {
			return &http.Response{StatusCode: test.status, Header: http.Header{"Retry-After": {"120"}}, Body: io.NopCloser(strings.NewReader(test.body))}, nil
		})
		sender := &Client{http: &http.Client{Transport: receiver}, path: "https://example.test/", log: slog.New(slog.DiscardHandler)}
		if retry, invalid := sender.send(context.Background(), store.PendingPush{}); retry != test.retry || invalid != test.invalidToken {
			t.Fatalf("HTTP %d: retry %v and removal %t", test.status, retry, invalid)
		}
	}
}
