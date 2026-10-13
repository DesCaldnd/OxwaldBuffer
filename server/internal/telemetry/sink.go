package telemetry

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"time"
)

// Loki entry results (buffer_telemetry_loki_entries_total{result}).
const (
	LokiSent              = "sent"
	LokiDroppedQueueFull  = "dropped_queue_full"
	LokiDroppedPushFailed = "dropped_push_failed"
)

// LokiJob is the job label of client error reports in Loki.
const LokiJob = "buffer-client"

// ErrorLine is one client error report as forwarded to Loki (JSON line) or
// logged. It never contains the raw device id.
type ErrorLine struct {
	Kind             string `json:"kind"`
	Type             string `json:"type"`
	Message          string `json:"message"`
	Stack            string `json:"stack"`
	Fingerprint      string `json:"fingerprint"`
	Count            uint64 `json:"count"`
	Fatal            bool   `json:"fatal"`
	OccurredAt       string `json:"occurred_at,omitempty"`
	AppVersion       string `json:"app_version"`
	ClientAppVersion string `json:"client_app_version"`
	Platform         string `json:"platform"`
	OSVersion        string `json:"os_version"`
	DeviceModel      string `json:"device_model"`
	CoreVersion      string `json:"core_version"`
	BuildMode        string `json:"build_mode"`
	Device           string `json:"device"`
	Namespace        string `json:"namespace,omitempty"`
}

// errorEntry is a queued error report.
type errorEntry struct {
	at     time.Time
	labels map[string]string
	line   ErrorLine
}

// sink receives the error reports of accepted reports.
type sink interface {
	enqueue(e errorEntry)
	start()
	close(ctx context.Context) error
}

// logSink writes every error report to the server log (no Loki).
type logSink struct{ log *slog.Logger }

func (s logSink) enqueue(e errorEntry) {
	l := e.line
	attrs := []any{"kind", l.Kind, "type", l.Type, "message", l.Message, "fingerprint", l.Fingerprint,
		"count", l.Count, "fatal", l.Fatal, "occurred_at", l.OccurredAt, "app_version", l.AppVersion,
		"client_app_version", l.ClientAppVersion, "platform", l.Platform, "os_version", l.OSVersion,
		"device_model", l.DeviceModel, "core_version", l.CoreVersion, "build_mode", l.BuildMode, "device", l.Device}
	if l.Namespace != "" {
		attrs = append(attrs, "namespace", l.Namespace)
	}
	attrs = append(attrs, "stack", l.Stack)
	s.log.Info("client error report", attrs...)
}

func (logSink) start()                      {}
func (logSink) close(context.Context) error { return nil }

// LokiOptions tune the Loki sender (zero values: defaults).
type LokiOptions struct {
	// QueueSize bounds the entries waiting to be sent (default 1000).
	QueueSize int
	// BatchSize is the most entries per push (default 100).
	BatchSize int
	// FlushInterval is the longest an entry waits for a batch (default 1 s).
	FlushInterval time.Duration
	// Timeout of one push request (default 10 s).
	Timeout time.Duration
	// RetryDelay before the single retry of a failed push (default 1 s).
	RetryDelay time.Duration
	// Client is the HTTP client (default: a new one with Timeout).
	Client *http.Client
}

// lokiSink batches error reports to the Loki push API.
type lokiSink struct {
	url, tenant string
	o           LokiOptions
	log         *slog.Logger
	count       func(result string, n int)

	queue chan errorEntry

	mu       sync.Mutex
	lastTS   time.Time
	closed   bool
	started  bool
	quit     chan struct{}
	done     chan struct{}
	ctx      context.Context
	cancel   context.CancelFunc
	lastWarn time.Time
}

func newLokiSink(base, tenant string, o LokiOptions, log *slog.Logger, count func(string, int)) *lokiSink {
	if o.QueueSize <= 0 {
		o.QueueSize = 1000
	}
	if o.BatchSize <= 0 {
		o.BatchSize = 100
	}
	if o.FlushInterval <= 0 {
		o.FlushInterval = time.Second
	}
	if o.Timeout <= 0 {
		o.Timeout = 10 * time.Second
	}
	if o.RetryDelay <= 0 {
		o.RetryDelay = time.Second
	}
	if o.Client == nil {
		o.Client = &http.Client{Timeout: o.Timeout}
	}
	ctx, cancel := context.WithCancel(context.Background())
	return &lokiSink{
		url: strings.TrimRight(base, "/") + "/loki/api/v1/push", tenant: tenant, o: o, log: log, count: count,
		queue: make(chan errorEntry, o.QueueSize), quit: make(chan struct{}), done: make(chan struct{}),
		ctx: ctx, cancel: cancel,
	}
}

// enqueue adds e without blocking; a full queue drops it. Timestamps are
// made strictly increasing so that Loki never discards two identical lines
// received in the same instant as duplicates.
func (s *lokiSink) enqueue(e errorEntry) {
	s.mu.Lock()
	if s.closed {
		s.mu.Unlock()
		s.count(LokiDroppedQueueFull, 1)
		return
	}
	if !e.at.After(s.lastTS) {
		e.at = s.lastTS.Add(time.Nanosecond)
	}
	s.lastTS = e.at
	select {
	case s.queue <- e:
		s.mu.Unlock()
	default:
		s.mu.Unlock()
		s.count(LokiDroppedQueueFull, 1)
	}
}

func (s *lokiSink) start() {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.started || s.closed {
		return
	}
	s.started = true
	go s.run()
}

// close stops accepting entries, flushes the queue and waits for the
// sender (at most until ctx is done; then pending pushes are aborted).
func (s *lokiSink) close(ctx context.Context) error {
	s.mu.Lock()
	if s.closed {
		s.mu.Unlock()
		return nil
	}
	s.closed = true
	started := s.started
	s.mu.Unlock()
	close(s.quit)
	if !started {
		if n := len(s.queue); n > 0 {
			s.count(LokiDroppedPushFailed, n)
		}
		s.cancel()
		return nil
	}
	select {
	case <-s.done:
		s.cancel()
		return nil
	case <-ctx.Done():
		s.cancel()
		<-s.done
		return ctx.Err()
	}
}

func (s *lokiSink) run() {
	defer close(s.done)
	t := time.NewTicker(s.o.FlushInterval)
	defer t.Stop()
	batch := make([]errorEntry, 0, s.o.BatchSize)
	flush := func() {
		if len(batch) > 0 {
			s.send(batch)
			batch = batch[:0]
		}
	}
	for {
		select {
		case e := <-s.queue:
			batch = append(batch, e)
			if len(batch) >= s.o.BatchSize {
				flush()
			}
		case <-t.C:
			flush()
		case <-s.quit:
			for {
				select {
				case e := <-s.queue:
					batch = append(batch, e)
					if len(batch) >= s.o.BatchSize {
						flush()
					}
				default:
					flush()
					return
				}
			}
		}
	}
}

// lokiPush is the body of POST /loki/api/v1/push.
type lokiPush struct {
	Streams []lokiStream `json:"streams"`
}

type lokiStream struct {
	Stream map[string]string `json:"stream"`
	Values [][2]string       `json:"values"`
}

func streamKey(l map[string]string) string {
	// Label values never contain "\x00".
	return l["job"] + "\x00" + l["platform"] + "\x00" + l["app_version"] + "\x00" + l["kind"] + "\x00" + l["namespace"]
}

func encodePush(batch []errorEntry) ([]byte, error) {
	var p lokiPush
	idx := map[string]int{}
	for _, e := range batch {
		line, err := json.Marshal(e.line)
		if err != nil {
			return nil, err
		}
		k := streamKey(e.labels)
		i, ok := idx[k]
		if !ok {
			i = len(p.Streams)
			idx[k] = i
			p.Streams = append(p.Streams, lokiStream{Stream: e.labels})
		}
		p.Streams[i].Values = append(p.Streams[i].Values, [2]string{strconv.FormatInt(e.at.UnixNano(), 10), string(line)})
	}
	return json.Marshal(p)
}

// errRetryable marks failures worth one retry (network, 5xx, 429).
var errRetryable = errors.New("retryable")

func (s *lokiSink) send(batch []errorEntry) {
	body, err := encodePush(batch)
	if err == nil {
		err = s.post(body)
		if errors.Is(err, errRetryable) {
			select {
			case <-time.After(s.o.RetryDelay):
				err = s.post(body)
			case <-s.ctx.Done():
			}
		}
	}
	if err != nil {
		s.count(LokiDroppedPushFailed, len(batch))
		s.warn(err)
		return
	}
	s.count(LokiSent, len(batch))
}

func (s *lokiSink) post(body []byte) error {
	ctx, cancel := context.WithTimeout(s.ctx, s.o.Timeout)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, s.url, bytes.NewReader(body))
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/json")
	if s.tenant != "" {
		req.Header.Set("X-Scope-OrgID", s.tenant)
	}
	resp, err := s.o.Client.Do(req)
	if err != nil {
		if s.ctx.Err() != nil {
			return err
		}
		return fmt.Errorf("%w: %v", errRetryable, err)
	}
	msg, _ := io.ReadAll(io.LimitReader(resp.Body, 512))
	_, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, 64<<10))
	_ = resp.Body.Close()
	switch {
	case resp.StatusCode/100 == 2:
		return nil
	case resp.StatusCode >= 500 || resp.StatusCode == http.StatusTooManyRequests:
		return fmt.Errorf("%w: HTTP %d: %s", errRetryable, resp.StatusCode, strings.TrimSpace(string(msg)))
	default:
		return fmt.Errorf("HTTP %d: %s", resp.StatusCode, strings.TrimSpace(string(msg)))
	}
}

// warn logs a push failure at most once a minute.
func (s *lokiSink) warn(err error) {
	s.mu.Lock()
	now := time.Now()
	if now.Sub(s.lastWarn) < time.Minute {
		s.mu.Unlock()
		return
	}
	s.lastWarn = now
	s.mu.Unlock()
	s.log.Warn("telemetry: pushing client error reports to Loki failed; entries dropped", "error", err.Error())
}
