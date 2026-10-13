# Buffer — Bluetooth LE peer delivery of clips and small files

Status: client-only extension (no server change, no contract revision), release 1.6.0.
Reference implementation: `client/packages/buffer_core/lib/src/bt/` (protocol, transport) and
`client/app/lib/platform/ble_radio.dart` (platform radio). Notation as in spec/crypto.md.

## 1. Goal and model

Devices of one namespace that share no network (no Wi-Fi, different networks, client isolation)
still deliver new clips and small files to each other directly when they are within Bluetooth
range. Bluetooth is a second **carrier** of the LAN session protocol (spec/lan.md §4): the same
handshake, keys, encrypted frames, operations and receiver-side validation; only discovery and the
byte pipe differ. The server stays the source of truth; its push always runs in parallel.

Priority for each target device: **LAN → Bluetooth → server** (§6).

## 2. Platforms

Plugin: [`bluetooth_low_energy`](https://pub.dev/packages/bluetooth_low_energy) 6.2.1 (central and
peripheral roles; Flutter ≥ 3.7, Dart ≥ 3.9 — used with Flutter 3.41 / Dart 3.11).

| Platform | Central (scan, connect) | Peripheral (advertise, GATT server) | Notes |
|---|---|---|---|
| Android 7+ | yes | yes | Android 12+: `BLUETOOTH_SCAN` (`neverForLocation`), `BLUETOOTH_CONNECT`, `BLUETOOTH_ADVERTISE` requested at run time; ≤ 11: legacy `BLUETOOTH`/`BLUETOOTH_ADMIN` + location (scanning) |
| iOS 13+ | yes | yes | `NSBluetoothAlwaysUsageDescription`; foreground only (no background modes) |
| macOS 10.15+ | yes | yes | sandbox entitlement `com.apple.security.device.bluetooth`, `NSBluetoothAlwaysUsageDescription` |
| Windows 10+ | yes | yes (adapter permitting) | the registered GATT service is advertised by the OS as well |
| Linux (BlueZ) | yes | **no** | sends clips / downloads files; cannot receive |

Feature detection: the app passes a radio only on these platforms; a radio that reports
`unsupported` (no BLE hardware), `poweredOff` or `unauthorized` keeps the transport idle. The
setting row is hidden where the platform has no radio.

Runs while the «Bluetooth» setting is on (default), the namespace session is signed in and the app
is in the foreground (mobile) — independent of network availability.

## 3. Discovery

Key: `k_tag = HKDF(k_beacon, 0^32, lp("buffer/v1/bt/tag") ‖ lp(ns))` (`k_beacon`: spec/lan.md §2).

Every device in the peripheral role advertises one 128-bit service UUID, the **tag**:

```
window = floor(unix_ms / 600 000)                      (10-minute windows)
salt   = random(4)                                     (new for every rotation)
tag    = "BUFBTA" (42 55 46 42 54 41) ‖ salt ‖
         HMAC(k_tag, lp("buffer/v1/bt/adv") ‖ u64(window) ‖ lp(salt) ‖ lp(device_id))[0:6]
```

* Legacy advertisement: flags (3 bytes) + complete list of 128-bit UUIDs (2 + 16) = 21 ≤ 31
  bytes; no name, no manufacturer data (Apple platforms cannot advertise either).
* Rotated every 10 minutes (new salt). Non-members see unrelated random values: they cannot link
  two tags of a device, nor tell namespaces or devices apart (only "some Buffer device": the
  prefix). Like LAN beacons, a tag proves nothing — identity comes from the handshake.
* Members scan without a filter (no prefix filters exist) and match a prefixed UUID by trial
  against the namespace's listed, non-revoked, proof-verified devices for windows `w−1, w, w+1`
  (a stale / replayed tag is ignored). Results are cached per UUID until the device list changes —
  a match for at most one window (10 min; then matched again, so a replayed old tag stops
  matching and a revoked device disappears), an unknown tag for a minute (the device list may
  grow). Devices not in the cached device list cannot be found.
* A device not seen for 30 s is forgotten.

## 4. GATT service

| | UUID | Properties |
|---|---|---|
| Service | `42554642-5401-4c45-8000-000000000001` | primary |
| RX | `42554642-5401-4c45-8000-000000000002` | write (with response) — central → peripheral |
| TX | `42554642-5401-4c45-8000-000000000003` | notify — peripheral → central |

The service UUID is fixed and not advertised (except by Windows, which advertises registered
services itself). The device that has something to send (or wants a file) is the central: it
connects to the peer's address from the sighting, requests MTU 517 (Android; iOS negotiates by
itself), discovers the service, subscribes to TX, then the session starts. The peripheral treats a
central's TX subscription as a new incoming connection. One GATT connection per operation, as one
TCP connection per operation on the LAN. Connection attempts: 2 (1 s apart), 10 s each.

## 5. Link layer

Each RX write / TX notification carries one packet of at most `MTU − 3` bytes:

```
0x01 ‖ bytes            DATA    a piece of the session byte stream (≥ 1 byte)
0x02 ‖ u16_be(n)        CREDIT  the sender may send n more DATA packets
0x03                    CLOSE   end of session (EOF)
```

* Credit flow control: each side may send 16 DATA packets before the first credit; a receiver
  grants credits for packets its reader consumed (every 8). GATT gives the application no
  back-pressure, so this bounds what a receiver buffers (≤ 16 packets) also while its reader is
  paused (disk writes).
* At most one write / notification in flight per link (write response / notification-sent
  callback).
* Violations close the link: DATA beyond credit, credit above the window, unknown type, empty
  DATA, packets > 517 bytes.
* CLOSE before disconnecting lets the other side see EOF without waiting for the radio
  (a peripheral on Apple platforms cannot observe a central's disconnect). After serving a
  session the peripheral waits up to 2 s for the central to disconnect first, so the last
  notification is not cut off.

On top runs the session of spec/lan.md §4 — `u32_be(len) ‖ body` frames, hello / finish
handshake (same `k_hello`, same replay cache semantics), AES-GCM frames, `clip`, `file_announce`,
`file_request` operations and their limits — with one difference: **hellos are sealed**. GATT
links are not encrypted (no pairing) and can be sniffed, and anybody re-advertising a captured tag
gets a member to connect and send its hello; a plain hello would reveal the device id and the
static device key, linking every tag and address of the device. So the body of each hello frame is

```
k_seal = HKDF(k_hello, 0^32, lp("buffer/v1/bt/hello-seal") ‖ lp(ns))
body   = nonce(12) ‖ AES-256-GCM(k_seal, nonce, LanHello, aad = lp("buffer/v1/bt/hello") ‖ lp(role))
```

(`role` = `"client"` / `"server"`, random nonce; a body that does not open ends the handshake).
The membership MAC inside the hello and everything after it are as on the LAN. Bluetooth-specific timeouts: handshake 20 s,
clip / announcement 4 min, file first answer 2 min, then 2 min per frame. At most 4 incoming
links (more are dropped at once), 2 outgoing links (more operations wait), 1 file served at a time.

## 6. Size cap and routing

Bluetooth moves roughly 10–100 KB/s. Cap: **2 MiB** (`BtOptions.maxPayloadBytes`):

* Clips with `plaintext_size` above the cap are never sent over Bluetooth; a receiver rejects them
  (its accepted clip size is `min(max_clip_bytes, cap)`).
* Files above the cap are never requested over Bluetooth; a holder refuses to serve them
  (`ack: REJECTED` before any chunk) and a requester aborts on a larger `info`.
* File announcements are small and go over Bluetooth whatever the file size.

Per target device (clips, announcements): the LAN if the device is a LAN peer, else Bluetooth if
the payload fits — a transport that fails to connect / times out falls back to the next one; an
answer of the peer (any ack) ends the attempt. File downloads: the sender first, then other
nearby peers, each over the LAN if reachable there, else Bluetooth for small files; then the
server. The server push runs in parallel in every case; receivers dedupe by `clip_id` /
`file_id` (one `ClipAddedEvent` / `FileAddedEvent`, whichever copy arrives first).

A device that comes into range later (a phone opening the app) gets the sender's clips and
announcements of the last 5 minutes it has not acknowledged (catch-up, spec/lan.md §5), over the
same route. Authorization offline since start uses the cached device list (spec/lan.md §4.1).

## 7. Limitations

* Real two-device BLE behaviour (throughput, MTU, iOS ⇄ Android interplay, Windows peripheral
  quirks) is not covered by automated tests: the protocol, link layer, discovery and routing are
  tested against an in-memory GATT fake; the platform adapter only by a smoke test.
* Foreground only on mobile (no background modes): a clip sent while the phone's app is in the
  background arrives when it is opened within the 5-minute catch-up window, else from the server.
* Android: `bluetooth_low_energy_android` is vendored with a fix (state re-read after the
  permission request, `client/packages/third_party/bluetooth_low_energy_android/PATCH.md`).
* Linux cannot receive (no peripheral role in the plugin / BlueZ).
* Devices missing from the cached device list cannot be identified from their tags.
* Windows advertises the fixed service UUID besides the tag (reveals "a Buffer device", not the
  namespace or device).
* Tag rotation (app timer) is not synchronized with the platform's own random-address rotation:
  an observer who sees one change while the other stays may link the old and the new tag of a
  nearby device (still without learning the namespace or the device id). Unlinkability holds only
  across both changes.
* Android ≤ 11 needs the location permission for BLE scanning (declared with
  `maxSdkVersion=30`).
