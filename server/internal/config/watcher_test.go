package config

import (
	"bytes"
	"context"
	"log/slog"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"
)

type syncBuf struct {
	mu sync.Mutex
	b  bytes.Buffer
}

func (s *syncBuf) Write(p []byte) (int, error) { s.mu.Lock(); defer s.mu.Unlock(); return s.b.Write(p) }
func (s *syncBuf) String() string              { s.mu.Lock(); defer s.mu.Unlock(); return s.b.String() }

func nsConfig(names ...string) string {
	var parts []string
	for _, n := range names {
		parts = append(parts, `{"name":"`+n+`","password_hash":"`+validHash+`"}`)
	}
	return `{"namespaces":[` + strings.Join(parts, ",") + `]}`
}

func runWatcher(t *testing.T, notify bool) {
	dir := t.TempDir()
	p := filepath.Join(dir, "config.json")
	os.WriteFile(p, []byte(nsConfig("a")), 0o600)
	initial, err := Load(p)
	if err != nil {
		t.Fatal(err)
	}
	got := make(chan *Config, 10)
	logs := &syncBuf{}
	w := &Watcher{
		Path:          p,
		Interval:      30 * time.Millisecond,
		Debounce:      10 * time.Millisecond,
		DisableNotify: !notify,
		Load:          Load,
		OnChange:      func(c *Config) { got <- c },
		Log:           slog.New(slog.NewTextHandler(logs, nil)),
	}
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan error)
	go func() { done <- w.Run(ctx, initial.Raw()) }()
	defer func() {
		cancel()
		if err := <-done; err != nil {
			t.Error(err)
		}
	}()
	wait := func(want string) {
		t.Helper()
		select {
		case c := <-got:
			var names []string
			for _, n := range c.Namespaces {
				names = append(names, n.Name)
			}
			if strings.Join(names, ",") != want {
				t.Fatalf("got namespaces %v want %s", names, want)
			}
		case <-time.After(5 * time.Second):
			t.Fatalf("timeout waiting for %s; logs: %s", want, logs.String())
		}
	}
	// Plain write.
	os.WriteFile(p, []byte(nsConfig("a", "b")), 0o600)
	wait("a,b")
	// Invalid config is rejected and logged, old one kept.
	os.WriteFile(p, []byte(`{"namespaces": [`), 0o600)
	deadline := time.Now().Add(5 * time.Second)
	for !strings.Contains(logs.String(), "level=ERROR") {
		if time.Now().After(deadline) {
			t.Fatalf("no error logged: %s", logs.String())
		}
		time.Sleep(10 * time.Millisecond)
	}
	select {
	case c := <-got:
		t.Fatalf("invalid config applied: %+v", c)
	case <-time.After(100 * time.Millisecond):
	}
	// Editor-style save: write temp + rename.
	tmp := filepath.Join(dir, "config.json.swp")
	os.WriteFile(tmp, []byte(nsConfig("c")), 0o600)
	os.Rename(tmp, p)
	wait("c")
	// Unchanged content is not re-applied.
	os.WriteFile(p, []byte(nsConfig("c")), 0o600)
	select {
	case c := <-got:
		t.Fatalf("unchanged config re-applied: %+v", c.Namespaces)
	case <-time.After(150 * time.Millisecond):
	}
}

func TestWatcherNotify(t *testing.T)  { runWatcher(t, true) }
func TestWatcherPolling(t *testing.T) { runWatcher(t, false) }

func TestWatcherDefaults(t *testing.T) {
	w := &Watcher{Path: filepath.Join(t.TempDir(), "config.json"), Load: Load, OnChange: func(*Config) {}}
	ctx, cancel := context.WithTimeout(context.Background(), 50*time.Millisecond)
	defer cancel()
	if err := w.Run(ctx, nil); err != nil {
		t.Fatal(err)
	}
	if w.Interval != 10*time.Second {
		t.Fatalf("default interval %v", w.Interval)
	}
}
