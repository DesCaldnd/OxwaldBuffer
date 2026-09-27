#!/usr/bin/env bash
# Docker smoke test (README §10.3 item 4). Linux CI; needs docker compose v2, go, jq.
#
#   integration/docker/smoke.sh
#
# 1. test config: "family" with a plaintext password, "work" with a password_hash
# 2. docker compose up -d --wait  → healthcheck green
# 3. Go client (TestDockerSmoke) logs into both namespaces, push + fetch
# 4. config.json: no plaintext left, owner and mode unchanged
# 5. new namespace appended to config.json is served without a restart
# 6. docker compose down && up: same certificate, JWT key and data (volume)
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
PROJECT=buffer-smoke
PORT=7443
PW_FAMILY="smoke-family-passphrase-Hq7v"
PW_WORK="smoke-work-passphrase-Tz3k"
PW_ADDED="smoke-added-passphrase-Wm9d"

WORK=$(mktemp -d)
export SMOKE_CONFIG_DIR="$WORK/config"
CONFIG="$SMOKE_CONFIG_DIR/config.json"
STATE="$WORK/state.json"
BIN="$WORK/buffer-server"
mkdir -p "$SMOKE_CONFIG_DIR"

compose() {
  docker compose -p "$PROJECT" -f "$ROOT/docker-compose.yml" -f "$ROOT/integration/docker/compose.smoke.yml" "$@"
}

cleanup() {
  status=$?
  if [ "$status" -ne 0 ]; then
    echo "--- server logs ---"
    compose logs --no-color || true
  fi
  compose down -v --remove-orphans >/dev/null 2>&1 || true
  rm -rf "$WORK"
  exit "$status"
}
trap cleanup EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
step() { echo "=== $*"; }

# stat: owner uid:gid and octal mode (GNU and BSD).
file_meta() { stat -c '%u:%g %a' "$1" 2>/dev/null || stat -f '%u:%g %Lp' "$1"; }

fingerprint() {
  # Banner: "Отпечаток сертификата SHA-256:" followed by the grouped hex line.
  local logs
  logs=$(compose logs --no-color --no-log-prefix buffer)
  grep -A1 'SHA-256:' <<<"$logs" | tail -n1 | tr -d ' \r'
}

run_client() { # phase, namespaces
  (cd "$ROOT/integration/go" &&
    BUFFER_SERVER_BIN="$BIN" BUFFER_SMOKE_ADDR="127.0.0.1:$PORT" BUFFER_SMOKE_FP="$FP" \
      BUFFER_SMOKE_PHASE="$1" BUFFER_SMOKE_NS="$2" BUFFER_SMOKE_STATE="$STATE" \
      go test -count=1 -timeout 180s -run '^TestDockerSmoke$' -v ./...)
}

step "build host binary (hash-password)"
(cd "$ROOT/server" && go build -o "$BIN" ./cmd/buffer-server)
HASH_WORK=$(printf '%s\n' "$PW_WORK" | "$BIN" hash-password --stdin --memory-kib 19456 --iterations 2 2>/dev/null)

step "write test config"
jq -n --arg pf "$PW_FAMILY" --arg hw "$HASH_WORK" '{
  listen: ":7443",
  public_address: "localhost:7443",
  limits: {login_attempts_per_minute: 100},
  namespaces: [
    {name: "family", password: $pf, argon2: {memory_kib: 19456, iterations: 2, parallelism: 1}},
    {name: "work", password_hash: $hw}
  ]
}' >"$CONFIG"
chmod 0640 "$CONFIG"
META_BEFORE=$(file_meta "$CONFIG")

step "docker compose up --wait"
compose build
compose up -d --wait --wait-timeout 120
FP=$(fingerprint)
[ ${#FP} -eq 64 ] || fail "could not read the certificate fingerprint from the logs (got '$FP')"
echo "fingerprint $FP"

step "client: login to both namespaces, push/fetch"
run_client initial "family=$PW_FAMILY,work=$PW_WORK"

step "config.json rewritten without plaintext, owner/mode kept"
grep -q "$PW_FAMILY" "$CONFIG" && fail "plaintext password still in config.json"
grep -q '"password"' "$CONFIG" && fail "\"password\" key still in config.json"
[ "$(jq -r '.namespaces[0].password_hash' "$CONFIG")" != null ] || fail "family has no password_hash"
[ "$(jq -r '.namespaces[1].password_hash' "$CONFIG")" = "$HASH_WORK" ] || fail "work hash changed"
META_AFTER=$(file_meta "$CONFIG")
[ "$META_BEFORE" = "$META_AFTER" ] || fail "config owner/mode changed: $META_BEFORE -> $META_AFTER"

step "add a namespace on the fly"
jq --arg pa "$PW_ADDED" '.namespaces += [{name: "added", password: $pa, argon2: {memory_kib: 19456, iterations: 2, parallelism: 1}}]' \
  "$CONFIG" >"$WORK/config.new"
cat "$WORK/config.new" >"$CONFIG" # in place: same inode, owner and mode
# (logs are captured first: grep -q would SIGPIPE the producer under pipefail)
added_seen() { grep -qF 'namespace \"added\"' <<<"$(compose logs --no-color --no-log-prefix buffer)"; }
for _ in $(seq 1 30); do
  added_seen && break
  sleep 1
done
added_seen || fail "new namespace not picked up"
run_client added "added=$PW_ADDED"
grep -q "$PW_ADDED" "$CONFIG" && fail "plaintext password of the added namespace still in config.json"
[ "$(file_meta "$CONFIG")" = "$META_BEFORE" ] || fail "config owner/mode changed after reload"

step "no plaintext in the logs"
LOGS=$(compose logs --no-color --no-log-prefix buffer)
for secret in "$PW_FAMILY" "$PW_WORK" "$PW_ADDED" "docker smoke"; do
  if grep -qF "$secret" <<<"$LOGS"; then fail "'$secret' found in server logs"; fi
done

step "docker compose down && up: keys, certificate and data persist"
compose down
compose up -d --wait --wait-timeout 120
FP2=$(fingerprint)
[ "$FP" = "$FP2" ] || fail "certificate fingerprint changed: $FP -> $FP2"
run_client restarted "family=$PW_FAMILY,work=$PW_WORK,added=$PW_ADDED"

step "healthcheck command"
HC=$(compose exec -T buffer /buffer-server healthcheck)
grep -q SERVING <<<"$HC" || fail "healthcheck: $HC"

echo "docker smoke: OK"
