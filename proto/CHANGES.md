# Contract change log (`buffer.v1`)

The contract (`proto/buffer/v1/*.proto`, `spec/crypto.md`, `testvectors/`) is **frozen** as
`contract-v1`. Server and client agents MUST NOT edit these files directly.

## Rule

1. To request a change, append a proposal below: date, author (agent), motivation, exact diff
   (fields/RPCs/spec text), compatibility impact (wire-compatible? `buf breaking` clean?).
2. The coordinator/Proto agent accepts or rejects it, applies it, regenerates
   (`make proto`, `make vectors`), and records the decision here.
3. Only additive, wire-compatible changes are allowed within v1 (new fields/RPCs/enum values;
   never renumber, rename or change field types).

## Proposals

_(none)_

## Log

- contract-v1 — initial frozen contract (Stage 1).

### Proposal 1 — 2026-09-25, Server agent: `ERROR_REASON_SLOW_CONSUMER`

* **Motivation.** The server closes a `Subscribe` stream whose send buffer overflows (client not
  reading fast enough). No existing reason fits; the server currently uses
  `UNAVAILABLE / ERROR_REASON_SERVER_SHUTTING_DOWN` (message "subscriber too slow"), because the
  required client reaction is identical: reconnect with backoff and resume.
* **Diff.** `errors.proto`: add `ERROR_REASON_SLOW_CONSUMER = 82; // [UNAVAILABLE] event stream
  closed because the client did not keep up; reconnect with backoff and resume.`
* **Compatibility.** Additive enum value, wire-compatible; clients map unknown reasons by code.

### Proposal 2 — 2026-09-25, Server agent: document the `fam` JWT claim (informative)

* **Motivation.** Access tokens must become invalid when their refresh family is revoked
  (Logout, re-login SUPERSEDED, reuse), CONTRACT.md §2 "token family not revoked". The server
  therefore adds a private claim `fam` (refresh family id, hex) to the access JWT.
* **Diff.** spec/crypto.md §10: claims list gains "`fam` = refresh family id (server-internal)".
* **Compatibility.** None: clients treat the token as opaque.

### Proposal 3 — 2026-09-27, Contract agent (user request): files feed — **accepted, contract v1.1**

* **Motivation.** Users share files (file picker, mobile share sheet «Поделиться», desktop
  drag & drop) into a per-namespace encrypted feed, separate from the clip history; TTL 7 days,
  size/quota limits, download with resume.
* **Diff (all additive).**
  * New `files.proto`: `FileService {Upload(stream UploadRequest) → UploadResponse; ListFiles;
    Download(DownloadRequest{file_id, from_chunk}) → stream DownloadResponse; DeleteFile}`,
    messages `FileHeader` (incl. `meta_nonce`, `encrypted_meta`), `FileInfo`
    (`received_at`, `expires_at`, sender name/platform, `ciphertext_size`), request/response
    types. Reuses `EncryptedChunk` from `clips.proto`.
  * `events.proto`: `Event.file_added = 22` (`FileAdded{FileInfo}`), `Event.file_deleted = 23`
    (`FileDeleted{file_id, reason, deleted_by_device_id}`), enum `FileDeletedReason`
    {`USER`, `TTL`, `NAMESPACE_REMOVED`}.
  * `errors.proto`: `FILE_TOO_LARGE = 33` (`max_bytes`), `FILES_QUOTA_EXCEEDED = 34`
    (`quota_bytes`, `used_bytes`), `FILE_ALREADY_EXISTS = 47`, `FILE_NOT_FOUND = 53`,
    `INVALID_FILE_HEADER = 69`, `INVALID_FILE_META = 70`.
  * `common.proto` `ServerLimits`: `max_file_bytes = 10`, `file_ttl_seconds = 11`,
    `files_quota_bytes = 12` (0 = files unsupported).
  * `spec/crypto.md` §13 (canonical file header with label `buffer/v1/file`, encrypted meta
    `lp(name) ‖ lp(mime) ‖ u64(mtime_ms)` with AAD `aad_base ‖ lp("meta")`, streaming
    decrypt + resume, filename sanitization); CONTRACT.md §11; `testvectors/file.json`;
    reference `server/pkg/e2e/file.go`, `filename.go`.
  * Config: `limits.max_file_mb` (100), `limits.file_ttl_hours` (168), `limits.files_quota_mb`
    (2048) — parsed by `server/internal/config` and enforced by FileService (`server/internal/service/files.go`).
* **Compatibility.** Wire-compatible: new file/service/fields/enum values only; no renumbering.
  Old clients ignore the new events (Dart switches over `Event_Payload` must handle the new
  cases — `sync_engine.dart` updated). Old servers report `max_file_bytes = 0`.
  `ERROR_REASON_FILE_ALREADY_EXISTS` added beyond the original request (duplicate `file_id`).
* **Decision.** Accepted; `make proto` and `make vectors` regenerated.

### Proposal 4 — 2026-09-27, Server agent (user request): `ERROR_REASON_STORAGE_FULL` — **accepted**

* **Motivation.** Files up to 4 GiB are stored on server disks with limited free space
  (small SSD tier + HDD tier for large files). An upload that fits the namespace quota may
  still not fit the disk; `FILES_QUOTA_EXCEEDED` would mislead the user ("delete your files").
* **Diff.** `errors.proto`: add `ERROR_REASON_STORAGE_FULL = 35; // [RESOURCE_EXHAUSTED]`
  (no metadata). CONTRACT.md §3 table and §11 "Upload"/"Storage" updated. Server: rejected at
  header time after the quota check when free space < size + `file_storage.min_free_disk_mb`
  + in-flight uploads of that disk, or on ENOSPC while writing (temp blob deleted, reservation
  released).
* **Compatibility.** Additive enum value, wire-compatible; old clients see an unknown reason
  with code `RESOURCE_EXHAUSTED` and show a generic "server storage full / try later" error.
* **Decision.** Accepted (small addition); `make proto` regenerated.

### Proposal 5 — 2026-09-28, Contract agent (user request): contract v1.2 — **accepted**

* **Motivation.** Next feature batch: pinned clips, sensitive/self-destructing clips, per-device
  signatures, hidden metadata (opaque clips), rich text (HTML/Markdown), scheduled key rotation
  with epoch GC, per-namespace config overrides, resumable file uploads.
* **Diff (all additive).**
  * `common.proto`: `ClipKind.CLIP_KIND_OPAQUE = 3`; `DeviceInfo.signing_public_key = 13`,
    `signing_key_proof = 14`; `ServerLimits.max_pinned = 13`, `upload_resume_seconds = 14`;
    new `NamespaceOptions{hide_metadata = 1, key_rotation_days = 2}`.
  * `auth.proto`: `GetNamespaceParamsResponse.contract_revision = 5`;
    `LoginRequest.signing_public_key = 10`, `signing_key_proof = 11`;
    `LoginResponse.options = 9`, `min_live_epoch = 10`, `contract_revision = 11`.
  * `clips.proto`: `ClipService.PinClip(PinClipRequest{clip_id, pinned}) → PinClipResponse{clip}`;
    `ClipHeader.sensitive_ttl_seconds = 11`; `ContentSignature{signature = 1}`;
    `ClipInfo.pinned = 6, pinned_at = 7, pinned_by_device_id = 8, expires_at = 9, signed = 10`;
    `PushRequest.signature = 3`; `FetchRequest.include_signature = 2`;
    `FetchResponse.signature = 3`.
  * `files.proto`: `FileService.GetUploadStatus(GetUploadStatusRequest{file_id}) →
    GetUploadStatusResponse{state, header, next_chunk, expires_at, file}`, enum `UploadState`;
    `UploadRequest.resume = 3` (`UploadResume{file_id, from_chunk}`), `UploadRequest.signature = 4`;
    `FileInfo.signed = 7`; `DownloadRequest.include_signature = 3`; `DownloadResponse.signature = 3`.
  * `keys.proto`: `KeyService.RegisterSigningKey`, `KeyService.ListEpochs`;
    `EpochReason.EPOCH_REASON_SCHEDULED = 5`; `ListDevicesResponse.min_live_epoch = 5`.
  * `events.proto`: `Event.clip_pinned = 24`, `min_live_epoch_changed = 25`,
    `namespace_settings_changed = 26`; `Welcome.min_live_epoch = 7`, `options = 8`, `limits = 9`;
    `ClipDeletedReason.CLIP_DELETED_REASON_SENSITIVE_EXPIRED = 4`.
  * `errors.proto`: `TOO_MANY_PINNED = 36`, `OPAQUE_REQUIRED = 48`, `UPLOAD_OFFSET_MISMATCH = 49`,
    `UPLOAD_NOT_FOUND = 54`, `INVALID_SIGNATURE = 71`.
  * spec/crypto.md §8.2 (sensitive extension of the canonical header), §8.5 (text mimes), §13.8
    (resume nonce safety), §14 (opaque envelope + Padmé), §15 (signing key proof, signatures),
    §16 (scheduled rotation, `min_live_epoch`); CONTRACT.md §12–§13; README; config schema
    (`limits.max_pinned`, `limits.upload_resume_hours`, `namespaces[].limits/hide_metadata/
    key_rotation_days`). Vectors `clip_sensitive.json`, `signing_key_proof.json`,
    `clip_signature.json`, `file_signature.json`, `opaque.json`; reference
    `server/pkg/e2e/{clip,signing,opaque}.go`.
* **Compatibility.** Wire-compatible, `protocol_version` stays 1; `contract_revision = 2`
  advertises v1.2. v1/v1.1 clips and files encode byte-identically (existing vectors unchanged).
  Signature trailers are only sent to clients that request them. Old clients cannot read
  sensitive/opaque/HTML/Markdown clips (documented sender rule, CONTRACT.md §13.5). Existing
  namespaces keep their behaviour (all new settings default to off/inherit).
* **Decision.** Accepted; `make proto` and `make vectors` regenerated; e2e whitelist
  (`ValidateKindMime`) already accepts the new text mimes. Server/client implementation follows.

### Proposal 6 — 2026-10-13, Contract agent (user request): client telemetry — **accepted**

* **Motivation.** The operator wants to see which app versions and platforms are in use, how
  reliable and fast pushes/pulls/transfers are from the client's point of view (including
  failures the server never sees), and crash/error reports — through the user's own Buffer
  server, without third-party services. Clients enable it by default (user toggle).
* **Diff (all additive).** New `telemetry.proto`: `TelemetryService.Report(ReportRequest) →
  ReportResponse{disabled, next_report_seconds}`; `ReportRequest{client = 1 (ClientInfo{platform,
  os_version, app_version, core_version, device_model, build_mode}), counters = 2
  (CounterValue{name, reason, value}), histograms = 3 (HistogramValue{name, bucket_counts,
  sum_seconds}), errors = 4 (ErrorReport{kind, type, message, stack_trace, occurred_at,
  app_version, count, fingerprint, fatal})}`; enum `ErrorKind`. Fixed histogram buckets, limits
  (64 counters, 16 histograms, 20 errors, 512 KiB, 6 reports/min/device) and redaction rules
  documented in the proto and CONTRACT.md §15; config section `telemetry` (`enabled`,
  `loki_url`, `loki_tenant`).
* **Compatibility.** New service only; no existing message changes. `contract_revision` stays 2
  (optional service, detected by calling it): older servers answer `UNIMPLEMENTED` and clients
  stop reporting for the session. Unknown metric names/reasons are ignored by the server, so
  newer clients keep working with older servers.
* **Decision.** Accepted; `make proto` regenerated. Server: `internal/telemetry`
  (`buffer_client_*` metrics, Loki forwarding); monitoring profile gains Loki and the "Buffer
  clients" dashboard.
* **Amendment (1.6.0 integration review, comments only).** Counter `bt_delivery` (ok|failed,
  per carrier like `lan_delivery`, which now counts only local-network deliveries);
  `bucket_counts` each ≤ 1 000 000 and `sum_seconds` ≤ 10⁷ × observations (the server rejects
  values that could wrap or overflow its aggregates). The LAN session handshake over Bluetooth
  seals its hellos (spec/bt.md §5; `lan.proto` messages unchanged).

## Log (continued)

- contract-v1.1 — 2026-09-27: files feed (Proposal 3).
- contract-v1.1 — 2026-09-27: `ERROR_REASON_STORAGE_FULL = 35` (Proposal 4).
- contract-v1.2 — 2026-09-28: pinning, sensitive/opaque/signed clips, rich text, scheduled rotation, per-namespace settings, resumable uploads (Proposal 5).
- contract-v1.2 — 2026-10-13: optional `TelemetryService` (client metrics and error reports), `contract_revision` unchanged (Proposal 6).
