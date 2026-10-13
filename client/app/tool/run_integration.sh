#!/usr/bin/env bash
# Flutter integration_test against the real buffer-server (README §10.3 item 3).
#
#   client/app/tool/run_integration.sh [-d macos] [test files…] [extra flutter test args]
#
# Test files (e.g. integration_test/lan_android_test.dart) select what runs;
# default: the whole integration_test directory.
#
# The macOS app is sandboxed, so the test cannot spawn the server itself: this
# script builds and starts buffer-server (temp config + data dir, two
# namespaces with cheap Argon2), reads the connect links from its startup
# banner and passes them to the test via --dart-define. The peer device is an
# in-process buffer_core client inside the test.
set -euo pipefail

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT="$(cd "$APP_DIR/../.." && pwd)"
DEVICE="${IT_DEVICE:-macos}"
if [[ "${1:-}" == "-d" ]]; then DEVICE="$2"; shift 2; fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/buffer-it-app.XXXXXX")"
SERVER_PID=""
cleanup() {
  if [[ -n "$SERVER_PID" ]] && kill -0 "$SERVER_PID" 2>/dev/null; then
    kill "$SERVER_PID" 2>/dev/null || true
    wait "$SERVER_PID" 2>/dev/null || true
  fi
  if [[ "${KEEP_IT_LOGS:-}" == "" ]]; then rm -rf "$WORK"; else echo "logs kept in $WORK"; fi
}
trap cleanup EXIT

BIN="${BUFFER_SERVER_BIN:-}"
if [[ -z "$BIN" ]]; then
  BIN="$WORK/buffer-server"
  echo "building buffer-server…"
  (cd "$ROOT/server" && go build -o "$BIN" ./cmd/buffer-server)
fi

PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()')"
PW_FAMILY="family-app-it-passphrase-5Hc2"
PW_WORK="work-app-it-passphrase-9Wd6"
PW_LAN="lan-app-it-passphrase-3Kq8"
mkdir -p "$WORK/config"
cat >"$WORK/config/config.json" <<EOF
{
  "listen": "127.0.0.1:$PORT",
  "public_address": "127.0.0.1:$PORT",
  "limits": {"login_attempts_per_minute": 1000, "max_devices_per_namespace": 50},
  "log": {"level": "debug"},
  "namespaces": [
    {"name": "family", "password": "$PW_FAMILY", "argon2": {"memory_kib": 64, "iterations": 1, "parallelism": 1}},
    {"name": "work", "password": "$PW_WORK", "argon2": {"memory_kib": 64, "iterations": 1, "parallelism": 1}},
    {"name": "lan", "password": "$PW_LAN", "argon2": {"memory_kib": 64, "iterations": 1, "parallelism": 1}}
  ]
}
EOF

"$BIN" serve --config "$WORK/config/config.json" --data-dir "$WORK/data" >"$WORK/server.log" 2>&1 &
SERVER_PID=$!

link_for() { grep -oE "buffer://[0-9a-z.:-]+/$1#fp=[0-9A-Fa-f]{64}" "$WORK/server.log" | head -1; }
for _ in $(seq 1 300); do
  if ! kill -0 "$SERVER_PID" 2>/dev/null; then
    echo "buffer-server exited:"; cat "$WORK/server.log"; exit 1
  fi
  [[ -n "$(link_for lan)" ]] && break
  sleep 0.1
done
LINK_FAMILY="$(link_for family)"
LINK_WORK="$(link_for work)"
LINK_LAN="$(link_for lan)"
if [[ -z "$LINK_FAMILY" || -z "$LINK_WORK" || -z "$LINK_LAN" ]]; then
  echo "no connect links in the server banner:"; cat "$WORK/server.log"; exit 1
fi
echo "server on 127.0.0.1:$PORT — $LINK_FAMILY"

# Android device/emulator: its 127.0.0.1 is the device itself; forward the port to this host.
if [[ "$DEVICE" == emulator-* ]] || adb -s "$DEVICE" get-state >/dev/null 2>&1; then
  adb -s "$DEVICE" reverse "tcp:$PORT" "tcp:$PORT" >/dev/null
fi

TARGETS=()
while [[ $# -gt 0 && "$1" != -* ]]; do TARGETS+=("$1"); shift; done
# One `flutter test` per file: launching the desktop app a second time inside
# one run is flaky on macOS CI ("Unable to start the app on the device").
[[ ${#TARGETS[@]} -eq 0 ]] && TARGETS=("$APP_DIR"/integration_test/*_test.dart)

cd "$APP_DIR"
STATUS=0
set +e
for T in "${TARGETS[@]}"; do
  flutter test "$T" -d "$DEVICE" \
  --dart-define=BUFFER_IT_LINK_FAMILY="$LINK_FAMILY" \
  --dart-define=BUFFER_IT_PASSWORD_FAMILY="$PW_FAMILY" \
  --dart-define=BUFFER_IT_LINK_WORK="$LINK_WORK" \
  --dart-define=BUFFER_IT_PASSWORD_WORK="$PW_WORK" \
  --dart-define=BUFFER_IT_LINK_LAN="$LINK_LAN" \
  --dart-define=BUFFER_IT_PASSWORD_LAN="$PW_LAN" \
  "$@" || STATUS=1
done
set -e
if [[ $STATUS -ne 0 ]]; then
  echo "---- server log (tail) ----"; tail -n 80 "$WORK/server.log"
fi
exit $STATUS
