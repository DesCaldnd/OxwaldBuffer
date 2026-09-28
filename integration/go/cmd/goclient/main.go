// Command goclient is a scriptable Go device (server/pkg/testclient) for the
// Dart ⇄ Go interop tests (README §10.3 item 2). It reads one JSON command per
// line on stdin and answers with one JSON line on stdout:
//
//	{"cmd":"login"}                                  → {"ok":true,"device_id":…,"current_epoch":…}
//	{"cmd":"subscribe"}                              → starts the event stream (key exchange is automatic)
//	{"cmd":"push","kind":1,"mime":"text/plain; charset=utf-8","data":"<base64>"} → {"clip_id":…}
//	{"cmd":"wait_clip","timeout_ms":10000}           → next ClipAdded from another device, decrypted
//	{"cmd":"fetch","clip_id":""}                     → decrypted clip (empty = latest)
//	{"cmd":"wait_key","epoch":2,"timeout_ms":10000}  → waits until K_ns(epoch) is held
//	{"cmd":"state"}                                  → {"current_epoch":…,"has_key":…}
//	{"cmd":"revoke","device_id":…} / {"cmd":"rotate"} / {"cmd":"refresh"} / {"cmd":"devices"} / {"cmd":"set_password","password":…}
//
// Contract v1.2 signatures (spec §15):
//
//	{"cmd":"enable_signing"}                         → Ed25519 signing key, sent at the next login (or
//	    registered now if logged in) → {"signing_public_key":"<base64>"}
//	"push" with "sign":true                          → appends a ContentSignature trailer
//	"wait_clip" / "fetch" with "verify":true         → fetch with include_signature and add
//	    "signature":"verified"|"invalid"|"unverified" (sender key from ListDevices, proof checked)
//
// Files feed (contract v1.1; plaintext from "path" or base64 "data"):
//
//	{"cmd":"upload_file","name":"a.pdf","mime":"application/pdf","path":"/tmp/a.pdf"} → {"file_id":…,"epoch":…,"chunk_count":…}
//	{"cmd":"list_files"}                             → {"files":[{file_id,name,mime,mtime_ms,…}],"used_bytes":…,"quota_bytes":…}
//	{"cmd":"wait_file","timeout_ms":10000}           → next FileAdded from another device (metadata, decrypted name)
//	{"cmd":"download_file","file_id":…,"path":"/tmp/out","from_chunk":0,"stop_after_chunks":0}
//	    → {"next_chunk":…,"complete":bool,"size":…,"sha256":hex,"name":…} (without "path": also "data");
//	    from_chunk > 0 resumes into "path" (truncated to from_chunk·chunk_size first);
//	    stop_after_chunks > 0 aborts the stream after that many chunks (simulated drop)
//	{"cmd":"delete_file","file_id":…}
//	{"cmd":"quit"}
//
// Errors: {"ok":false,"error":"…","reason":"ERROR_REASON_…"}.
//
//	goclient --addr 127.0.0.1:7443 --fp <hex sha256> --ns family --password pw --name Go
package main

import (
	"bufio"
	"context"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"sync"
	"time"

	bufferv1 "buffer/server/gen/buffer/v1"
	"buffer/server/pkg/testclient"
)

type request struct {
	Cmd       string `json:"cmd"`
	Kind      int32  `json:"kind"`
	Mime      string `json:"mime"`
	Data      string `json:"data"`
	ClipID    string `json:"clip_id"`
	DeviceID  string `json:"device_id"`
	Password  string `json:"password"`
	Epoch     uint32 `json:"epoch"`
	TimeoutMS int    `json:"timeout_ms"`
	Sign      bool   `json:"sign"`
	Verify    bool   `json:"verify"`
	// files
	Name            string `json:"name"`
	Path            string `json:"path"`
	FileID          string `json:"file_id"`
	FromChunk       uint32 `json:"from_chunk"`
	StopAfterChunks uint32 `json:"stop_after_chunks"`
}

type device struct {
	c      *testclient.Client
	sub    *testclient.Subscription
	mu     sync.Mutex
	clips  chan *bufferv1.ClipInfo
	files  chan *bufferv1.FileInfo
	events []string
}

func main() {
	addr := flag.String("addr", "", "server host:port")
	fp := flag.String("fp", "", "pinned certificate SHA-256 (hex)")
	ns := flag.String("ns", "", "namespace")
	pw := flag.String("password", "", "namespace password")
	name := flag.String("name", "Go device", "display name")
	flag.Parse()
	pin, err := hex.DecodeString(*fp)
	if err != nil || len(pin) != 32 {
		fmt.Fprintln(os.Stderr, "goclient: --fp must be 64 hex chars")
		os.Exit(2)
	}
	conn, err := testclient.Dial(*addr, pin)
	if err != nil {
		fmt.Fprintln(os.Stderr, "goclient:", err)
		os.Exit(1)
	}
	defer conn.Close()
	c, err := testclient.New(conn, *ns, *pw, *name)
	if err != nil {
		fmt.Fprintln(os.Stderr, "goclient:", err)
		os.Exit(1)
	}
	d := &device{c: c, clips: make(chan *bufferv1.ClipInfo, 256), files: make(chan *bufferv1.FileInfo, 256)}
	out := json.NewEncoder(os.Stdout)
	in := bufio.NewScanner(os.Stdin)
	in.Buffer(make([]byte, 1<<20), 64<<20)
	for in.Scan() {
		var req request
		if err := json.Unmarshal(in.Bytes(), &req); err != nil {
			out.Encode(map[string]any{"ok": false, "error": err.Error()})
			continue
		}
		if req.Cmd == "quit" {
			out.Encode(map[string]any{"ok": true})
			return
		}
		res, err := d.run(req)
		if err != nil {
			out.Encode(map[string]any{"ok": false, "error": err.Error(), "reason": testclient.Reason(err).String()})
			continue
		}
		if res == nil {
			res = map[string]any{}
		}
		res["ok"] = true
		out.Encode(res)
	}
}

func timeout(req request) time.Duration {
	if req.TimeoutMS <= 0 {
		return 20 * time.Second
	}
	return time.Duration(req.TimeoutMS) * time.Millisecond
}

func clipResult(data []byte, info *bufferv1.ClipInfo) map[string]any {
	h := info.GetHeader()
	return map[string]any{"clip_id": h.GetClipId(), "kind": int32(h.GetKind()), "mime": h.GetMime(),
		"epoch": h.GetEpoch(), "sender_device_id": h.GetSenderDeviceId(), "data": base64.StdEncoding.EncodeToString(data)}
}

func (d *device) run(req request) (map[string]any, error) {
	ctx, cancel := context.WithTimeout(context.Background(), timeout(req))
	defer cancel()
	c := d.c
	switch req.Cmd {
	case "login":
		r, err := c.Login(ctx)
		if err != nil {
			return nil, err
		}
		return map[string]any{"device_id": c.DeviceID, "current_epoch": r.GetCurrentEpoch()}, nil
	case "subscribe":
		if d.sub != nil {
			d.sub.Close()
		}
		sub, err := c.Subscribe(context.Background(), &bufferv1.SubscribeRequest{})
		if err != nil {
			return nil, err
		}
		d.sub = sub
		welcome := make(chan struct{})
		go func() {
			once := sync.Once{}
			for ev := range sub.Events {
				if ev.GetWelcome() != nil {
					once.Do(func() { close(welcome) })
				}
				if ca := ev.GetClipAdded(); ca != nil && ca.GetClip().GetHeader().GetSenderDeviceId() != c.DeviceID {
					d.clips <- ca.GetClip()
				}
				if fa := ev.GetFileAdded(); fa != nil && fa.GetFile().GetHeader().GetSenderDeviceId() != c.DeviceID {
					d.files <- fa.GetFile()
				}
			}
		}()
		select {
		case <-welcome:
			return nil, nil
		case <-ctx.Done():
			return nil, fmt.Errorf("no Welcome: %v", sub.Err())
		}
	case "push":
		data, err := base64.StdEncoding.DecodeString(req.Data)
		if err != nil {
			return nil, err
		}
		info, err := c.PushWith(ctx, bufferv1.ClipKind(req.Kind), req.Mime, data, testclient.PushOptions{Sign: req.Sign})
		if err != nil {
			return nil, err
		}
		return map[string]any{"clip_id": info.GetHeader().GetClipId(), "epoch": info.GetHeader().GetEpoch()}, nil
	case "wait_clip":
		select {
		case info := <-d.clips:
			if err := c.WaitForKey(ctx, info.GetHeader().GetEpoch()); err != nil {
				return nil, err
			}
			return d.fetch(ctx, info.GetHeader().GetClipId(), req.Verify)
		case <-ctx.Done():
			return nil, fmt.Errorf("no clip from another device within %v", timeout(req))
		}
	case "fetch":
		return d.fetch(ctx, req.ClipID, req.Verify)
	case "enable_signing":
		if err := c.EnableSigning(); err != nil {
			return nil, err
		}
		if c.Tokens() != nil { // logged in
			if _, err := c.RegisterSigningKey(ctx); err != nil {
				return nil, err
			}
		}
		return map[string]any{"signing_public_key": base64.StdEncoding.EncodeToString(c.SigningPublicKey())}, nil
	case "wait_key":
		if err := c.WaitForKey(ctx, req.Epoch); err != nil {
			return nil, err
		}
		return nil, nil
	case "state":
		e := c.CurrentEpoch()
		return map[string]any{"device_id": c.DeviceID, "current_epoch": e, "has_key": c.Key(e) != nil}, nil
	case "revoke":
		_, err := c.Keys.RevokeDevice(c.Ctx(ctx), &bufferv1.RevokeDeviceRequest{DeviceId: req.DeviceID})
		return nil, err
	case "rotate":
		if err := c.Rotate(ctx, bufferv1.EpochReason_EPOCH_REASON_MANUAL); err != nil {
			return nil, err
		}
		return map[string]any{"current_epoch": c.CurrentEpoch()}, nil
	case "devices":
		r, err := c.Keys.ListDevices(c.Ctx(ctx), &bufferv1.ListDevicesRequest{})
		if err != nil {
			return nil, err
		}
		var list []map[string]any
		for _, dv := range r.GetDevices() {
			list = append(list, map[string]any{"device_id": dv.GetDeviceId(), "name": dv.GetDisplayName(),
				"revoked": dv.GetRevoked(), "online": dv.GetOnline(), "key_epoch": dv.GetKeyEpoch()})
		}
		return map[string]any{"devices": list, "current_epoch": r.GetCurrentEpoch(), "rotation_required": r.GetRotationRequired()}, nil
	case "refresh":
		return nil, c.Refresh(ctx)
	case "set_password":
		c.SetPassword(req.Password)
		return nil, nil
	case "upload_file", "list_files", "wait_file", "download_file", "delete_file":
		return d.runFiles(ctx, req)
	}
	return nil, fmt.Errorf("unknown command %q", req.Cmd)
}

// fetch downloads and decrypts a clip; with verify it also requests the
// signature trailer and reports the signature state.
func (d *device) fetch(ctx context.Context, clipID string, verify bool) (map[string]any, error) {
	c := d.c
	if !verify {
		data, info, err := c.Fetch(ctx, clipID)
		if err != nil {
			return nil, err
		}
		return clipResult(data, info), nil
	}
	f, err := c.FetchWith(ctx, clipID, true)
	if err != nil {
		return nil, err
	}
	st, err := c.VerifySignature(ctx, f)
	if err != nil {
		return nil, err
	}
	res := clipResult(f.Content, f.Info)
	res["signed"] = f.Info.GetSigned()
	res["signature"] = st.String()
	return res, nil
}
