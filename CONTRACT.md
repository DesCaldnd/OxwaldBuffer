# Buffer contract v1 — summary for server and client agents

Normative sources: `proto/buffer/v1/*.proto` (every field is documented there),
`spec/crypto.md`, `testvectors/*.json`. This file summarizes semantics that span several RPCs.
Contract is **frozen**: changes only via a proposal in `proto/CHANGES.md`. Current revision:
**contract v1.2** (v1 + files feed §11 (v1.1) + pinning, sensitive/opaque/signed clips, rich
text, scheduled key rotation, per-namespace settings, resumable uploads §12–§13 (v1.2); all
additive and wire-compatible, `protocol_version` stays 1). The optional `TelemetryService`
(§15, servers from release 1.6.0) is an additive service outside the revision scheme:
`contract_revision` stays 2 and clients detect it by calling it (`UNIMPLEMENTED` on older servers).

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
| `ClipService.PinClip` | bearer | (v1.2) pin/unpin a clip for everyone (§13.1) |
| `KeyService.RegisterSigningKey` | bearer | (v1.2) register/replace the caller's Ed25519 signing key (§13.3) |
| `KeyService.ListEpochs` | bearer | (v1.2) epoch metadata + `min_live_epoch` (§13.6) |
| `FileService.GetUploadStatus` | bearer | (v1.2) state of the caller's interrupted upload (§13.8) |
| `EventService.Subscribe` | bearer | long-lived event stream |
| `TelemetryService.Report` | bearer | (1.6) client metrics and error reports (§15, optional) |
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
| RESOURCE_EXHAUSTED | RATE_LIMITED (`retry_after_seconds`), CLIP_TOO_LARGE (`max_bytes`, `kind`), TOO_MANY_DEVICES (`max_devices`), FILE_TOO_LARGE (`max_bytes`), FILES_QUOTA_EXCEEDED (`quota_bytes`, `used_bytes`), STORAGE_FULL, TOO_MANY_PINNED (`max_pinned`, v1.2) |
| FAILED_PRECONDITION | STALE_EPOCH (`current_epoch`), NO_EPOCH, EPOCH_NOT_NEXT (`current_epoch`), UNSUPPORTED_PROTOCOL_VERSION (`server_protocol_version`), OPAQUE_REQUIRED (v1.2), UPLOAD_OFFSET_MISMATCH (`next_chunk`, v1.2) |
| ALREADY_EXISTS | EPOCH_ALREADY_EXISTS (`current_epoch`), DEVICE_ID_CONFLICT, CLIP_ALREADY_EXISTS, FILE_ALREADY_EXISTS |
| NOT_FOUND | CLIP_NOT_FOUND, DEVICE_NOT_FOUND, EPOCH_NOT_FOUND, FILE_NOT_FOUND, UPLOAD_NOT_FOUND (v1.2) |
| INVALID_ARGUMENT | MALFORMED_REQUEST (`field`), INVALID_NAMESPACE_NAME, INVALID_ID, INVALID_KEY_MATERIAL, INVALID_DISPLAY_NAME, INVALID_CLIP_HEADER, INVALID_CHUNK_SEQUENCE, INVALID_ENVELOPE, CANNOT_REVOKE_SELF, INVALID_FILE_HEADER (`field`), INVALID_FILE_META (`field`), INVALID_SIGNATURE (`field`, v1.2) |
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
`RequestKey`: 6/min per device. `TelemetryService.Report`: 6/min per device (§15).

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
  and releases the reservation; nothing becomes visible. **No upload resume in v1.1**: clients
  retry from scratch with a new `file_id` and fresh nonces. (v1.2 adds resume, §13.8; a partial
  upload is still never listed.)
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
  `from_chunk` after transport errors (spec §13.5; v1.2: `include_signature` adds the
  signature trailer after the last chunk, §13.3). The server must not buffer whole files in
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

## 12. Contract v1.2 — capabilities and compatibility

* **Capability.** `GetNamespaceParamsResponse.contract_revision` (5) and
  `LoginResponse.contract_revision` (11) are `2` on a v1.2 server (0 on older servers, where the
  fields/RPCs below are unknown / `UNIMPLEMENTED`). Clients MUST NOT use any v1.2 feature (new
  fields, RPCs, trailers, kinds, mimes) against a server reporting < 2. Individual features are
  further gated by `ServerLimits.max_pinned > 0` (pinning) and
  `ServerLimits.upload_resume_seconds > 0` (resumable uploads).
* **Wire compatibility.** New proto fields and events are ignored by decoders that do not know
  them (Dart: `Event_Payload.notSet`); signature trailers are only sent on request
  (`include_signature`); v1/v1.1 clips/files are encoded byte-identically. Clients ≤ 1.3.0 are
  no longer in use: every client reads sensitive, OPAQUE and HTML/Markdown clips (§13.5).
* **Existing namespaces are unchanged**: every new per-namespace setting defaults to the old
  behaviour (`hide_metadata = false`, `key_rotation_days = 0`, per-namespace `limits` inherit the
  global ones). New global limits (`max_pinned`, `upload_resume_hours`) only add capabilities.
* **Settings updates.** `Welcome` carries the current `min_live_epoch` (7), `options` (8) and
  `limits` (9); a config reload that changes a namespace's effective limits/options emits
  `NamespaceSettingsChanged{limits, options}` (event 26) to all its devices. Clients replace
  their cached `ServerLimits`/`NamespaceOptions` with these values (absent = keep the Login ones).

## 13. Contract v1.2 — features

Crypto details: spec/crypto.md §8.2 (extension), §8.5, §13.8, §14–§16. Vectors:
`clip_sensitive.json`, `signing_key_proof.json`, `clip_signature.json`, `file_signature.json`,
`opaque.json`. Go reference: `server/pkg/e2e/{clip,signing,opaque}.go`.

### 13.1 Pinned clips

* `ClipService.PinClip{clip_id, pinned}` → `PinClipResponse{clip}`; any member; idempotent
  (no event if unchanged). Emits `ClipPinned{clip_id, pinned, by_device_id, clip}` (event 24) to
  all devices.
* Server-managed state, **not** part of the AAD: `ClipInfo.pinned` (6), `pinned_at` (7),
  `pinned_by_device_id` (8) in `ListHistory`, `Fetch`, `Push` response and events.
* Pinned clips are exempt from `history_size` eviction and from the clip TTL. History =
  all pinned clips + up to `history_size` unpinned clips; `ListHistory` returns them newest
  (`received_at`) first; `limit` caps the total; "latest" (`Fetch` with empty id) is still the
  newest by `received_at`. On unpin, the clip again counts towards `history_size` (eviction runs
  immediately, possibly deleting it with `EVICTED`) and towards the TTL (deleted by the next
  janitor run if already older, reason `EXPIRED`).
* A sensitive clip's expiry (§13.2) applies even when pinned.
* Limit `limits.max_pinned` (default 50, `ServerLimits.max_pinned`); pinning one more →
  `RESOURCE_EXHAUSTED / TOO_MANY_PINNED` (`max_pinned`). Lowering the limit never unpins.
  Unknown clip → `CLIP_NOT_FOUND`.
* `ClipInfo.expires_at` (9): server-computed scheduled deletion (earlier of the TTL — none while
  pinned — and the sensitive expiry); absent = none.

### 13.2 Sensitive / self-destructing clips

* Sender sets `ClipHeader.sensitive_ttl_seconds` (11) ∈ [10, 86400] (0 = normal); it is
  authenticated (canonical header extension, spec §8.2). Server validation:
  `INVALID_CLIP_HEADER` (`field = "sensitive_ttl_seconds"`) outside the range.
* Server deletes the clip at `received_at + sensitive_ttl_seconds` (janitor ≤ 1 min period;
  expired clips are already invisible to `ListHistory`/`Fetch`) and emits
  `ClipDeleted{reason = CLIP_DELETED_REASON_SENSITIVE_EXPIRED (4)}`; `ClipInfo.expires_at`
  reflects it. It still counts for `history_size` eviction like any unpinned clip.
* Receivers (client behaviour): mark the system clipboard entry as sensitive where supported
  (Android `ClipDescription.EXTRA_IS_SENSITIVE`, macOS `org.nspasteboard.ConcealedType`, Windows
  `ExcludeClipboardContentFromMonitorProcessing` / `CanIncludeInClipboardHistory = 0`); never
  write the plaintext to disk caches; hide the content in notifications and history previews
  ("••••" until tapped); clear the system clipboard after
  `min(expires_at − now, local "clear sensitive after N s" setting, default 60 s)` if it still
  holds this content; drop the local copy at `expires_at` or on `ClipDeleted`. `expires_at` and
  `received_at` are not authenticated: receivers use
  `min(expires_at, received_at + ttl, created_at + ttl + 5 min)` (the TTL and `created_at` are
  authenticated) so a server cannot extend a secret's local lifetime. Senders offer
  "Send as sensitive" with a TTL picker; clients MAY auto-mark content the OS already flags as
  sensitive (password managers).

### 13.3 Signatures (Ed25519)

* Devices register an Ed25519 signing key: `LoginRequest.signing_public_key` (10) +
  `signing_key_proof` (11) (both empty or both 32 bytes, else `INVALID_KEY_MATERIAL` with
  `field`), or `KeyService.RegisterSigningKey{signing_public_key, signing_key_proof}` →
  `{device}` for devices already logged in (emits `DeviceUpdated`). Re-login with empty fields
  keeps the stored key; with values it replaces key and proof (`DeviceUpdated` if changed).
  Published as `DeviceInfo.signing_public_key` (13), `signing_key_proof` (14). The server cannot
  verify the proof. After a password change the stored proof is stale until re-login (clients
  re-send key + fresh proof on every login).
* Upload: after the chunk with `is_last`, the client MAY send one `PushRequest.signature` (3) /
  `UploadRequest.signature` (4) = `ContentSignature{signature}` (64 bytes). A trailer at any
  other position or a second one → `INVALID_CHUNK_SEQUENCE`; wrong length →
  `INVALID_SIGNATURE` (`field = "signature"`). The server stores it verbatim (verification not
  required) and sets `ClipInfo.signed` (10) / `FileInfo.signed` (7).
* Download: `FetchRequest.include_signature` (2) / `DownloadRequest.include_signature` (3) =
  true → the server sends `FetchResponse.signature` / `DownloadResponse.signature` (3) after the
  last chunk if one is stored. Old clients never set it and never see the trailer.
* Receiver states verified / unverified / missing / invalid: spec §15.4. UI: verified = normal
  (optional badge); unverified (sender without a signing key) = neutral hint "не подтверждено
  подписью"; missing (no trailer from a device known to have a verified signing key) and
  invalid = warning, no auto-copy. A namespace once seen at `contract_revision ≥ 2` stays
  "v1.2-seen" on the client: a later lower revision is a suspicious downgrade (warning; clients
  keep requesting `include_signature`).

### 13.4 Hidden metadata (opaque clips)

* `ClipKind.CLIP_KIND_OPAQUE = 3`, `mime = "application/octet-stream"`; plaintext = padded inner
  envelope (spec §14); `plaintext_size` = padded size.
* Server: kind/mime whitelist extended; size limit for OPAQUE = `max_clip_bytes` (image limit;
  `CLIP_TOO_LARGE` with `kind = "opaque"`).
* `NamespaceOptions.hide_metadata` (1) (in `LoginResponse.options` (9), `Welcome.options` (8),
  `NamespaceSettingsChanged`): when true, the server rejects TEXT/IMAGE pushes with
  `FAILED_PRECONDITION / OPAQUE_REQUIRED` and clients MUST push OPAQUE. Enabling it makes
  clients ≤ 1.3 unable to read new clips (operator decision; README §6.1).

### 13.5 Rich text

* TEXT mimes: `text/plain; charset=utf-8` (v1), `text/html; charset=utf-8`,
  `text/markdown; charset=utf-8` (v1.2; exact strings). Server whitelist updated
  (`e2e.ValidateKindMime`, already effective in `push_validate.go`).
* Senders: every client supports HTML/Markdown and sensitive clips, so they are pushed as such
  on a v1.2 server regardless of the devices' `client_version` (no downgrade). Against a
  pre-v1.2 server (§12) push `text/plain` (the plain-text flavour of the clipboard; for Markdown
  the source) and a normal (non-sensitive) clip, or ask the user. An HTML clip over the text
  size limit MAY be sent as its plain-text flavour. OPAQUE is governed by `hide_metadata` alone.
* Receivers: default view shows the source as plain text; a toggle at the top renders it
  (HTML sanitized: no scripts/iframes/forms/remote loads; Markdown via CommonMark, links open
  only after tap). Copying to the system clipboard writes HTML as the HTML flavour plus a
  plain-text flavour (tags stripped); Markdown as plain text.

### 13.6 Scheduled key rotation and old epochs

* `NamespaceOptions.key_rotation_days` (2) (0 = off; recommended 30). Any online device holding
  `K_ns(current)` rotates when `current_epoch_info.created_at` (`ListDevices`, `EpochRotated`,
  `ListEpochs`) is older than the period: random 0–60 s delay, re-check, then
  `CreateEpoch(current+1, EPOCH_REASON_SCHEDULED (5))` with envelopes for all verifiable
  devices. Checked after every `Welcome`, on `NamespaceSettingsChanged`, and hourly while online.
* `KeyService.ListEpochs{}` → `{epochs (ascending EpochInfo), current_epoch, min_live_epoch}`.
* `min_live_epoch` = oldest epoch referenced by a live clip (incl. pinned) or committed live
  file; `current_epoch` if none; 0 without epochs; never decreases. Exposed in `LoginResponse`
  (10), `ListDevicesResponse` (5), `Welcome` (7), `ListEpochs` (3); every increase emits
  `MinLiveEpochChanged{min_live_epoch}` (event 25) to all devices (re-evaluated after each
  deletion/eviction/expiry and after `CreateEpoch`).
* Clients MAY delete stored `K_ns(e)` for `e < min_live_epoch`. The server garbage-collects
  envelopes with `epoch < min_live_epoch` (at the latest in the next janitor run) and answers
  `RequestKey` for such epochs with `EPOCH_NOT_FOUND`. Key holders serve old epochs only if
  `≥ min_live_epoch` (§5).

### 13.7 Per-namespace settings (config)

`namespaces[i]` may contain `limits` (any key of the global `limits` object except
`login_attempts_per_minute`, which stays global; absent keys inherit the global value),
`hide_metadata` (bool, default false) and `key_rotation_days` (0…3650, default 0). The effective
values of a namespace fill its `ServerLimits`/`NamespaceOptions` and are enforced per namespace
(clip/text/file sizes, history, TTLs, device count, files quota, `max_pinned`,
`upload_resume_hours`). New global limits: `limits.max_pinned` (default 50, 0 = pinning
disabled, max 1000), `limits.upload_resume_hours` (default 24, 0 = resume disabled, max 168).
Changes apply live (→ `NamespaceSettingsChanged`); lowering limits never deletes existing data
except through the normal eviction/TTL rules.

### 13.8 Resumable file upload

* Enabled when `ServerLimits.upload_resume_seconds > 0` (`limits.upload_resume_hours × 3600`).
* When an `Upload` stream breaks (transport error, idle 60 s, client cancel without half-close)
  after a valid header, the server truncates the temporary blob to the last complete chunk,
  records `next_chunk` durably (survives a restart; startup cleanup keeps live partials) and
  keeps the partial upload, owned by `(namespace, sender device, file_id)`, until
  `last activity + upload_resume_seconds`. Its full quota reservation stays in `used_bytes`; the
  blob stays on the tier chosen at header time. Validation errors (bad chunk, `STALE_EPOCH`,
  quota, …) still discard everything.
* `FileService.GetUploadStatus{file_id}` → `{state, header, next_chunk, expires_at, file}`:
  `UPLOAD_STATE_PARTIAL` for the caller's own partial upload; `UPLOAD_STATE_COMMITTED` (+ `file`)
  if it was committed (lost `UploadResponse`); otherwise `NOT_FOUND / UPLOAD_NOT_FOUND` (also for
  other devices' partials).
* Resume: open `Upload`, first message `UploadRequest.resume = UploadResume{file_id,
  from_chunk}` (3) with `from_chunk == next_chunk` (else `FAILED_PRECONDITION /
  UPLOAD_OFFSET_MISMATCH`, metadata `next_chunk`), then chunks `from_chunk … chunk_count−1`,
  optional signature trailer, half-close → commit exactly like a normal upload (epoch re-check:
  `STALE_EPOCH` discards the partial; disk-space and sequence rules unchanged). One active
  stream per partial upload: a concurrent second resume → `UPLOAD_OFFSET_MISMATCH`.
  Unknown/expired partial → `UPLOAD_NOT_FOUND`; already committed → `FILE_ALREADY_EXISTS`.
* Client obligations (nonce safety): spec §13.8 — persist header + per-chunk ciphertext hashes
  before sending, verify identical ciphertext before re-sending, restart with a new `file_id` and
  fresh nonces on any mismatch or when the source cannot be re-read.
* Janitor: removes partials past `expires_at` (no event), releasing the reservation; revoking the
  device, removing the namespace, or setting `upload_resume_hours` to 0 deletes its partials.

## 14. LAN peer delivery (client ⇄ client, no server change)

Details: spec/lan.md; messages: `proto/buffer/v1/lan.proto` (never sent to the server).

* Members on the same LAN find each other with AES-GCM-sealed UDP beacons (port 47390, key from
  `proof_key` + namespace) and deliver new clips over one TCP connection per clip after a mutual
  handshake (hello MACs from `proof_key`, X25519 with the registered device keys + ephemeral keys,
  key confirmation); peers must be listed, non-revoked and proof-verified.
* The clip sent is exactly the pushed one (`ClipInfo` header, chunks, signature trailer as a
  `FetchResponse` sequence), validated by the receiver like a `Fetch` result, plus: sender = peer,
  `created_at` within ±5 min, size limits. Sensitive TTL comes from the authenticated header.
* The server push of the same clip keeps its `clip_id` (also when it was queued offline); the
  server's `ALREADY_EXISTS / CLIP_ALREADY_EXISTS` for a retried push of that id means "stored".
  A clip already announced via LAN is not announced again on the server's `ClipAdded`.
* Files (same connection type, new `LanFrame` operations; old peers answer them `REJECTED`, so
  the hello version stays 1): the uploader sends `LanFileAnnounce{FileInfo}` (header incl.
  encrypted meta, no server fields) when it starts a resumable upload — receivers validate it like
  a listed file (header, meta under `K_ns`, sender = peer, `created_at` ±5 min, size) and do not
  announce the server's later `FileAdded` again. `LanFileRequest{file_id, from_chunk}` asks a peer
  for a file; it answers with a `DownloadResponse` sequence (`info`, chunks, signature) and `end`,
  or `ack` NOT_FOUND / BUSY. The holder re-encrypts its local plaintext copy with the file header
  (deterministic) and sends nothing unless the whole re-encryption's `chunks_hash` equals the
  authenticated one; the requester verifies exactly like `Download` and falls back to the server
  (resuming from verified chunks). No server change.
* Carriers: the session protocol above (handshake, encrypted frames, operations, limits) runs over
  any reliable duplex byte stream. TCP on the LAN is one carrier; Bluetooth LE (spec/bt.md) is
  another — a GATT link (write-with-response RX + notify TX characteristics) with a small
  link layer (DATA / CREDIT / CLOSE packets, credit flow control). The bytes of the session are
  identical on both, so the LAN wire format is unchanged (1.5.0 peers interoperate). BLE discovery
  advertises one 128-bit UUID `"BUFBTA" ‖ salt(4) ‖ HMAC(k_tag, window, salt, device_id)[0:6]`
  (`k_tag` from the LAN beacon key); only members can attribute it to a device.
* Routing per target device: LAN if it is reachable there, else Bluetooth for clips / files up to
  2 MiB (larger payloads never go over Bluetooth); the server push always runs in parallel and
  receivers dedupe by `clip_id` / `file_id`. File downloads: LAN peers, then Bluetooth peers
  (small files only), then the server.
* LAN discovery: directed broadcasts use each interface's real netmask (no tunnels / VPN /
  point-to-point interfaces); beacons are also sent unicast to remembered endpoints of peers that
  completed a handshake (≤ 16 per namespace, 7 days). Same beacon format.

## 15. Client telemetry (`TelemetryService`, optional)

Messages: `proto/buffer/v1/telemetry.proto` (normative). Servers from release 1.6.0; not part of
`contract_revision` (stays 2).

* **Report.** A logged-in device periodically sends `ReportRequest`: `ClientInfo` (platform,
  coarse OS version, SemVer app version, core version, coarse device model, build mode), counter
  deltas, histogram deltas (fixed buckets 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5, 10, 30, +Inf seconds;
  exactly 10 non-cumulative counts) and up to 20 error reports collected since the last
  successful report. Authenticated like every other RPC (bearer; namespace and device from the
  token). A rate-limited or failed report is retried later with the same (merged) data; one rejected as `MALFORMED_REQUEST` is dropped.
* **Limits** (`INVALID_ARGUMENT/MALFORMED_REQUEST` with `field`, e.g. `client.app_version`,
  `counters[3].value`, `errors[0].stack_trace`, `request`): serialized request ≤ 512 KiB; ≤ 64
  counters, ≤ 16 histograms, ≤ 20 errors; `platform` not UNSPECIFIED; `app_version` SemVer
  (≤ 64); `os_version` ≤ 64, `core_version` ≤ 32, `device_model` ≤ 64, `build_mode` ≤ 16
  characters; counter/histogram `name` 1–32 and `reason` 0–32 of `[a-z0-9_]`; counter value
  ≤ 1 000 000; 10 `bucket_counts`, each ≤ 1 000 000; `sum_seconds` finite, ≥ 0 and
  ≤ 10⁷ × the number of observations; error `kind` not UNSPECIFIED, `type` ≤ 128,
  `message` ≤ 1024 characters, `stack_trace` ≤ 16 KiB, `fingerprint` hex ≤ 64, error
  `app_version` SemVer or empty. **Unknown** counter/histogram names or reasons are ignored (and
  counted by the server), never rejected, so newer clients work with older servers; an unknown
  newer `ErrorKind` is accepted as "other".
* **Rate limit:** 6 reports per minute per device → `RESOURCE_EXHAUSTED/RATE_LIMITED` with
  `retry_after_seconds`.
* **Server switch:** `telemetry.enabled: false` → `ReportResponse.disabled = true`, nothing
  recorded; the client stops reporting for the session. `next_report_seconds` 0 = client default.
* **Older servers** answer `UNIMPLEMENTED`: the client silently stops reporting for the session.
  Telemetry never affects other RPCs; failures are not shown to the user.
* **Server side:** metrics are exported only aggregated (`buffer_client_*` on `/metrics`, labels
  platform, app version (capped at 32 distinct versions, at most 4 new ones per device, beyond that "other"), optional
  namespace); error reports go to the operator's Loki (`telemetry.loki_url`) or the server log,
  with the device as a keyed hash (never the device id).
* **Privacy (normative for clients).** Never sent: clip or file contents, file names, namespace
  passwords, keys, tokens, server addresses. Error messages and stack traces are redacted on the
  device before they are queued: paths reduced to basenames; URLs, e-mail addresses, long tokens
  (hex/base64-like runs) and quoted strings replaced; messages of exception types that embed their
  input (e.g. `FormatException`) dropped; message ≤ 1024 characters, stack ≤ 16 KiB with absolute
  paths reduced to basenames. User toggle "Send error reports and metrics" (default **on**); off →
  nothing is collected or sent and the pending queue is cleared.
