#!/usr/bin/env bash
# MinIO smoke test (README §6.1 "S3 / MinIO"). Linux CI; needs docker compose
# v2.24+, go, jq.
#
#   integration/docker/smoke_minio.sh
#
# Proves that buffer reaches MinIO over the internal docker network by its
# service name (http://minio:9000, path-style, no published MinIO port):
# 1. docker compose --profile minio up --wait (bucket created by buffer)
# 2. Go client (TestDockerSmoke, phase "files"): upload, download, broken
#    upload + resume; the objects are listed inside the minio container
# 3. buffer restart: the stored ciphertext is unchanged (phase files-restarted)
#
# SMOKE_PROJECT (default buffer-minio-smoke) and SMOKE_PORT (default 7443)
# allow running next to other compose projects.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
PROJECT=${SMOKE_PROJECT:-buffer-minio-smoke}
export SMOKE_PORT=${SMOKE_PORT:-7443}
PW_FAMILY="smoke-minio-passphrase-Jx4p"

WORK=$(mktemp -d)
export SMOKE_CONFIG_DIR="$WORK/config"
CONFIG="$SMOKE_CONFIG_DIR/config.json"
STATE="$WORK/state.json"
BIN="$WORK/buffer-server"
mkdir -p "$SMOKE_CONFIG_DIR"
export MINIO_ROOT_USER=buffer-smoke
MINIO_ROOT_PASSWORD="smoke-$(head -c 12 /dev/urandom | od -An -tx1 | tr -d ' \n')"
export MINIO_ROOT_PASSWORD
unset BUFFER_S3_ACCESS_KEY BUFFER_S3_SECRET_KEY

compose() {
  docker compose -p "$PROJECT" -f "$ROOT/docker-compose.yml" -f "$ROOT/integration/docker/compose.minio-smoke.yml" --profile minio "$@"
}

cleanup() {
  status=$?
  if [ "$status" -ne 0 ]; then
    echo "--- logs ---"
    compose logs --no-color || true
  fi
  compose down -v --remove-orphans >/dev/null 2>&1 || true
  rm -rf "$WORK"
  exit "$status"
}
trap cleanup EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
step() { echo "=== $*"; }

fingerprint() {
  local logs
  logs=$(compose logs --no-color --no-log-prefix buffer)
  grep -A1 'SHA-256:' <<<"$logs" | tail -n1 | tr -d ' \r'
}

run_client() { # phase
  (cd "$ROOT/integration/go" &&
    BUFFER_SERVER_BIN="$BIN" BUFFER_SMOKE_ADDR="127.0.0.1:$SMOKE_PORT" BUFFER_SMOKE_FP="$FP" \
      BUFFER_SMOKE_PHASE="$1" BUFFER_SMOKE_NS="family=$PW_FAMILY" BUFFER_SMOKE_STATE="$STATE" \
      go test -count=1 -timeout 180s -run '^TestDockerSmoke$' -v ./...)
}

step "build host binary"
(cd "$ROOT/server" && go build -o "$BIN" ./cmd/buffer-server)

step "write test config (S3 tier: http://minio:9000, credentials from the environment)"
jq -n --arg pf "$PW_FAMILY" --arg pa "localhost:$SMOKE_PORT" '{
  listen: ":7443",
  public_address: $pa,
  limits: {login_attempts_per_minute: 100},
  file_storage: {min_free_disk_mb: 0,
    s3: {endpoint: "http://minio:9000", bucket: "buffer", prefix: "smoke/", applies_to: "all"}},
  namespaces: [
    {name: "family", password: $pf, argon2: {memory_kib: 19456, iterations: 2, parallelism: 1}}
  ]
}' >"$CONFIG"
chmod 0640 "$CONFIG"

step "docker compose --profile minio up --wait"
compose build buffer
compose up -d --wait --wait-timeout 180
FP=$(fingerprint)
[ ${#FP} -eq 64 ] || fail "could not read the certificate fingerprint from the logs (got '$FP')"
LOGS=$(compose logs --no-color --no-log-prefix buffer)
grep -q 'S3 tier ready' <<<"$LOGS" || fail "buffer did not report the S3 tier"
grep -q 'endpoint=http://minio:9000' <<<"$LOGS" || fail "S3 endpoint is not the docker service name"
MINIO_PORTS=$(compose ps minio --format '{{.Ports}}')
if grep -q -- '->' <<<"$MINIO_PORTS"; then fail "MinIO ports are published on the host: $MINIO_PORTS"; fi

step "client: upload, download, resume through the S3 tier"
run_client files

step "objects are in the bucket (listed inside the minio container)"
mc_ls() {
  compose exec -T minio sh -c 'mc alias set smoke http://localhost:9000 "$MINIO_ROOT_USER" "$MINIO_ROOT_PASSWORD" >/dev/null && mc ls --recursive smoke/buffer/smoke/'
}
OBJS=$(mc_ls)
echo "$OBJS"
[ "$(grep -c 'family/' <<<"$OBJS")" -eq 2 ] || fail "expected 2 objects under smoke/family/"
FILE_ID=$(jq -r '."file:family"' "$STATE")
grep -q "$FILE_ID" <<<"$OBJS" || fail "object of $FILE_ID missing"

step "restart buffer: data still served from MinIO"
compose restart buffer
compose up -d --wait --wait-timeout 120
run_client files-restarted

step "no secrets in the logs"
LOGS=$(compose logs --no-color --no-log-prefix buffer)
for secret in "$PW_FAMILY" "$MINIO_ROOT_PASSWORD" "buffer-minio-smoke "; do
  if grep -qF "$secret" <<<"$LOGS"; then fail "'$secret' found in buffer logs"; fi
done

echo "minio smoke: OK"
