// Package fcm delivers content-free receipt notifications from the PostgreSQL outbox.
package fcm

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"os"
	"regexp"
	"strconv"
	"time"

	"golang.org/x/oauth2"
	"golang.org/x/oauth2/google"

	"buffer/server/internal/store"
)

var projectID = regexp.MustCompile(`^[a-z][a-z0-9-]{4,28}[a-z0-9]$`)

type Client struct {
	http  *http.Client
	path  string
	store store.PushStore
	log   *slog.Logger
}

func New(credentialsPath string, database store.PushStore, log *slog.Logger) (*Client, error) {
	data, err := os.ReadFile(credentialsPath)
	if err != nil {
		return nil, errors.New("unable to read Firebase credentials file")
	}
	var config struct {
		Type      string `json:"type"`
		ProjectID string `json:"project_id"`
		TokenURI  string `json:"token_uri"`
	}
	if json.Unmarshal(data, &config) != nil || config.Type != "service_account" || !projectID.MatchString(config.ProjectID) || config.TokenURI != "https://oauth2.googleapis.com/token" {
		return nil, errors.New("invalid Firebase service account configuration")
	}
	credentials, err := google.JWTConfigFromJSON(data, "https://www.googleapis.com/auth/firebase.messaging")
	if err != nil {
		return nil, errors.New("invalid Firebase service account credentials")
	}
	transport := &http.Client{Timeout: 10 * time.Second}
	ctx := context.WithValue(context.Background(), oauth2.HTTPClient, transport)
	client := credentials.Client(ctx)
	client.Timeout = 15 * time.Second
	return &Client{http: client, path: "https://fcm.googleapis.com/v1/projects/" + config.ProjectID + "/messages:send", store: database, log: log}, nil
}

func (c *Client) Run(ctx context.Context) {
	poll := time.NewTicker(2 * time.Second)
	defer poll.Stop()
	cleanup := time.NewTicker(time.Hour)
	defer cleanup.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-poll.C:
			c.dispatch(ctx)
		case <-cleanup.C:
			if database, ok := c.store.(interface{ SweepPushes() error }); ok {
				if err := database.SweepPushes(); err != nil {
					c.log.Warn("could not sweep Buffer notification queue")
				}
			}
		}
	}
}

func (c *Client) dispatch(ctx context.Context) {
	items, err := c.store.ClaimPushes()
	if err != nil {
		c.log.Warn("could not read Buffer notification queue")
		return
	}
	for _, item := range items {
		if ctx.Err() != nil {
			return
		}
		retry, invalid := c.send(ctx, item)
		if retry > 0 {
			wait := time.Minute * time.Duration(1<<min(item.Attempt, 6))
			retry = max(retry, wait)
		}
		if err := c.store.FinishPush(item, retry, invalid); err != nil {
			c.log.Warn("could not record Buffer notification delivery")
		}
	}
}

func (c *Client) send(ctx context.Context, item store.PendingPush) (retry time.Duration, invalidToken bool) {
	hash := sha256.Sum256([]byte(item.Namespace + "\x00" + item.Kind + "\x00" + item.ItemID))
	id := hex.EncodeToString(hash[:16])
	space := sha256.Sum256([]byte("oxwaldbuffer:push-space:v1\x00" + item.Namespace))
	title := "Получен файл"
	if item.Kind == "clip" {
		title = "Получен клип"
	}
	body, err := json.Marshal(map[string]any{"message": map[string]any{
		"token":        item.Token,
		"notification": map[string]string{"title": "OxwaldBuffer", "body": title},
		"data": map[string]string{
			"kind": item.Kind, "notification_id": id, "space": hex.EncodeToString(space[:]),
		},
		"android": map[string]any{"priority": "high", "ttl": "3600s",
			"notification": map[string]string{"tag": id, "channel_id": "oxwaldbuffer_" + item.Kind + "s"}},
	}})
	if err != nil {
		return time.Minute, false
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, c.path, bytes.NewReader(body))
	if err != nil {
		return time.Minute, false
	}
	req.Header.Set("Content-Type", "application/json")
	response, err := c.http.Do(req)
	if err != nil {
		return time.Minute, false
	}
	defer func() { _ = response.Body.Close() }()
	if response.StatusCode == http.StatusOK {
		_, _ = io.Copy(io.Discard, io.LimitReader(response.Body, 4096))
		return 0, false
	}
	var result struct {
		Error struct {
			Details []struct {
				ErrorCode string `json:"errorCode"`
			} `json:"details"`
		} `json:"error"`
	}
	if json.NewDecoder(io.LimitReader(response.Body, 16384)).Decode(&result) == nil {
		for _, detail := range result.Error.Details {
			if detail.ErrorCode == "UNREGISTERED" {
				return 0, true
			}
		}
	}
	c.log.Warn("Firebase did not accept Buffer notification", "http_status", response.StatusCode)
	if response.StatusCode == http.StatusBadRequest {
		return 0, false
	}
	if seconds, err := strconv.Atoi(response.Header.Get("Retry-After")); err == nil && seconds > 0 && seconds <= 86400 {
		return time.Duration(seconds) * time.Second, false
	}
	if next, err := http.ParseTime(response.Header.Get("Retry-After")); err == nil && next.After(time.Now()) {
		return min(time.Until(next), 24*time.Hour), false
	}
	return time.Minute, false
}
