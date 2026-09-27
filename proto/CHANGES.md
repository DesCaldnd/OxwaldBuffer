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
