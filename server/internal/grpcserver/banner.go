package grpcserver

import (
	"fmt"
	"net"
	"strconv"
	"strings"

	"buffer/server/pkg/e2e"
)

// NamespaceCount is a namespace with its number of active devices.
type NamespaceCount struct {
	Name    string
	Devices int
}

// BannerInfo is what the startup banner shows.
type BannerInfo struct {
	Version       string
	Listen        string
	TLSMode       string
	PublicAddress string
	// CertSHA256 is the leaf certificate fingerprint (nil for ACME, where
	// certificates rotate and pinning is not used).
	CertSHA256 []byte
	Namespaces []NamespaceCount
}

// devicesWord returns the Russian plural form for n devices.
func devicesWord(n int) string {
	switch {
	case n%10 == 1 && n%100 != 11:
		return "устройство"
	case n%10 >= 2 && n%10 <= 4 && (n%100 < 12 || n%100 > 14):
		return "устройства"
	default:
		return "устройств"
	}
}

// Banner renders the startup log banner (README §6.1) with connect links
// in the canonical format of spec §9.1.
func Banner(b BannerInfo) string {
	var sb strings.Builder
	fmt.Fprintf(&sb, "Buffer server %s · слушаю %s · TLS %s\n", b.Version, b.Listen, b.TLSMode)
	if b.CertSHA256 != nil {
		sb.WriteString("Отпечаток сертификата SHA-256:\n  " + e2e.FormatCertFingerprint(b.CertSHA256) + "\n")
	}
	if len(b.Namespaces) == 0 {
		sb.WriteString("Неймспейсы: нет\n")
	} else {
		parts := make([]string, len(b.Namespaces))
		for i, n := range b.Namespaces {
			parts[i] = fmt.Sprintf("%s (%d)", n.Name, n.Devices)
			if n.Devices > 0 {
				parts[i] = fmt.Sprintf("%s (%d %s)", n.Name, n.Devices, devicesWord(n.Devices))
			}
		}
		sb.WriteString("Неймспейсы: " + strings.Join(parts, ", ") + "\n")
	}
	host, port, err := net.SplitHostPort(b.PublicAddress)
	p, perr := strconv.Atoi(port)
	if b.PublicAddress == "" || err != nil || perr != nil {
		sb.WriteString("Ссылки для подключения не показаны: укажите \"public_address\" в config.json\n")
		return sb.String()
	}
	sb.WriteString("Ссылки для подключения (пароль в них НЕ входит):\n")
	for _, n := range b.Namespaces {
		l := e2e.ConnectLink{Host: strings.ToLower(host), Port: uint16(p), Namespace: n.Name, CertSHA256: b.CertSHA256}
		sb.WriteString("  " + l.String() + "\n")
	}
	return sb.String()
}
