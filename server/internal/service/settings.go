package service

import (
	"context"

	"google.golang.org/protobuf/proto"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/internal/config"
	"buffer/server/internal/hub"
)

// ContractRevision is reported in GetNamespaceParams and Login (contract
// v1.2 §12).
const ContractRevision = 2

// nsOptions returns the NamespaceOptions of ns under config c (defaults for
// an unknown namespace).
func nsOptions(c *config.Config, ns string) *bufferv1.NamespaceOptions {
	o := &bufferv1.NamespaceOptions{}
	if n := c.Namespace(ns); n != nil {
		o.HideMetadata = n.HideMetadata
		o.KeyRotationDays = uint32(n.KeyRotationDays)
	}
	return o
}

// publishSettingsChanges emits NamespaceSettingsChanged to every namespace
// present in both configs whose effective limits or options differ
// (contract v1.2 §12 "Settings updates").
func (s *Server) publishSettingsChanges(ctx context.Context, old, c *config.Config) {
	for _, ns := range c.Namespaces {
		if old.Namespace(ns.Name) == nil {
			continue
		}
		l, o := s.limits(c, ns.Name), nsOptions(c, ns.Name)
		if proto.Equal(l, s.limits(old, ns.Name)) && proto.Equal(o, nsOptions(old, ns.Name)) {
			continue
		}
		s.opts.Log.InfoContext(ctx, "namespace settings changed", "namespace", ns.Name)
		ev := event(s.now())
		ev.Payload = &bufferv1.Event_NamespaceSettingsChanged{NamespaceSettingsChanged: &bufferv1.NamespaceSettingsChanged{Limits: l, Options: o}}
		s.publish(ns.Name, ev, hub.Target{})
	}
}
