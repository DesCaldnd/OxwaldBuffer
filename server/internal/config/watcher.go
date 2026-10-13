package config

import (
	"bytes"
	"context"
	"log/slog"
	"os"
	"path/filepath"
	"time"

	"github.com/fsnotify/fsnotify"
)

// Watcher reloads the config file when it changes: fsnotify on the
// directory (editors save via rename, and a bind-mounted directory keeps
// working) plus polling as a fallback. A new config is applied only if it
// loads and validates; otherwise the error is logged once and the previous
// config stays in effect.
type Watcher struct {
	Path string
	// Interval of the polling fallback (default 10 s).
	Interval time.Duration
	// Debounce delay after a filesystem event (default 200 ms).
	Debounce time.Duration
	// DisableNotify turns off fsnotify (polling only).
	DisableNotify bool
	// Load loads and validates the file (e.g. LoadAndHash with a salter).
	Load func(path string) (*Config, error)
	// OnChange receives every successfully loaded new config.
	OnChange func(*Config)
	Log      *slog.Logger
}

// Run watches until ctx is done. current is the content of the config that
// is already applied.
func (w *Watcher) Run(ctx context.Context, current []byte) error {
	if w.Interval <= 0 {
		w.Interval = 10 * time.Second
	}
	if w.Debounce <= 0 {
		w.Debounce = 200 * time.Millisecond
	}
	if w.Log == nil {
		w.Log = slog.Default()
	}
	var events <-chan fsnotify.Event
	var errs <-chan error
	if !w.DisableNotify {
		fw, err := fsnotify.NewWatcher()
		if err == nil {
			err = fw.Add(filepath.Dir(w.Path))
		}
		if err != nil {
			w.Log.Warn("config watcher: fsnotify unavailable, polling only", "error", err.Error())
		} else {
			defer func() { _ = fw.Close() }()
			events, errs = fw.Events, fw.Errors
		}
	}
	// applied is the content in effect; rejected the last invalid content
	// (logged once). A read can catch a write half-done (truncated file):
	// that is rejected, and the finished write is then compared with
	// applied, so unchanged content is still not re-applied.
	applied, rejected := current, []byte(nil)
	poll := time.NewTicker(w.Interval)
	defer poll.Stop()
	debounce := time.NewTimer(time.Hour)
	debounce.Stop()
	base := filepath.Base(w.Path)
	check := func() {
		data, err := os.ReadFile(w.Path)
		if err != nil || bytes.Equal(data, rejected) {
			return
		}
		if bytes.Equal(data, applied) {
			rejected = nil
			return
		}
		c, err := w.Load(w.Path)
		if err != nil {
			rejected = data
			w.Log.Error("config reload failed, keeping the previous config", "error", err.Error())
			return
		}
		rejected = nil
		if bytes.Equal(c.Raw(), applied) { // Load re-read a finished write
			return
		}
		applied = c.Raw()
		w.Log.Info("config reloaded", "namespaces", len(c.Namespaces))
		w.OnChange(c)
	}
	for {
		select {
		case <-ctx.Done():
			return nil
		case ev := <-events:
			if filepath.Base(ev.Name) == base || ev.Has(fsnotify.Create) {
				debounce.Reset(w.Debounce)
			}
		case err := <-errs:
			w.Log.Warn("config watcher error", "error", err.Error())
		case <-debounce.C:
			check()
		case <-poll.C:
			check()
		}
	}
}
