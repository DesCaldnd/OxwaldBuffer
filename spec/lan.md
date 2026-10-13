# Buffer — local network (LAN) peer delivery of clips and files

Status: client-only extension (no server change, no contract revision). Messages:
`proto/buffer/v1/lan.proto`. Reference implementation: `client/packages/buffer_core/lib/src/lan/`.
Notation as in spec/crypto.md (`lp`, `u32`, `u64`, `HKDF`, `HMAC`, `X25519`, `AES-GCM`).

## 1. Goal and model

When two devices of the same namespace are on the same Wi-Fi / LAN, a new clip is sent **directly**
to them in addition to the server push — also when the server is unreachable. The clip shipped is
byte-for-byte the clip pushed to the server (same `clip_id`, header, `K_ns`-encrypted chunks and
optional Ed25519 signature trailer), so receivers validate it exactly like a fetched clip.
The server stays the source of truth (history, pins, expiry); LAN delivery only makes a clip
arrive earlier / without the server. Scope: clips (text, HTML/Markdown, images, opaque, sensitive)
and the files feed (§8: new files are announced, downloads come from a nearby copy when one is
reachable).

Transports are pluggable (`PeerTransport`): Wi-Fi/LAN (this document) and Bluetooth LE
(spec/bt.md). The session protocol of §4 (handshake, encrypted frames, operations, limits;
`PeerProtocol`) runs over any reliable, ordered duplex byte stream (`PeerCarrier`): a TCP socket
here, a GATT link there. The bytes of a session are identical on every carrier.

## 2. Keys

All LAN keys derive from the namespace `proof_key` (spec/crypto.md §4), which only members hold,
and are bound to the namespace name:

```
k_beacon = HKDF(proof_key, 0^32, lp("buffer/v1/lan/beacon") ‖ lp(ns))
k_hello  = HKDF(proof_key, 0^32, lp("buffer/v1/lan/hello")  ‖ lp(ns))
```

## 3. Discovery (UDP)

Every 5 s each running device broadcasts a beacon to UDP port **47390** (255.255.255.255 and the
directed broadcast of each usable IPv4 interface, §3.1), and answers a non-reply beacon with a
unicast reply:

```
datagram = "BUFLAN1\0" ‖ nonce(12, random) ‖ AES-GCM(k_beacon, nonce, LanBeacon, aad = "BUFLAN1\0")
LanBeacon = {device_id, tcp_port, sent_at_ms, reply}
```

* Datagrams > 512 bytes, with another magic or failing decryption are ignored (non-members,
  other namespaces). Random nonces: non-members cannot link beacons to a device or namespace.
* Beacons with `|sent_at − now| > 2 min` are ignored (limits replays); own `device_id` ignored.
* A peer not heard from for 17 s is forgotten. A beacon proves membership only; the device
  identity is proven by the TCP handshake.

### 3.1 Targets

* **Directed broadcasts** use each interface's real netmask (`getifaddrs` on macOS / iOS / Linux /
  Android; /24 where the netmask is unknown, e.g. Windows): 172.20.10.2/28 (iPhone hotspot) →
  172.20.10.15. Skipped: loopback, link-local 169.254/16, point-to-point interfaces
  (`IFF_POINTOPOINT`), tunnel / VPN / cellular interfaces by name (`utun`, `tun`, `tap`, `ppp`,
  `wg`, `ipsec`, `gif`, `stf`, `awdl`, `llw`, `zt`, `tailscale`, `nordlynx`, `rmnet`, `ccmni`,
  `pdp_ip`), /31 and /32.
* **Unicast to remembered peers.** After a handshake (either side) with a device whose beacon was
  received, the beacon's source address and UDP port are remembered (in memory and in the
  namespace's local key-value store, ≤ 16 entries, dropped after 7 days unseen). Every beacon
  round is also sent unicast to them: a VPN or hotspot that drops broadcast often still routes
  the local subnet, and the peer's reply makes both sides find each other. Beacons stay sealed;
  nothing new is revealed.

## 4. Connection (TCP)

One connection per operation (delivered clip, announced file, file download), from the
connecting device to the other's advertised `tcp_port`.
Frames: `u32_be(len) ‖ body`. Limits: handshake frames ≤ 1 KiB; clip metadata ≤ 16 KiB; chunk
frames ≤ `max_chunk_size` (1 MiB if unknown) + 1 KiB; ≤ 16384 chunks; total ciphertext ≤
`plaintext_size + 16·chunk_count`; `plaintext_size ≤ max_clip_bytes`. A length prefix above the
current limit closes the connection before the body is read. Timeouts: handshake 5 s, clip /
announcement 60 s; file downloads (§8.3) have no overall limit: first answer 120 s, then 15 s per
frame in both directions. At most 8 concurrent incoming connections (more are closed at once).

### 4.1 Handshake

Each side has its registered X25519 device key `(s, S)` (`DeviceInfo.public_key`) and a fresh
ephemeral key `(e, E)` per connection.

```
hello_input(role, h [, peer_nonce]) = lp("buffer/v1/lan/hello") ‖ lp(role) ‖ lp(ns) ‖ u32(version)
    ‖ lp(device_id) ‖ lp(S) ‖ lp(E) ‖ lp(nonce) [‖ lp(peer_nonce)]
C → R  LanHello{1, id_C, S_C, E_C, nonce_C(32), mac = HMAC(k_hello, hello_input("client", …))}
R → C  LanHello{1, id_R, S_R, E_R, nonce_R(32), mac = HMAC(k_hello, hello_input("server", …, nonce_C))}
th  = SHA256(lp(hello_input_C) ‖ lp(mac_C) ‖ lp(hello_input_R) ‖ lp(mac_R))
ikm = X25519(e_C, E_R) ‖ X25519(s_C, E_R) ‖ X25519(e_C, S_R)        (all-zero results rejected)
base = HKDF(ikm, k_hello, lp("buffer/v1/lan/session") ‖ lp(th))
k_c2s, k_s2c, k_confirm = HKDF(base, 0^32, lp("c2s" | "s2c" | "confirm"))
C → R  LanFinish{HMAC(k_confirm, lp("buffer/v1/lan/finish") ‖ lp("client") ‖ lp(th))}
R → C  LanFinish{… lp("server") …}
```

The receiver checks, before answering: hello MAC (membership), version 1, `nonce_C` not seen
before (replay cache of 4096 nonces), `id_C ≠` own id, and **authorizes** `id_C`: a listed,
non-revoked device without `needs_relogin`, whose device proof verifies with `proof_key`
(spec/crypto.md §5) and whose registered key equals `S_C` (an id missing from the server's device
list of this session triggers at most one `ListDevices` per 30 s). Only while no server list has
been received in this session at all (offline since the app started) the list restored from the
offline cache is used instead — its entries whose device proof verifies; a device revoked since
then is still accepted until the server is reached (no network is when nearby delivery matters). The sender checks the receiver's hello MAC
(bound to `nonce_C`), that `id_R` is the device it meant to reach, and authorizes it the same way.
The finish MACs prove possession of both static private keys: a member that knows `proof_key` but
not another device's private key cannot impersonate it.

### 4.2 Clip transfer

After the handshake every frame is `AES-GCM(k_dir, u32(0) ‖ u64(counter), LanFrame,
aad = lp("buffer/v1/lan/frame"))` with a per-direction counter from 0 (no replay, reordering or
dropping inside a connection). The sender sends `LanFrame{clip: FetchResponse}` messages — `info`
(header + sender name/platform), chunks in order, optional `signature` — then `LanFrame{end}`; the
receiver answers `LanFrame{ack: ACCEPTED | DUPLICATE | REJECTED}` and closes.

The first frame of the connecting side selects the operation: `clip` (above), `file_announce` or
`file_request` (§8). These were added without changing the hello version (1): a peer that does not
know an operation answers `ack: REJECTED`, which newer peers treat as "not available".

## 5. Sending

`SyncEngine` seals a clip once (header, chunks, signature) and hands it to the nearby peers in
parallel with the server `Push`. Each target device gets it over its best transport: the LAN if
the device is reachable there, else Bluetooth if the clip fits the Bluetooth cap (spec/bt.md §6);
a transport that fails to connect falls back to the next one, a peer's answer (any ack) ends the
attempt. If the server is not reachable, the clip is still
delivered locally and queued **sealed**: the later server push uses the same `clip_id`. A retried
push answered `ALREADY_EXISTS / CLIP_ALREADY_EXISTS` counts as sent (an earlier attempt was
stored). Stale epoch / `OPAQUE_REQUIRED` re-seal (new id).

**Catch-up.** The sender keeps its sealed clips and file announcements of the last 5 minutes (the
receivers' freshness window, §6 / §8.1; at most 16): a device that comes into range later — a phone
opening the app (mobile apps run nearby delivery in the foreground only), a peer discovered a few
seconds after the push — gets, over its best transport, the ones it has not acknowledged yet
(oldest first; an ack of any kind counts).

## 6. Receiving

`SyncEngine.acceptPeerClip` runs the same validation as `Fetch` (header vs. the announced one,
key of the epoch, chunk order and AEAD, signature trailer only after the last chunk and decided
after all chunks, strict opaque envelope, `verifyContent`), plus:

* `header.sender_device_id` MUST equal the authenticated peer;
* size within the namespace limits for the kind;
* the authenticated `created_at` within ±5 min of local time (only fresh clips travel this way;
  older ones are rejected, so a captured clip cannot be replayed as new);
* already known with content / expired locally → `DUPLICATE`.

Peer clips carry no server fields: they are ordered by `created_at`; a sensitive clip gets a local
`expires_at = now + sensitive_ttl` (and `HistoryItem.expiresAt` also bounds it by
`created_at + ttl + 5 min`). A new clip is announced once (`ClipAddedEvent`, desktop auto-copy);
the server's later `ClipAdded` for the same `clip_id` merges server metadata without a second
announcement. A clip the server has not listed yet survives a resync.

## 7. Lifecycle and platforms

Runs while the "Local network delivery" setting is on (default), the namespace session is
signed in, the app is in the foreground (mobile) and a network is available; restarted when the
network comes back; stopped on pause, logout, namespace switch. Android holds a
`WifiManager.MulticastLock` while running (permissions `ACCESS_WIFI_STATE`,
`CHANGE_WIFI_MULTICAST_STATE`). macOS: sandbox `network.server` + `network.client`,
`NSLocalNetworkUsageDescription`. **iOS: disabled** — sending UDP broadcast requires the
restricted `com.apple.developer.networking.multicast` entitlement; `NSLocalNetworkUsageDescription`
is declared for a future version.

## 8. Files feed

### 8.1 Announcement

When a device starts a resumable upload (stable header, `upload_resume_seconds > 0`; the header is
journaled first), it sends `LanFrame{file_announce: LanFileAnnounce{FileInfo}}` to every peer — the
header exactly as uploaded (incl. `meta_nonce` / `encrypted_meta`), sender name/platform and
`signed`, no server fields — even when the server is unreachable. At most 256 announced files
not yet confirmed by the server are kept (more are rejected). `FilesEngine.acceptPeerFile`
validates it like a listed file (`validateFileHeader`, meta decrypted with `K_ns` of its epoch,
which authenticates the whole header) plus: `header.sender_device_id` = the authenticated peer,
`plaintext_size ≤ max_file_bytes`, authenticated `created_at` within ±5 min of local time. It is
shown at once (`FileAddedEvent`) with a local `expires_at = now + file_ttl`; the server's later
`FileAdded` for the same `file_id` merges server metadata without a second event (a different
header is classified afresh). Announced files the server has not confirmed are never written to
the offline cache, survive a listing, and are dropped by a listing once the server confirmed and
then no longer lists them. Content and signature are checked when downloaded (§8.3).

### 8.2 Serving: re-encryption of a local copy

Peers keep no ciphertext. A device serves a file from a local **plaintext** copy: the source of
its own upload (while running, failed, or done this session) or a completed download (its saved
path, or the app's map of downloaded files). File chunk `i` is `AES-GCM(K_ns(epoch),
nonce_prefix ‖ u32(i), plaintext[i·chunk_size …], aad_base ‖ u32(i) ‖ u8(is_last))`: with the
same header and plaintext the re-encryption is byte-identical to the uploaded ciphertext (and
Ed25519 signatures are deterministic). Re-encrypting **different** plaintext under these nonces
would be AES-GCM nonce reuse, therefore:

1. Before any byte is sent, the holder re-encrypts the whole copy and computes every
   `chunk_hash_i`; `chunks_hash` must equal the authenticated value: the digest of its own upload
   or of its verified download (kept with the file in the offline cache), or — for an upload
   of this session — the upload's chunk hashes: one in-memory list per header shared by the
   upload and every serve, so that whoever encrypts chunk `i` first fixes its hash and everyone
   else must match it (the upload checks each chunk before sending it and restarts under a new
   id on any difference). Hashes fixed by a serve are durable in the upload journal before
   anything is sent (a resume after a crash checks against them; a journal failure refuses the
   serve); a failed upload is served only once its journal record is gone (never resumed).
   Otherwise (changed, shorter, deleted, unreadable) the answer is `ack: NOT_FOUND`.
2. The stream re-encrypts again and re-checks every chunk against step 1 before sending it;
   a difference aborts the connection (the copy changed between the passes).

Nothing is written to disk for serving. At most 2 downloads are served at once, counting
verification passes whose requester already gave up (a pass is abandoned after 120 s); a device
may cause at most 8 verification passes per 10 minutes (more: `BUSY`).

### 8.3 Downloading

`LanFrame{file_request: {file_id, from_chunk}}` → `LanFrame{file: DownloadResponse}` × n (`info`,
chunks from `from_chunk`, the signature trailer if the holder has one) → `LanFrame{end}`, or one
`ack` (NOT_FOUND, BUSY, REJECTED). Frame limits: `info` ≤ 16 KiB, chunks ≤ `max_chunk_size` +
1 KiB; the requester buffers at most one frame ahead of its disk writes.

The requester asks the file's sender first (it has the source), then other nearby peers — each
over the LAN if reachable there, else over Bluetooth only for files within the Bluetooth cap
(spec/bt.md §6; a larger file is never requested over Bluetooth, that peer is skipped) — and
runs **the same verification as a server download**: info header equal to the known one
(fingerprint incl. meta), STREAM order / `is_last` / lengths / AEAD per chunk, signature trailer
only after the last chunk, decided after all chunks; a file listed (or announced) as signed
that arrives without a trailer counts as a stripped signature. Any failure falls back transparently and
resumes from the chunks already verified: refused / unreachable / timeout → next peer, then the
server; data that does not verify (bad chunk, different header, signature `missing` / `invalid`)
→ that peer is not asked again for the file; a bad signature costs only the last chunk +
signature from the server. While the server is unreachable, retries keep trying peers. Progress
is reported as usual (`FileTransfer.local` = from a nearby device). A file announced by a peer
but not on the server yet is not "gone" when the server answers `FILE_NOT_FOUND` (retried).

## 9. Limitations

* Networks with client isolation (guest Wi-Fi) see no peers; where broadcast is blocked only
  remembered peers (§3.1) are found. Windows assumes /24 directed broadcasts.
* Devices whose device list was never fetched (offline since login, nothing cached) cannot
  authorize each other.
* A receiver without the key of the clip's epoch rejects the peer copy (the server copy is
  fetched later as usual).
* Files: only resumable uploads are announced; peers that appear after the announcement learn of
  the file from the server (except within the 5-minute catch-up window, §5). An uploader serves its own file only while it still has the source
  (this session); downloads made before this version have no stored digest and are not served.
  Serving costs a full re-encryption pass per request (no cached hashes).
