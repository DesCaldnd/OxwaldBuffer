package grpcserver

import (
	"bytes"
	"strings"
	"testing"
)

func TestBanner(t *testing.T) {
	fp := bytes.Repeat([]byte{0xa1, 0xf3}, 16)
	b := Banner(BannerInfo{
		Version: "1.0.0", Listen: ":7443", TLSMode: "self-signed", PublicAddress: "Clip.Home.lan:7443",
		CertSHA256: fp, Namespaces: []NamespaceCount{{"family", 3}, {"work", 0}},
	})
	want := []string{
		"Buffer server 1.0.0 · слушаю :7443 · TLS self-signed",
		"Отпечаток сертификата SHA-256:",
		"  A1F3 A1F3 A1F3 A1F3 A1F3 A1F3 A1F3 A1F3 A1F3 A1F3 A1F3 A1F3 A1F3 A1F3 A1F3 A1F3",
		"Неймспейсы: family (3 устройства), work (0)",
		"Ссылки для подключения (пароль в них НЕ входит):",
		"  buffer://clip.home.lan:7443/family#fp=" + strings.Repeat("A1F3", 16),
		"  buffer://clip.home.lan:7443/work#fp=" + strings.Repeat("A1F3", 16),
	}
	if got := strings.Split(strings.TrimRight(b, "\n"), "\n"); strings.Join(got, "\n") != strings.Join(want, "\n") {
		t.Fatalf("banner:\n%s\nwant:\n%s", b, strings.Join(want, "\n"))
	}
}

func TestBannerVariants(t *testing.T) {
	b := Banner(BannerInfo{Version: "dev", Listen: ":7443", TLSMode: "acme", PublicAddress: "[2001:DB8::1]:443",
		Namespaces: []NamespaceCount{{"a", 1}, {"b", 5}, {"c", 21}}})
	for _, s := range []string{"a (1 устройство)", "b (5 устройств)", "c (21 устройство)", "buffer://[2001:db8::1]:443/a\n"} {
		if !strings.Contains(b, s) {
			t.Errorf("missing %q in\n%s", s, b)
		}
	}
	if strings.Contains(b, "Отпечаток") || strings.Contains(b, "#fp=") {
		t.Error("no fingerprint without a pinned certificate")
	}
	b = Banner(BannerInfo{Version: "dev", Listen: ":7443", TLSMode: "self-signed", CertSHA256: []byte{1}})
	if strings.Contains(b, "buffer://") || !strings.Contains(b, "public_address") || !strings.Contains(b, "Неймспейсы: нет") {
		t.Errorf("no links without public_address:\n%s", b)
	}
}
