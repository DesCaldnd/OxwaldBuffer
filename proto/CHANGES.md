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

## Log (continued)

- contract-v1.1 — 2026-09-27: files feed (Proposal 3).
- contract-v1.1 — 2026-09-27: `ERROR_REASON_STORAGE_FULL = 35` (Proposal 4).
