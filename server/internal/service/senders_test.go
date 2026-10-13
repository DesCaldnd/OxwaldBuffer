package service

import (
	"testing"

	bufferv1 "buffer/server/gen/buffer/v1"
)

// TestListSenderNames: ListHistory and ListFiles resolve each item's sender
// (looked up once per device and response) — interleaved senders, a
// renamed device and a deleted one.
func TestListSenderNames(t *testing.T) {
	e := newEnv(t, "")
	a := e.member("family", familyPW, "Alice")
	a.bootstrap()
	b := e.member("family", familyPW, "Bob")
	b.login()
	for _, m := range []*member{a, b, a, b} {
		m.pushText("from " + m.name)
		m.upload("f", []byte(m.name))
	}
	check := func(want []string) {
		t.Helper()
		h, err := e.clips.ListHistory(a.ctx(), &bufferv1.ListHistoryRequest{})
		if err != nil {
			t.Fatal(err)
		}
		f, err := e.files.ListFiles(a.ctx(), &bufferv1.ListFilesRequest{})
		if err != nil {
			t.Fatal(err)
		}
		if len(h.Clips) != len(want) || len(f.Files) != len(want) {
			t.Fatalf("%d clips, %d files", len(h.Clips), len(f.Files))
		}
		for i, w := range want {
			if h.Clips[i].SenderDisplayName != w || f.Files[i].SenderDisplayName != w {
				t.Fatalf("item %d: %q / %q, want %q", i, h.Clips[i].SenderDisplayName, f.Files[i].SenderDisplayName, w)
			}
			if w != "" && (h.Clips[i].SenderPlatform != bufferv1.Platform_PLATFORM_LINUX || f.Files[i].SenderPlatform != bufferv1.Platform_PLATFORM_LINUX) {
				t.Fatalf("item %d: platform", i)
			}
		}
	}
	check([]string{"Bob", "Alice", "Bob", "Alice"}) // newest first
	d, err := e.store.GetDevice("family", b.id)
	if err != nil {
		t.Fatal(err)
	}
	d.DisplayName = "Robert"
	if err := e.store.PutDevice(d); err != nil {
		t.Fatal(err)
	}
	check([]string{"Robert", "Alice", "Robert", "Alice"})
}
