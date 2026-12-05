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
check_locked_version irondash_engine_context 0.5.5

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

# Cargokit trusts files already in this Gradle cache. Verify their
# upstream Ed25519 signatures before moving a binary into that location.
fetch_cargokit() (
  local plugin=$1 library=$2 repository=$3 crate=$4 public_key=$5
  local release cache temporary target filename
  release="https://github.com/$repository/releases/download/precompiled_$crate"
  cache="build/$plugin/build/precompiled/$crate"
  mkdir -p "$cache"
  temporary=$(mktemp -d "$cache/.download.XXXXXXXX")
  trap 'rm -f -- "$temporary"/*; rmdir -- "$temporary"' EXIT

  printf '%s\n' '-----BEGIN PUBLIC KEY-----' "$public_key" '-----END PUBLIC KEY-----' \
    > "$temporary/upstream.pem"
  for target in "${cargokit_targets[@]}"; do
    filename="${target}_lib$library.so"
    download "$release/$filename.sig" "$temporary/$filename.sig"
    download "$release/$filename" "$temporary/$filename"
    openssl pkeyutl -verify -pubin -rawin -inkey "$temporary/upstream.pem" \
      -in "$temporary/$filename" -sigfile "$temporary/$filename.sig"
    mv -f -- "$temporary/$filename" "$cache/$filename"
  done
)

cargokit_targets=(aarch64-linux-android x86_64-linux-android)
fetch_sqlite arm64 0c2d3bfc8c87abceb21ed72a4bb49964121c5fe1a8ef3848d83ba907d01b6161
if [[ $build == debug ]]; then
  # Cargokit adds both emulator ABIs to Gradle debug builds.
  cargokit_targets+=(i686-linux-android)
else
  fetch_sqlite arm a42fa9d0f5c006d30b000d4904bc497705191c5d7330b178618546004295bb49
  fetch_sqlite x64 949965f0eba976f707ae364cdcb42c342b5f0626081f8d7f0378fb7b52848772
  cargokit_targets+=(armv7-linux-androideabi)
fi

# Public keys from each locked package's cargokit.yaml, encoded as SubjectPublicKeyInfo.
fetch_cargokit super_native_extensions super_native_extensions superlistapp/super_native_extensions \
  e150673d77a4fd6654b60843c3cbb22d MCowBQYDK2VwAyEAOiV+8cfXLYQiWsRljSSBKtpQp6eoohOMKpE1M4n9xRQ=
fetch_cargokit irondash_engine_context irondash_engine_context_native irondash/irondash \
  c8cbb92de1e8b3dc787cdf8cb122c753 MCowBQYDK2VwAyEACsgAjqXXr3LRk5FlrCsCIWOUpxQ/AHKdxtFpBPI9Ms8=
