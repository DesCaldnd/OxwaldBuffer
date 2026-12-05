package passclient

import (
	"context"
	"strings"
	"time"

	pulsev1 "github.com/DesCaldnd/OxwaldApi/go/gen/oxwald/pulse/v1"
	"github.com/DesCaldnd/OxwaldApi/go/pulse"
	"google.golang.org/protobuf/types/known/timestamppb"

	"buffer/server/internal/service"
)

type pendingMetrics struct {
	token string
	event *pulsev1.PulseEvent
}

func (c *Client) RecordMetric(token string, p service.Principal, name string, value float64, label string) {
	if token == "" {
		return
	}
	event := &pulsev1.PulseEvent{EventId: pulse.NewUUIDv7(), AppId: appID, DeviceId: p.DeviceID,
		MetricKey: name, NumValue: value, StrValue: label, OccurredAt: timestamppb.Now()}
	kind, group, _ := strings.Cut(p.Namespace, "-")
	if kind == "family" || kind == "team" {
		event.GroupId = group
	}
	switch name {
	case "buffer.clips_pushed":
		event.Kind = pulsev1.MetricKind_METRIC_KIND_COUNT
	case "buffer.files_transferred_bytes":
		event.Kind = pulsev1.MetricKind_METRIC_KIND_BYTES
	case "buffer.direction":
		event.Kind = pulsev1.MetricKind_METRIC_KIND_LABEL
	default:
		return
	}
	select {
	case c.metrics <- pendingMetrics{token: token, event: event}:
	default:
	}
}

func (c *Client) RunPulse(ctx context.Context) {
	client := pulsev1.NewPulseIngestServiceClient(c.conn)
	for {
		select {
		case <-ctx.Done():
			return
		case pending := <-c.metrics:
			call, cancel := context.WithTimeout(authContext(ctx, pending.token), 3*time.Second)
			_, _ = client.IngestBatch(call, &pulsev1.IngestBatchRequest{Events: []*pulsev1.PulseEvent{pending.event}})
			cancel()
		}
	}
}
