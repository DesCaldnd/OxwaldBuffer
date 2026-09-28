package integration

import (
	"bufio"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"testing"
	"time"
)

// goPeer drives cmd/goclient over its JSON-lines protocol (as the Dart
// interop tests do).
type goPeer struct {
	t   *testing.T
	in  io.WriteCloser
	out *bufio.Scanner
}

func buildGoclient(t *testing.T) string {
	t.Helper()
	bin := filepath.Join(t.TempDir(), "goclient")
	cmd := exec.Command("go", "build", "-o", bin, "./cmd/goclient")
	if out, err := cmd.CombinedOutput(); err != nil {
		t.Fatalf("building goclient: %v\n%s", err, out)
	}
	return bin
}

func startPeer(t *testing.T, bin string, s *Server, ns, pw, name string) *goPeer {
	t.Helper()
	cmd := exec.Command(bin, "--addr", s.Addr, "--fp", hex.EncodeToString(s.Fingerprint), "--ns", ns, "--password", pw, "--name", name)
	in, _ := cmd.StdinPipe()
	out, _ := cmd.StdoutPipe()
	cmd.Stderr = os.Stderr
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { in.Close(); cmd.Process.Kill(); cmd.Wait() })
	sc := bufio.NewScanner(out)
	sc.Buffer(make([]byte, 1<<20), 64<<20)
	return &goPeer{t: t, in: in, out: sc}
}

func (p *goPeer) do(req map[string]any) map[string]any {
	p.t.Helper()
	b, _ := json.Marshal(req)
	if _, err := p.in.Write(append(b, '\n')); err != nil {
		p.t.Fatal(err)
	}
	if !p.out.Scan() {
		p.t.Fatalf("goclient exited: %v", p.out.Err())
	}
	var res map[string]any
	if err := json.Unmarshal(p.out.Bytes(), &res); err != nil {
		p.t.Fatal(err)
	}
	if res["ok"] != true {
		p.t.Fatalf("%v → %v", req["cmd"], res)
	}
	return res
}

func TestGoclientFileCommands(t *testing.T) {
	bin := buildGoclient(t)
	s := startServer(t, baseConfig(nsPlain("family", pwFamily)))
	a := startPeer(t, bin, s, "family", pwFamily, "GoA")
	b := startPeer(t, bin, s, "family", pwFamily, "GoB")
	a.do(map[string]any{"cmd": "login"})
	a.do(map[string]any{"cmd": "subscribe"})
	b.do(map[string]any{"cmd": "login"})
	b.do(map[string]any{"cmd": "subscribe"})
	b.do(map[string]any{"cmd": "wait_key", "epoch": 1})

	dir := t.TempDir()
	src := filepath.Join(dir, "src.bin")
	data := make([]byte, 3<<20+77)
	rand.Read(data)
	os.WriteFile(src, data, 0o600)
	sum := sha256.Sum256(data)
	want := hex.EncodeToString(sum[:])

	up := a.do(map[string]any{"cmd": "upload_file", "name": "Отчёт.pdf", "mime": "application/pdf", "path": src})
	id := up["file_id"].(string)
	if up["chunk_count"].(float64) != 4 || up["name"] != "Отчёт.pdf" {
		t.Fatalf("upload %v", up)
	}
	got := b.do(map[string]any{"cmd": "wait_file", "timeout_ms": 10000})
	if got["file_id"] != id || got["meta_ok"] != true || got["mime"] != "application/pdf" {
		t.Fatalf("wait_file %v", got)
	}
	list := b.do(map[string]any{"cmd": "list_files"})
	if files := list["files"].([]any); len(files) != 1 || list["used_bytes"].(float64) != float64(len(data)+4*16) {
		t.Fatalf("list %v", list)
	}
	// dropped after 2 chunks, then resumed into the same file
	dst := filepath.Join(dir, "dst.part")
	r := b.do(map[string]any{"cmd": "download_file", "file_id": id, "path": dst, "stop_after_chunks": 2})
	if r["complete"] != false || r["next_chunk"].(float64) != 2 || r["size"].(float64) != 2<<20 {
		t.Fatalf("stopped download %v", r)
	}
	r = b.do(map[string]any{"cmd": "download_file", "file_id": id, "path": dst, "from_chunk": 2})
	if r["complete"] != true || r["sha256"] != want {
		t.Fatalf("resumed download %v", r)
	}
	r = a.do(map[string]any{"cmd": "download_file", "file_id": id})
	if r["sha256"] != want || len(r["data"].(string)) == 0 {
		t.Fatalf("in-memory download %v", r["sha256"])
	}
	b.do(map[string]any{"cmd": "delete_file", "file_id": id, "timeout_ms": int(10 * time.Second / time.Millisecond)})
	if list := a.do(map[string]any{"cmd": "list_files"}); len(list["files"].([]any)) != 0 {
		t.Fatalf("after delete %v", list)
	}
}
