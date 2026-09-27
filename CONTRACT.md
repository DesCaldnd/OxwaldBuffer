# Buffer contract v1 — summary for server and client agents

Normative sources: `proto/buffer/v1/*.proto` (every field is documented there),
`spec/crypto.md`, `testvectors/*.json`. This file summarizes semantics that span several RPCs.
Contract is **frozen**: changes only via a proposal in `proto/CHANGES.md`.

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
| RESOURCE_EXHAUSTED | RATE_LIMITED (`retry_after_seconds`), CLIP_TOO_LARGE (`max_bytes`, `kind`), TOO_MANY_DEVICES (`max_devices`) |
| FAILED_PRECONDITION | STALE_EPOCH (`current_epoch`), NO_EPOCH, EPOCH_NOT_NEXT (`current_epoch`), UNSUPPORTED_PROTOCOL_VERSION (`server_protocol_version`) |
| ALREADY_EXISTS | EPOCH_ALREADY_EXISTS (`current_epoch`), DEVICE_ID_CONFLICT, CLIP_ALREADY_EXISTS |
| NOT_FOUND | CLIP_NOT_FOUND, DEVICE_NOT_FOUND, EPOCH_NOT_FOUND |
| INVALID_ARGUMENT | MALFORMED_REQUEST (`field`), INVALID_NAMESPACE_NAME, INVALID_ID, INVALID_KEY_MATERIAL, INVALID_DISPLAY_NAME, INVALID_CLIP_HEADER, INVALID_CHUNK_SEQUENCE, INVALID_ENVELOPE, CANNOT_REVOKE_SELF |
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
  kind/mime pair, `1 ≤ plaintext_size ≤ limit(kind)`, `1 ≤ chunk_size ≤ 1 MiB`, chunk_count
  formula, nonce_prefix 8 bytes, UUIDv7 ids; then chunks strictly in order with exact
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
  resyncs (`ListHistory`, `ListDevices`, `GetEnvelopes`). Handlers must be idempotent.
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
* IDs: canonical lowercase UUIDv7 `^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$`.
* Display name: trimmed, 1–64 code points, no Cc characters.
* Key material: auth_secret, public_key, device_proof = 32 bytes; envelope salt 32 / nonce 12 /
  ciphertext 48.

## 10. Rate limits (defaults)

Login: `limits.login_attempts_per_minute` (5) per IP and per namespace, exponential delay on
failures, `RATE_LIMITED` with `retry_after_seconds`. `GetNamespaceParams`: 60/min per IP.
`RequestKey`: 6/min per device.
