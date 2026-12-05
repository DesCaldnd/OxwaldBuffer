#!/usr/bin/env bash
set -euo pipefail

build=${1:-}
case "$build" in
  debug|release) ;;
  *) echo 'Usage: prepare-android-native-assets.sh debug|release' >&2; exit 2 ;;
esac

check_locked_version() {
  local package=$1 expected=$2 actual
  actual=$(awk -v package="$package" '
    $0 ~ "^  " package ":[[:space:]]*$" { found = 1; next }
    found && /^  [^ ]/ { exit }
    found && /^    version:/ { gsub(/["\r]/, "", $2); print $2; exit }
  ' pubspec.lock)
  if [[ $actual != "$expected" ]]; then
    echo "::error::Update Android native assets for $package (locked: $actual, expected: $expected)."
    exit 1
  fi
}

check_locked_version sqlite3 3.5.2
check_locked_version super_native_extensions 0.9.1

download() {
  curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
    --retry 4 --retry-all-errors --retry-max-time 150 --connect-timeout 8 --max-time 40 \
    --output "$2" "$1"
}

# Flutter 3.47.9 uses hooks_runner 1.5.0. sqlite3 rechecks the full SHA-256
# before using each pre-populated download directory.
sqlite_cache=.dart_tool/hooks_runner/shared/sqlite3/build
sqlite_release=https://github.com/simolus3/sqlite3.dart/releases/download/sqlite3-3.5.2

fetch_sqlite() (
  local abi=$1 sha=$2 dir target temporary
  dir="$sqlite_cache/download-${sha:0:8}"
  target="$dir/libsqlite3.so"
  if [[ -s $target ]] && printf '%s  %s\n' "$sha" "$target" | sha256sum --check --status; then
    return
  fi

  mkdir -p "$dir"
  temporary=$(mktemp "$dir/.libsqlite3.XXXXXXXX")
  trap 'rm -f -- "$temporary"' EXIT
  download "$sqlite_release/libsqlite3.$abi.android.so" "$temporary"
  printf '%s  %s\n' "$sha" "$temporary" | sha256sum --check
  mv -f -- "$temporary" "$target"
)

# Cargokit 0.9.1 trusts files already in this Gradle cache. Verify its
# upstream Ed25519 signatures before moving a binary into that location.
crate=e150673d77a4fd6654b60843c3cbb22d
cargokit_release=https://github.com/superlistapp/super_native_extensions/releases/download/precompiled_$crate
cargokit_cache=build/super_native_extensions/build/precompiled/$crate
mkdir -p "$cargokit_cache"
cargokit_temp=$(mktemp -d "$cargokit_cache/.download.XXXXXXXX")
trap 'rm -f -- "$cargokit_temp"/*; rmdir -- "$cargokit_temp"' EXIT

# SubjectPublicKeyInfo encoding of public_key in the locked crate's rust/cargokit.yaml.
cat > "$cargokit_temp/upstream.pem" <<'PEM'
-----BEGIN PUBLIC KEY-----
MCowBQYDK2VwAyEAOiV+8cfXLYQiWsRljSSBKtpQp6eoohOMKpE1M4n9xRQ=
-----END PUBLIC KEY-----
PEM

fetch_cargokit() {
  local target=$1 filename
  filename="${target}_libsuper_native_extensions.so"
  download "$cargokit_release/$filename.sig" "$cargokit_temp/$filename.sig"
  download "$cargokit_release/$filename" "$cargokit_temp/$filename"
  openssl pkeyutl -verify -pubin -rawin -inkey "$cargokit_temp/upstream.pem" \
    -in "$cargokit_temp/$filename" -sigfile "$cargokit_temp/$filename.sig"
  mv -f -- "$cargokit_temp/$filename" "$cargokit_cache/$filename"
}

fetch_sqlite arm64 0c2d3bfc8c87abceb21ed72a4bb49964121c5fe1a8ef3848d83ba907d01b6161
fetch_cargokit aarch64-linux-android
fetch_cargokit x86_64-linux-android
if [[ $build == debug ]]; then
  # Cargokit adds both emulator ABIs to Gradle debug builds.
  fetch_cargokit i686-linux-android
else
  fetch_sqlite arm a42fa9d0f5c006d30b000d4904bc497705191c5d7330b178618546004295bb49
  fetch_sqlite x64 949965f0eba976f707ae364cdcb42c342b5f0626081f8d7f0378fb7b52848772
  fetch_cargokit armv7-linux-androideabi
fi
