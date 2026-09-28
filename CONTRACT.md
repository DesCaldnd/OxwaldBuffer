# Buffer contract v1 — summary for server and client agents

Normative sources: `proto/buffer/v1/*.proto` (every field is documented there),
`spec/crypto.md`, `testvectors/*.json`. This file summarizes semantics that span several RPCs.
Contract is **frozen**: changes only via a proposal in `proto/CHANGES.md`. Current revision:
**contract v1.1** (v1 + files feed, §11; additive and wire-compatible).

Generated code: Go `buffer/server/gen/buffer/v1` (package `bufferv1`), Dart
`package:buffer_core/api.dart`. Regenerate: `make proto`.

## 1. Transport

* gRPC over HTTP/2 + TLS 1.3 only. Default port 7443.
* Self-signed mode: clients pin SHA-256 of the leaf certificate DER (spec §9); hostname/CA not
  checked when pinned.
* Protocol version: **1** (`GetNamespaceParamsResponse.protocol_version`,
  `LoginRequest.protocol_version`, `LoginResponse.protocol_version`).
* Max gRPC message size: server MUST accept at least 4 MiB (chunks are ≤ 1 MiB + 16).

## 2. RPCs

| Service.RPC | Auth | Purpose |
|---|---|---|
| `AuthService.GetNamespaceParams` | **none** | salt + Argon2 params (fake but stable for unknown ns) |
| `AuthService.Login` | **none** | auth_secret → tokens; registers device key + proof |
| `AuthService.Refresh` | **none** (refresh token in body) | rotate token pair |
| `AuthService.Logout` | bearer | revoke refresh family; `revoke_device=true` also revokes the device |
| `KeyService.ListDevices` | bearer | devices + current epoch + `rotation_required` |
| `KeyService.CreateEpoch` | bearer | CAS `epoch == current+1`, with envelopes, atomically |
| `KeyService.SubmitEnvelopes` | bearer | deliver K_ns of an existing epoch to devices |
| `KeyService.GetEnvelopes` | bearer | my envelopes (persisted, all epochs) |
| `KeyService.RequestKey` | bearer | re-broadcast `KeyRequested` for me (rate limited) |
| `KeyService.RevokeDevice` | bearer | revoke another device (sets `rotation_required`) |
| `KeyService.RenameDevice` | bearer | rename any device |
| `ClipService.Push` | bearer | client stream: header, then chunks 0..n-1 |
| `ClipService.Fetch` | bearer | server stream: `ClipInfo`, then chunks; empty id = latest |
| `ClipService.ListHistory` | bearer | metadata only, newest first |
| `ClipService.DeleteClip` | bearer | delete for everyone |
| `FileService.Upload` | bearer | (v1.1) client stream: `FileHeader`, then chunks 0..n-1; atomic commit |
| `FileService.ListFiles` | bearer | (v1.1) files feed, newest first, paginated; metadata + encrypted name |
| `FileService.Download` | bearer | (v1.1) server stream: `FileInfo`, then chunks from `from_chunk` (resume) |
| `FileService.DeleteFile` | bearer | (v1.1) delete a file for everyone |
| `EventService.Subscribe` | bearer | long-lived event stream |
| `grpc.health.v1.Health/Check` | none | used by `buffer-server healthcheck` |

Authenticated RPCs carry metadata `authorization: Bearer <access_token>`. The namespace and
device come **only from the token** (no namespace fields in authenticated requests). The
interceptor (unary + stream) checks: signature/exp/iss, device exists and not revoked
(`PERMISSION_DENIED/DEVICE_REVOKED`), token family not revoked (`SESSION_REVOKED`), `pwv` equals
the namespace's current pwv (`PASSWORD_CHANGED`), namespace still configured
(`NAMESPACE_REMOVED`).

## 3. Errors

Every error carries one `google.rpc.ErrorInfo` (`domain = "buffer.v1"`,
`reason` = full `ErrorReason` enum name, e.g. `"ERROR_REASON_RATE_LIMITED"`, metadata as
documented in `errors.proto`). Go: `status.New(code, msg).WithDetails(&errdetails.ErrorInfo{…})`
(`google.golang.org/genproto/googleapis/rpc/errdetails`). Dart: `GrpcError.details` contains the
decoded `ErrorInfo`; map `reason` with `ErrorReason.values.byName`.

| Code | Reasons |
|---|---|
| UNAUTHENTICATED | INVALID_CREDENTIALS, TOKEN_MISSING, TOKEN_INVALID, TOKEN_EXPIRED, REFRESH_TOKEN_INVALID, REFRESH_TOKEN_REUSED, PASSWORD_CHANGED, SESSION_REVOKED, NAMESPACE_REMOVED |
| PERMISSION_DENIED | DEVICE_REVOKED, SENDER_MISMATCH |
| RESOURCE_EXHAUSTED | RATE_LIMITED (`retry_after_seconds`), CLIP_TOO_LARGE (`max_bytes`, `kind`), TOO_MANY_DEVICES (`max_devices`), FILE_TOO_LARGE (`max_bytes`), FILES_QUOTA_EXCEEDED (`quota_bytes`, `used_bytes`), STORAGE_FULL |
| FAILED_PRECONDITION | STALE_EPOCH (`current_epoch`), NO_EPOCH, EPOCH_NOT_NEXT (`current_epoch`), UNSUPPORTED_PROTOCOL_VERSION (`server_protocol_version`) |
| ALREADY_EXISTS | EPOCH_ALREADY_EXISTS (`current_epoch`), DEVICE_ID_CONFLICT, CLIP_ALREADY_EXISTS, FILE_ALREADY_EXISTS |
| NOT_FOUND | CLIP_NOT_FOUND, DEVICE_NOT_FOUND, EPOCH_NOT_FOUND, FILE_NOT_FOUND |
| INVALID_ARGUMENT | MALFORMED_REQUEST (`field`), INVALID_NAMESPACE_NAME, INVALID_ID, INVALID_KEY_MATERIAL, INVALID_DISPLAY_NAME, INVALID_CLIP_HEADER, INVALID_CHUNK_SEQUENCE, INVALID_ENVELOPE, CANNOT_REVOKE_SELF, INVALID_FILE_HEADER (`field`), INVALID_FILE_META (`field`) |
| UNAVAILABLE | SERVER_SHUTTING_DOWN |
| INTERNAL | INTERNAL |

Client reactions: TOKEN_EXPIRED/TOKEN_INVALID → one singleflight `Refresh` then retry;
REFRESH_TOKEN_*, PASSWORD_CHANGED, SESSION_REVOKED, NAMESPACE_REMOVED → S13 (password);
DEVICE_REVOKED → wipe namespace secrets, new identity on next login.
Login never reveals whether the namespace exists (same error/timing).

## 4. Auth flow

1. `GetNamespaceParams(ns)` → salt, params (client validates spec §3.2), protocol_version.
2. Client: `master`, `auth_secret`, `proof_key`; generates `device_id` (UUIDv7) and X25519 key
   pair on first login (**client-generated**, since `device_proof` covers `device_id`);
   `device_proof`.
3. `Login` → `TokenPair`, `current_epoch`, devices, limits, `rotation_required`.
   Existing `device_id` + same public key = re-login (proof/name updated, previous families of
   the device revoked → their streams get `SessionInvalidated(SUPERSEDED)`). Same id with
   different key → `DEVICE_ID_CONFLICT`. New device beyond the limit → `TOO_MANY_DEVICES`.
   New device → `DeviceJoined`; re-login with changed proof/name → `DeviceUpdated`.
4. Access TTL 15 min, refresh TTL 30 days sliding. `Refresh` rotates; reuse of a used refresh
   token revokes the family → `REFRESH_TOKEN_REUSED` + `SessionInvalidated(REFRESH_TOKEN_REUSED)`
   on that device's streams. A small grace (≤ 10 s, same client retrying after a lost response)
   is NOT part of v1: any reuse is theft.
5. Password change in config → new pwv: every token of the namespace becomes invalid; every open
   stream gets `SessionInvalidated(PASSWORD_CHANGED)` and is closed; devices get
   `needs_relogin = true` until they log in again; `rotation_required = true`.
6. Namespace removed from config → `SessionInvalidated(NAMESPACE_REMOVED)`, streams closed,
   further calls `UNAUTHENTICATED/NAMESPACE_REMOVED`.

## 5. Key flow

* **First device**: `Login.current_epoch == 0` → generate K_ns, `CreateEpoch(epoch=1,
  reason=INITIAL)`. Loser of a race gets `ALREADY_EXISTS/EPOCH_ALREADY_EXISTS` → waits for an
  envelope (S07).
* **Key holder duty**: a device holding K_ns(current) serves every device with
  `key_epoch < current_epoch && !needs_relogin && !revoked` whose `device_proof` verifies:
  `SubmitEnvelopes`. Triggers: `KeyRequested` event, and a sweep via `ListDevices` after each
  `Welcome`. Add random 0–2 s jitter; duplicates are harmless.
* **Server emits `KeyRequested`** (to everyone except the subject) when a device lacking the
  current key (per `key_epoch`) logs in, opens a Subscribe stream, calls `RequestKey`, or is
  left without an envelope by `CreateEpoch`.
* **Envelopes**: stored per (epoch, sender, recipient), persisted until the recipient is
  revoked; storing one raises recipient `key_epoch` to max and emits `EnvelopeAvailable`
  (with server-filled `sender_public_key`, `sender_device_proof`) to the recipient only. Envelopes
  for older epochs are allowed (so new devices can read older history).
* **Old epochs still in use** (v1.1): when serving a device, key holders SHOULD also send
  envelopes for every older epoch they hold that is still referenced by a live file
  (`ListFiles`) or clip (`ListHistory`), so a newly joined device can open them. A device lacking
  the key of a live item calls `RequestKey{epoch}` for it (spec §13.7).
* **Receiving**: on `EnvelopeAvailable` or at startup (`GetEnvelopes`), verify sender proof,
  unwrap (spec §7.3), store K_ns.

## 6. Rotation

`rotation_required` becomes true on RevokeDevice, Logout(revoke_device) and password change; it
is reported in `LoginResponse`, `ListDevicesResponse`, `Welcome` and `DeviceRevoked`. It is
cleared by a successful `CreateEpoch`. The revoking device rotates immediately; any other
holder of the current key rotates after a random 2–10 s delay if still required. Rotation =
new random K_ns, `CreateEpoch(current+1, reason, envelopes for every verifiable non-revoked
device)`. Server broadcasts `EpochRotated`. Pushes must use the current epoch
(`STALE_EPOCH` otherwise → re-encrypt). Clients keep old epoch keys for history.
The manual "Сменить ключ" button is the same with `reason = MANUAL`.

## 7. Clips

* Push: header first; server validates `sender_device_id == caller`, `epoch == current`,
  kind/mime pair, `1 ≤ plaintext_size ≤ limit(kind)`, `1 ≤ chunk_size ≤ 1 MiB` (and `chunk_size ≥ 4096`
  when `chunk_count > 1`), chunk_count formula, nonce_prefix 8 bytes, UUIDv7 ids; then chunks strictly in order with exact
  ciphertext lengths (spec §8.3) and correct `is_last`. The server stores nothing until the
  client half-closes after the last chunk; then it stores atomically, applies `history_size`
  eviction, emits `ClipAdded` (to everyone, including the sender) and returns `PushResponse`.
  Idle push streams time out after 60 s.
* "Latest" = newest `received_at`. `ListHistory` returns ≤ `history_size`, newest first.
* Deletion by user / TTL / eviction emits `ClipDeleted` with reason.
* Limits defaults: text 1 MiB, image 20 MiB, history 20, TTL 168 h.

## 8. Events (`EventService.Subscribe`)

* First message: `Welcome{generation, resumed, latest_seq, current_epoch, rotation_required,
  heartbeat_interval_seconds}` with `seq = 0`. The stream is attached to the live feed before
  `Welcome` is sent.
* Logged events have `seq > 0`, strictly increasing per namespace within a `generation`;
  gaps are normal (targeted events). `Heartbeat` (every 20 s) and `Welcome` have `seq = 0`.
* Resume: `SubscribeRequest{resume_after_seq, resume_generation}`. If the generation matches
  and the ring buffer (≥ 1000 events or ≥ 10 min, server choice) still covers it,
  `resumed = true` and missed events are replayed; otherwise `resumed = false` and the client
  resyncs (`ListHistory`, `ListFiles`, `ListDevices`, `GetEnvelopes`). Handlers must be idempotent.
* `FileAdded` / `FileDeleted` (v1.1) → all devices; reasons `USER`, `TTL`, `NAMESPACE_REMOVED`.
* Targeting: `EnvelopeAvailable`, `SessionInvalidated` → only the target device;
  `KeyRequested` → all except the subject; others → all devices of the namespace.
* `DeviceRevoked` for the receiving device → it wipes keys; server then closes the stream with
  `PERMISSION_DENIED/DEVICE_REVOKED`.
* Access token expiry: server closes the stream with `UNAUTHENTICATED/TOKEN_EXPIRED` at `exp`;
  client refreshes and resubscribes with resume. Graceful shutdown: `UNAVAILABLE/SERVER_SHUTTING_DOWN`.
* Presence: online = ≥ 1 open stream; `PresenceChanged` on transitions; `last_seen_at` updated.
* Client reconnect: exponential backoff 1 s → 30 s with jitter; no event for 3 heartbeat
  intervals → reconnect.

## 9. Validation rules (shared)

* Namespace: `^[a-z0-9][a-z0-9._-]{0,62}$`.
* IDs (device, clip, file): canonical lowercase UUIDv7 `^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$`.
* Display name: trimmed, 1–64 code points, no Cc characters.
* Key material: auth_secret, public_key, device_proof = 32 bytes; envelope salt 32 / nonce 12 /
  ciphertext 48.

## 10. Rate limits (defaults)

Login: `limits.login_attempts_per_minute` (5) per IP and per namespace, exponential delay on
failures, `RATE_LIMITED` with `retry_after_seconds`. `GetNamespaceParams`: 60/min per IP.
`RequestKey`: 6/min per device.

## 11. Files feed (contract v1.1)

A per-namespace feed of encrypted files, **separate from the clip history** (clips are never
evicted by files and vice versa). Crypto: spec/crypto.md §13. Proto: `files.proto`.

* **Capability.** `ServerLimits.max_file_bytes == 0` (pre-v1.1 server) → clients hide the
  feature; such servers answer `UNIMPLEMENTED`. A v1.1 server fills `max_file_bytes`,
  `file_ttl_seconds`, `files_quota_bytes` from config.
* **Auth.** All RPCs bearer; namespace/device from the token only; any member may list,
  download and delete any file of its namespace (same model as clips).
* **Upload** (client stream, like Push). Header first; server validates: `file_id` UUIDv7
  (`INVALID_ID`) and unused (`FILE_ALREADY_EXISTS`), `sender_device_id == caller`
  (`SENDER_MISMATCH`), `epoch == current` (`STALE_EPOCH` / `NO_EPOCH`),
  `plaintext_size ≤ max_file_bytes` (`FILE_TOO_LARGE`, `0` allowed), `1 ≤ chunk_size ≤ 1 MiB`
  (and `chunk_size ≥ 4096` when `chunk_count > 1`), chunk_count formula, `nonce_prefix` 8 bytes, nanos range (`INVALID_FILE_HEADER`, metadata
  `field`), `meta_nonce` 12 bytes and `33 ≤ len(encrypted_meta) ≤ 4096`
  (`INVALID_FILE_META`), quota (below). Then chunks strictly in order with exact ciphertext
  lengths and `is_last` (`INVALID_CHUNK_SEQUENCE`). Chunks are streamed to a temporary blob;
  after the client half-closes following the last chunk the server re-checks the session and
  `epoch == current` (a rotation during the upload → `STALE_EPOCH`) and commits atomically (fsync +
  rename into place + metadata record), emits `FileAdded` (to everyone, incl. the sender) and
  returns `UploadResponse`. Any error or a broken/idle (60 s) stream deletes the temporary blob
  and releases the reservation; nothing becomes visible. **No upload resume in v1**: clients
  retry from scratch with a new `file_id` and fresh nonces.
* **Quota accounting.** Each file costs `max(plaintext_size + 16·chunk_count, 4096)` bytes
  (ciphertext, with a minimum per file). `used = Σ cost` of committed, non-expired files of the
  namespace **plus reservations** of in-flight uploads. At header time the server rejects when
  `used + cost > files_quota_bytes` or the namespace already has 10000 files (live + in-flight)
  → `RESOURCE_EXHAUSTED / FILES_QUOTA_EXCEEDED` (`quota_bytes`, `used_bytes`, `max_files`),
  otherwise reserves `cost` until commit/abort.
  Other files are **never** evicted to make room; lowering the quota only blocks new uploads.
  `ListFilesResponse.used_bytes/quota_bytes` expose the numbers for the UI.
* **Disk space.** After the quota check the server checks the free space of the disk the file
  will be stored on (see "Storage"): it must hold the ciphertext plus a configured reserve
  (`file_storage.min_free_disk_mb`) plus what in-flight uploads to that disk still have to
  write; otherwise `RESOURCE_EXHAUSTED / STORAGE_FULL` (no metadata). The same reason is
  returned if the disk fills up during the upload (ENOSPC): the temporary blob is deleted and
  the reservation released. Clients show "server storage is full, try later"; retrying later
  (after files expire) may succeed. Not related to the namespace quota.
* **ListFiles.** Newest `received_at` first (tie-break `file_id` descending), `page_size`
  default 100, max 500, opaque `page_token`, `next_page_token` empty at the end. Never returns
  expired files. On `Welcome.resumed == false` clients re-list.
* **Download.** `DownloadRequest{file_id, from_chunk}`: first message `FileInfo` (always the
  full, bit-exact header), then chunks `from_chunk … chunk_count−1`. Unknown/deleted/expired
  (`expires_at ≤ now`) → `NOT_FOUND / FILE_NOT_FOUND`; `from_chunk ≥ chunk_count` →
  `MALFORMED_REQUEST` (`field = "from_chunk"`). A file deleted while being downloaded: the server
  MAY finish the running stream (already-open blob) or abort with `FILE_NOT_FOUND`. Clients
  stream to a temp file, verify each chunk, rename after the last one, and resume with
  `from_chunk` after transport errors (spec §13.5). The server must not buffer whole files in
  memory (chunk-at-a-time I/O with flow control).
* **DeleteFile.** Any member; `FileDeleted{reason = USER, deleted_by_device_id}`; idempotency:
  unknown id → `FILE_NOT_FOUND` (clients treat it as success).
* **TTL janitor.** `expires_at = received_at + limits.file_ttl_hours` (current config value;
  recomputed if the config changes). A periodic janitor (≤ 1 min period, plus at startup)
  deletes expired files and emits `FileDeleted{reason = TTL}`; in-between, expired files are
  already invisible (list/download treat them as gone). Orphaned temporary blobs (crash during
  upload) are removed at startup.
* **Namespace removal.** Files of a removed namespace are purged together with its other data
  (at the latest after `file_ttl_hours`); `FileDeleted{reason = NAMESPACE_REMOVED}` is logged for
  completeness (streams are already closed).
* **Storage (server-internal, informative).** A blob-store interface (put temp → commit, open
  range from chunk, delete, list) with a filesystem implementation under
  `<data dir>/files/<ns>/<file_id>` (chunks stored contiguously; chunk `i` is at offset
  `i · (chunk_size + 16)`), temp area `<data dir>/files/.tmp/`. Metadata (header, times, sender)
  lives in the existing store. S3/MinIO can be added later behind the same interface.
  Optional second tier (`file_storage.large_files_dir`, e.g. an HDD): files with
  `plaintext_size > file_storage.large_file_threshold_mb` (200) are stored under
  `<large_files_dir>/<ns>/<file_id>` with their temp area `<large_files_dir>/.tmp/` (same
  filesystem, so commit is an atomic link). The tier is recorded in the file metadata; reads,
  deletes and startup cleanup look at both tiers. Clients cannot observe the tier.
* **Limits (config).** `limits.max_file_mb` (100), `limits.file_ttl_hours` (168),
  `limits.files_quota_mb` (2048 per namespace); `file_storage.{large_files_dir,
  large_file_threshold_mb (200), min_free_disk_mb (2048)}`. Sizes are u64 end to end (4 GiB
  files = 4096 chunks of 1 MiB). Max gRPC message size is unchanged (chunks
  ≤ 1 MiB + 16).
* **Epochs.** Files stay readable after rotation with their upload epoch's key; see §5
  "Old epochs still in use".
