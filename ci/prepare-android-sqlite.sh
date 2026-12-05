#!/usr/bin/env bash
set -euo pipefail

version=$(awk '
  /^  sqlite3:[[:space:]]*$/ { sqlite = 1; next }
  sqlite && /^  [^ ]/ { exit }
  sqlite && /^    version:/ { gsub(/["\r]/, "", $2); print $2; exit }
' pubspec.lock)
if [[ $version != 3.5.2 ]]; then
  echo '::error::Update the Android SQLite release assets when changing the locked sqlite3 version.'
  exit 1
fi

# Flutter 3.47.9 uses hooks_runner 1.5.0. sqlite3 rechecks the full SHA-256
# before using each pre-populated download directory.
cache=.dart_tool/hooks_runner/shared/sqlite3/build
release=https://github.com/simolus3/sqlite3.dart/releases/download/sqlite3-$version

fetch() (
  local abi=$1 sha=$2 dir target temporary
  dir="$cache/download-${sha:0:8}"
  target="$dir/libsqlite3.so"
  if [[ -s $target ]] && printf '%s  %s\n' "$sha" "$target" | sha256sum --check --status; then
    return
  fi

  mkdir -p "$dir"
  temporary=$(mktemp "$dir/.libsqlite3.XXXXXXXX")
  trap 'rm -f -- "$temporary"' EXIT
  curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
    --retry 4 --retry-all-errors --retry-max-time 150 --connect-timeout 8 --max-time 40 \
    --output "$temporary" "$release/libsqlite3.$abi.android.so"
  printf '%s  %s\n' "$sha" "$temporary" | sha256sum --check
  mv -f -- "$temporary" "$target"
)

# The default Android release APK carries arm, arm64, and x64.
fetch arm   a42fa9d0f5c006d30b000d4904bc497705191c5d7330b178618546004295bb49
fetch arm64 0c2d3bfc8c87abceb21ed72a4bb49964121c5fe1a8ef3848d83ba907d01b6161
fetch x64   949965f0eba976f707ae364cdcb42c342b5f0626081f8d7f0378fb7b52848772
